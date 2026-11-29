<#
.SYNOPSIS
    Validates an update server and configures the Windows client.

.PARAMETER ServerUrl
    Base URL of the update server. HTTPS is the default for bare hostnames.

.PARAMETER AllowHttp
    Allows an explicit http:// URL for a trusted local network.

.PARAMETER CheckOnly
    Checks the server and catalog without writing the client configuration.

.PARAMETER ProbeMicrosoft
    Runs an optional outbound connectivity probe. A failed request alone
    cannot establish that the machine is isolated.

.PARAMETER ConfigPath
    Destination for the configuration file. Defaults to ProgramData.
#>
[CmdletBinding()]
param(
    [string]$ServerUrl = "",
    [string]$Profile = "Strict",
    [switch]$AllowHttp,
    [switch]$CheckOnly,
    [switch]$ProbeMicrosoft,
    [string]$ConfigPath = ""
)

$ErrorActionPreference = "Stop"
$DefaultServerUrl = "https://CHANGE-ME.example.ts.net"
$script:Phases = [System.Collections.Generic.List[object]]::new()

function Add-PhaseResult {
    param([string]$Name, [string]$State, [string]$Detail)
    $script:Phases.Add([PSCustomObject]@{
        Phase  = $Name
        State  = $State
        Detail = $Detail
        At     = (Get-Date -Format "o")
    })
    Write-Host "[$Name] $State - $Detail"
}

function Resolve-ServerUrl {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        $Value = $DefaultServerUrl
    }
    if ($Value -eq "https://CHANGE-ME.example.ts.net") {
        $Value = Read-Host "Adresse des Update-Servers"
    }
    if ([string]::IsNullOrWhiteSpace($Value)) {
        throw "Keine Serveradresse angegeben."
    }
    $Value = $Value.Trim()
    if ($Value -match '[\s\x00-\x1f\\?#]') {
        throw "Ungueltige Zeichen in der Serveradresse."
    }
    if ($Value -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') {
        $Value = "https://$Value"
    }

    [uri]$uri = $null
    if (-not [uri]::TryCreate($Value, [UriKind]::Absolute, [ref]$uri) -or
        $uri.Scheme -notin @("http", "https") -or
        [string]::IsNullOrEmpty($uri.Host) -or $uri.UserInfo -or $uri.Port -eq 0) {
        throw "Erwartet wird eine HTTP(S)-Basisadresse ohne Zugangsdaten."
    }
    if ($uri.Scheme -eq "http" -and -not $AllowHttp) {
        throw "HTTP erfordert -AllowHttp. Verwende bevorzugt HTTPS."
    }
    return $uri.AbsoluteUri.TrimEnd("/")
}

function Save-ClientConfig {
    param([string]$Path, [string]$Url)

    $fullPath = [IO.Path]::GetFullPath($Path)
    $directory = [IO.Path]::GetDirectoryName($fullPath)
    [IO.Directory]::CreateDirectory($directory) | Out-Null
    $staged = Join-Path $directory (".pwu-config-" + [guid]::NewGuid().ToString("N") + ".tmp")
    $json = @{
        ServerUrl    = $Url
        Profile      = $Profile
        ConfiguredAt = (Get-Date -Format "o")
    } | ConvertTo-Json

    try {
        [IO.File]::WriteAllText($staged, $json, [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($fullPath)) {
            [IO.File]::Replace($staged, $fullPath, [NullString]::Value)
        } else {
            [IO.File]::Move($staged, $fullPath)
        }
    } finally {
        if ([IO.File]::Exists($staged)) {
            [IO.File]::Delete($staged)
        }
    }
    return $fullPath
}

$phase = "PRECHECK"
$exitCode = 0
try {
    $ServerUrl = Resolve-ServerUrl $ServerUrl
    $os = Get-ItemProperty "HKLM:/SOFTWARE/Microsoft/Windows NT/CurrentVersion"
    Add-PhaseResult $phase "OK" "Windows-Build $($os.CurrentBuild), Server $ServerUrl"

    if ($ProbeMicrosoft) {
        $phase = "ISOLATED"
        try {
            $probe = Invoke-WebRequest -Uri "http://www.msftconnecttest.com/connecttest.txt" -UseBasicParsing -TimeoutSec 5 -MaximumRedirection 0
            if ($probe.StatusCode -eq 200 -and $probe.Content.Trim() -eq "Microsoft Connect Test") {
                Add-PhaseResult $phase "NOT_ISOLATED" "Microsoft-Verbindungstest erreichbar."
            } else {
                Add-PhaseResult $phase "UNVERIFIED" "Unerwartete Probeantwort."
            }
        } catch {
            Add-PhaseResult $phase "UNVERIFIED" "Microsoft-Probe fehlgeschlagen. Ursache der Nichterreichbarkeit offen."
        }
    }

    $phase = "CONNECT"
    $health = Invoke-RestMethod -Uri "$ServerUrl/api/v1/health" -TimeoutSec 10 -MaximumRedirection 0
    if ($health.status -ne "ok") {
        throw "Der Server meldet keinen betriebsbereiten Zustand."
    }
    Add-PhaseResult $phase "OK" "Update-Server erreichbar."

    $phase = "VALIDATE"
    $info = Invoke-RestMethod -Uri "$ServerUrl/api/v1/catalogs/windows/latest/info" -TimeoutSec 15 -MaximumRedirection 0
    if ([string]$info.sha256 -notmatch '^[a-fA-F0-9]{64}$' -or [string]$info.size -notmatch '^[1-9][0-9]*$') {
        throw "Katalog-Metadaten enthalten keinen gueltigen SHA-256-Wert oder keine gueltige Groesse."
    }
    Add-PhaseResult $phase "OK" "Katalog-Metadaten gueltig."

    $phase = "HARDEN"
    $auditScript = if ($PSScriptRoot) {
        Join-Path $PSScriptRoot "..\privacy-engine\Invoke-PrivacyAudit.ps1"
    }
    if ($auditScript -and (Test-Path -LiteralPath $auditScript -PathType Leaf)) {
        & $auditScript | Out-Null
        Add-PhaseResult $phase "AUDIT_ONLY" "Datenschutz-Audit ausgefuehrt."
    } else {
        Add-PhaseResult $phase "SKIPPED" "Kein mitgeliefertes Audit-Skript gefunden."
    }

    $phase = "CONFIGURE"
    if ($CheckOnly) {
        Add-PhaseResult $phase "SKIPPED" "CheckOnly. Konfiguration bleibt erhalten."
    } else {
        if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
            $ConfigPath = Join-Path $env:ProgramData "PrivateWindowsUpdates\server-config.json"
        }
        $written = Save-ClientConfig -Path $ConfigPath -Url $ServerUrl
        Add-PhaseResult $phase "OK" "Konfiguration gespeichert: $written"
    }
    Add-PhaseResult "READY" "READY" "Pruefungen abgeschlossen."
} catch {
    Add-PhaseResult $phase "FAILED" $_.Exception.Message
    Add-PhaseResult "READY" "FAILED" "Einrichtung abgebrochen."
    $exitCode = 1
}

ConvertTo-Json -InputObject $script:Phases.ToArray() -Depth 4
exit $exitCode
