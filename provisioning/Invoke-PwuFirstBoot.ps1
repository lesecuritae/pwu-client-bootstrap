# The setup payload runs locally from the protected Windows Setup directory.
[CmdletBinding()]
param([switch]$Register)

$ErrorActionPreference = "Stop"
$taskName = "PrivateWindowsUpdates-FirstBoot"
$complete = Join-Path $PSScriptRoot "first-boot.complete"
$powerShell = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
$actionArgs = '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
$log = Join-Path $PSScriptRoot "first-boot.log"

function Write-SetupLog {
    param([string]$Message)

    Add-Content -LiteralPath $log -Value ("{0} {1}" -f (Get-Date -Format "o"), $Message)
}

function Get-OurTask {
    $task = Get-ScheduledTask -TaskPath "\" -TaskName $taskName -ErrorAction SilentlyContinue
    if ($task -and ($task.Actions.Count -ne 1 -or
        $task.Actions[0].Execute -ne $powerShell -or
        $task.Actions[0].Arguments -ne $actionArgs)) {
        throw "Ein anderer geplanter Task verwendet den Namen $taskName."
    }
    return $task
}

function Assert-ProtectedItem {
    param(
        [System.IO.FileSystemInfo]$Item,
        [string[]]$TrustedOwners
    )

    if ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "Reparsepunkt im lokalen Konfigurationsordner: $($Item.FullName)"
    }
    $acl = Get-Acl -LiteralPath $Item.FullName
    $sidType = [Security.Principal.SecurityIdentifier]
    $rights = [Security.AccessControl.FileSystemRights]"Write,Delete,DeleteSubdirectoriesAndFiles,ChangePermissions,TakeOwnership"
    if ($acl.GetOwner($sidType).Value -notin $TrustedOwners) {
        throw "Unerwarteter Besitzer im lokalen Konfigurationsordner: $($Item.FullName)"
    }
    foreach ($entry in $acl.GetAccessRules($true, $true, $sidType)) {
        if ($entry.AccessControlType -eq "Allow" -and ($entry.FileSystemRights -band $rights) -and
            $entry.IdentityReference.Value -notin $TrustedOwners) {
            throw "Unsichere Schreibrechte im lokalen Konfigurationsordner: $($Item.FullName)"
        }
    }
    if ($Item.PSIsContainer) {
        foreach ($child in Get-ChildItem -LiteralPath $Item.FullName -Force) {
            Assert-ProtectedItem -Item $child -TrustedOwners $TrustedOwners
        }
    }
}

function Protect-ConfigurationDirectory {
    param([string]$Path)

    $system = [Security.Principal.SecurityIdentifier]::new("S-1-5-18")
    $administrators = [Security.Principal.SecurityIdentifier]::new("S-1-5-32-544")
    $security = [Security.AccessControl.DirectorySecurity]::new()
    $security.SetAccessRuleProtection($true, $false)
    $security.SetOwner($system)
    foreach ($principal in @($system, $administrators)) {
        $rule = [Security.AccessControl.FileSystemAccessRule]::new(
            $principal, "FullControl", "ContainerInherit,ObjectInherit", "None", "Allow")
        $security.AddAccessRule($rule)
    }

    if (-not (Test-Path -LiteralPath $Path)) {
        [IO.Directory]::CreateDirectory($Path, $security) | Out-Null
    }
    $item = Get-Item -LiteralPath $Path -Force
    if (-not $item.PSIsContainer) {
        throw "Der vorhandene Konfigurationspfad ist kein Verzeichnis."
    }
    Assert-ProtectedItem -Item $item -TrustedOwners @($system.Value, $administrators.Value)
    return Join-Path $Path "server-config.json"
}

try {
    $expectedRoot = Join-Path $env:SystemRoot "Setup\Scripts\PrivateWindowsUpdates"
    if ([IO.Path]::GetFullPath($PSScriptRoot) -ne [IO.Path]::GetFullPath($expectedRoot)) {
        throw "Das Setup-Paket muss im geschuetzten Windows-Setup-Ordner liegen."
    }
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    if ($Register) {
        $principal = [Security.Principal.WindowsPrincipal]::new($identity)
        if (-not $identity.IsSystem -and -not $principal.IsInRole([Security.Principal.WindowsBuiltinRole]::Administrator)) {
            throw "Eine administrative PowerShell ist fuer die Registrierung erforderlich."
        }
        $task = Get-OurTask
        if (Test-Path -LiteralPath $complete -PathType Leaf) {
            exit 0
        }
        if (-not $task) {
            $action = New-ScheduledTaskAction -Execute $powerShell -Argument $actionArgs
            $triggers = @((New-ScheduledTaskTrigger -AtLogOn), (New-ScheduledTaskTrigger -AtStartup))
            $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew `
                -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
                -ExecutionTimeLimit (New-TimeSpan -Minutes 45) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
            $taskUser = New-ScheduledTaskPrincipal -UserId "S-1-5-18" -LogonType ServiceAccount -RunLevel Highest
            Register-ScheduledTask -TaskPath "\" -TaskName $taskName -Action $action -Trigger $triggers `
                -Settings $settings -Principal $taskUser | Out-Null
        }
        Start-ScheduledTask -TaskPath "\" -TaskName $taskName
        Write-Output "Ersteinrichtung registriert."
        exit 0
    }

    if (-not $identity.IsSystem) {
        throw "Die Ersteinrichtung erwartet den SYSTEM-Task."
    }
    if (Test-Path -LiteralPath $complete -PathType Leaf) {
        exit 0
    }
    $setup = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot "setup.json") | ConvertFrom-Json
    if ($setup.Version -ne 1) {
        throw "Unbekannte Version der Setup-Konfiguration."
    }

    $file = Protect-ConfigurationDirectory (Join-Path $env:ProgramData "PrivateWindowsUpdates")
    $bootstrap = Join-Path $PSScriptRoot "bootstrap\Bootstrap-PrivateWindows.ps1"
    $bootstrapArgs = @("-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
        "-File", $bootstrap, "-ServerUrl", $setup.ServerUrl, "-ConfigPath", $file)
    if ($setup.AllowHttp -eq $true) {
        $bootstrapArgs += "-AllowHttp"
    }
    & $powerShell @bootstrapArgs >> $log
    if ($LASTEXITCODE -ne 0) {
        throw "Update-Server oder Katalog noch nicht bereit. Der Task versucht es erneut."
    }

    if ($setup.Scan -eq $true) {
        & (Join-Path $PSScriptRoot "update-agent\Invoke-UpdateCheck.ps1") `
            -ServerUrl $setup.ServerUrl -MaxUpdates 3 -LogFile $log | Out-Null
        Write-SetupLog "Offline-Scan beendet. Pakete koennen zur Installation bereitstehen."
    }
    Write-SetupLog "Ersteinrichtung abgeschlossen."
    Set-Content -LiteralPath $complete -Value (Get-Date -Format "o") -Encoding ASCII
    if (Get-OurTask) {
        Unregister-ScheduledTask -TaskName $taskName -TaskPath "\" -Confirm:$false
    }
    exit 0
} catch {
    Write-SetupLog $_.Exception.Message
    exit 1
}
