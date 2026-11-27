<#
.SYNOPSIS
    Rein lesende Bestandsaufnahme datenschutzrelevanter Windows-Einstellungen
    (Abschnitt 17.2/17.5). Veraendert NICHTS - liefert nur den Ausgangszustand,
    den jede spaetere "Apply"-Funktion gegen den Zielwert vergleichen kann.

.DESCRIPTION
    Deckt die in Abschnitt 17.2 genannten Untersuchungsbereiche ab, soweit
    sie zuverlaessig rein lesend und ohne Spezialwerkzeug ermittelbar sind:
    Registry (Telemetrie/Diagnose), Windows-Dienste, Geplante Aufgaben
    (Diagnose/CEIP/Werbung), Windows Error Reporting, Werbe-ID.

    Nicht abgedeckt (bewusst, siehe Abschnitt 17.2): ETW/AutoLogger-Details,
    CSP/MDM-Richtlinien, Zertifikats-/OCSP-Verhalten, Netzwerkbeobachtung -
    das sind eigene, groessere Untersuchungsschritte.

.OUTPUTS
    PSCustomObject mit einer Property je Untersuchungsbereich; jede
    Einzelmessung enthaelt Pfad/Name, aktuellen Wert und ob der Pfad/Dienst
    ueberhaupt existiert (fehlender Pfad ist ein eigener, von "Wert=0"
    unterscheidbarer Zustand).
#>

$ErrorActionPreference = "Continue"

function Get-RegistryValueState($Path, $Name) {
    $exists = Test-Path $Path
    $value = $null
    if ($exists) {
        try {
            $value = (Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop).$Name
        } catch {
            $value = $null
        }
    }
    [PSCustomObject]@{
        Path        = $Path
        Name        = $Name
        PathExists  = $exists
        Value       = $value
    }
}

function Get-ServiceState($ServiceName) {
    $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if ($null -eq $svc) {
        return [PSCustomObject]@{ Name = $ServiceName; Exists = $false; Status = $null; StartType = $null }
    }
    [PSCustomObject]@{
        Name      = $ServiceName
        Exists    = $true
        Status    = $svc.Status.ToString()
        StartType = $svc.StartType.ToString()
    }
}

function Get-ScheduledTaskState($TaskPath, $TaskName) {
    $task = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($null -eq $task) {
        return [PSCustomObject]@{ Path = "$TaskPath$TaskName"; Exists = $false; State = $null }
    }
    [PSCustomObject]@{
        Path  = "$TaskPath$TaskName"
        Exists = $true
        State = $task.State.ToString()
    }
}

# --- Registry: Telemetrie/Diagnose -----------------------------------------
$registry = @(
    Get-RegistryValueState "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection" "AllowTelemetry"
    Get-RegistryValueState "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection" "AllowTelemetry"
    Get-RegistryValueState "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AdvertisingInfo" "Enabled"
    Get-RegistryValueState "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\AdvertisingInfo" "Enabled"
    Get-RegistryValueState "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsErrorReporting" "Disabled"
    Get-RegistryValueState "HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting" "Disabled"
    Get-RegistryValueState "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent" "DisableWindowsConsumerFeatures"
    Get-RegistryValueState "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent" "DisableConsumerAccountStateContent"
    Get-RegistryValueState "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender" "DisableAntiSpyware"
    Get-RegistryValueState "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Spynet" "SpynetReporting"
)

# --- Windows-Dienste ---------------------------------------------------------
$services = @(
    Get-ServiceState "DiagTrack"
    Get-ServiceState "dmwappushservice"
    Get-ServiceState "WerSvc"
    Get-ServiceState "wuauserv"
    Get-ServiceState "WSearch"
    Get-ServiceState "RetailDemo"
)

# --- Geplante Aufgaben (Diagnose/CEIP/Werbung) ------------------------------
$tasks = @(
    Get-ScheduledTaskState "\Microsoft\Windows\Application Experience\" "Microsoft Compatibility Appraiser"
    Get-ScheduledTaskState "\Microsoft\Windows\Application Experience\" "ProgramDataUpdater"
    Get-ScheduledTaskState "\Microsoft\Windows\Autochk\" "Proxy"
    Get-ScheduledTaskState "\Microsoft\Windows\Customer Experience Improvement Program\" "Consolidator"
    Get-ScheduledTaskState "\Microsoft\Windows\Customer Experience Improvement Program\" "UsbCeip"
    Get-ScheduledTaskState "\Microsoft\Windows\DiskDiagnostic\" "Microsoft-Windows-DiskDiagnosticDataCollector"
    Get-ScheduledTaskState "\Microsoft\Windows\Feedback\Siuf\" "DmClient"
    Get-ScheduledTaskState "\Microsoft\Windows\Windows Error Reporting\" "QueueReporting"
)

$result = [PSCustomObject]@{
    Hostname        = $env:COMPUTERNAME
    Timestamp       = (Get-Date -Format "o")
    Registry        = $registry
    Services        = $services
    ScheduledTasks  = $tasks
}

$result | ConvertTo-Json -Depth 6
