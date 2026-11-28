<#
.SYNOPSIS
    Bootstrap fuer einen Windows-Client gegen den eigenen Update-Server
    (Abschnitt 16). Durchlaeuft die dort vorgesehenen Phasen und baut dabei
    ausschliesslich auf bereits real erprobten Bausteinen auf (Katalog-
    Download/Scan aus dem Windows-Client-Testlauf, Privacy-Audit).

.DESCRIPTION
    WICHTIGER EHRLICHER HINWEIS (nicht beschoenigt): Dieses Skript wurde
    gegen A9 getestet - einen seit Langem produktiv laufenden, durchgehend
    mit dem Internet verbundenen Rechner, NICHT gegen eine frische
    Windows-Installation vor dem ersten unbeschraenkten Internetzugang.
    Die ISOLATED-Phase prueft deshalb auf A9 korrekt, dass KEINE externe
    Netzwerksperre aktiv ist - das ist das erwartete, richtige Ergebnis
    fuer diese Maschine, kein Fehler im Skript. Ein echter Nachweis der
    vollstaendigen Erstinstallations-Abfolge (Abschnitt 16.2/Test 15)
    braucht eine tatsaechlich frisch installierte, isolierte Testmaschine
    und ist hier NICHT erbracht.

    Die HARDEN-Phase ruft nur das bereits vorhandene, rein lesende
    Privacy-Audit auf (Invoke-PrivacyAudit.ps1) - eine echte Apply-
    Funktion mit Rollback existiert noch nicht (siehe docs/PRIVACY.md) und
    wird hier bewusst NICHT vorgetaeuscht.

.PARAMETER ServerUrl
    Basis-URL des eigenen Update-Servers (LAN oder Tailscale). Optional: wenn
    nicht angegeben, wird $DefaultServerUrl unten im Skript verwendet. Damit
    kann dieses Skript vom eigenen Server als simpler Einzeiler ausgeliefert
    werden (z.B. "irm https://dein-server/bootstrap.ps1 | iex"), ohne dass
    Endnutzer irgendeinen Parameter mitgeben muessen - analog zum bekannten
    "irm ... | iex"-Verteilmuster (z.B. massgrave/MAS), nur gegen den
    EIGENEN Server statt gegen eine fremde URL.

.PARAMETER Profile
    Datenschutzprofil-Name (nur zur Protokollierung - keine echte Wirkung,
    solange die Apply-Funktion fehlt).
#>
param(
    [string]$ServerUrl = "",

    [string]$Profile = "Strict"
)

# Vor dem Hosten auf dem eigenen Server EINMAL hier die echte URL eintragen,
# damit Endnutzer das Skript ohne jeden Parameter per "irm <url> | iex"
# starten koennen. Ein Aufruf mit -ServerUrl ueberschreibt diesen Default
# weiterhin (z.B. zum Testen gegen eine andere Instanz).
$DefaultServerUrl = "https://CHANGE-ME.example.ts.net"

if ([string]::IsNullOrWhiteSpace($ServerUrl)) {
    $ServerUrl = $DefaultServerUrl
}
if ($ServerUrl -eq "https://CHANGE-ME.example.ts.net") {
    # Weder -ServerUrl noch ein fest eingetragener Default vorhanden: bei
    # interaktiver Nutzung (Doppelklick/Konsole) einfach nachfragen, statt
    # abzubrechen - so kann dasselbe generische Skript an jeden Nutzer
    # weitergegeben werden, der dann nur die IP/Adresse seines eigenen
    # Docker-/Update-Servers eintippt.
    if ([Environment]::UserInteractive) {
        Write-Host "Kein Update-Server hinterlegt." -ForegroundColor Yellow
        $entered = Read-Host "Adresse des eigenen Update-Servers (z.B. 192.168.1.50:8080 oder server.ts.net)"
        if ([string]::IsNullOrWhiteSpace($entered)) {
            Write-Error "Keine Server-Adresse eingegeben - Abbruch."
            exit 1
        }
        if ($entered -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') {
            # Bloss eine IP/Hostname ohne Schema eingegeben - Docker-/LAN-
            # Server haben ueblicherweise kein TLS-Zertifikat fuer eine
            # blanke IP, deshalb Default http:// statt https://.
            $entered = "http://$entered"
        }
        $ServerUrl = $entered
    } else {
        Write-Error (
            "Kein ServerUrl gesetzt: entweder -ServerUrl beim Aufruf angeben, " +
            "oder `$DefaultServerUrl oben in diesem Skript auf die eigene " +
            "Server-Adresse aendern, bevor es ausgeliefert wird (nicht-" +
            "interaktive Ausfuehrung kann nicht nachfragen)."
        )
        exit 1
    }
}
$ServerUrl = $ServerUrl.TrimEnd("/")

$ErrorActionPreference = "Continue"
$script:Phases = [ordered]@{}

function Add-PhaseResult($Name, $State, $Detail) {
    $script:Phases[$Name] = [PSCustomObject]@{
        Phase  = $Name
        State  = $State
        Detail = $Detail
        At     = (Get-Date -Format "o")
    }
    Write-Output "[$Name] $State - $Detail"
}

# --- PRECHECK ---------------------------------------------------------------
try {
    $os = Get-ItemProperty "HKLM:/SOFTWARE/Microsoft/Windows NT/CurrentVersion"
    $isElevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltinRole]::Administrator
    )
    $c2rPath = "HKLM:/SOFTWARE/Microsoft/Office/ClickToRun/Configuration"
    $officeDetected = Test-Path $c2rPath

    Add-PhaseResult "PRECHECK" "OK" (
        "Build=$($os.CurrentBuild) DisplayVersion=$($os.DisplayVersion) " +
        "Elevated=$isElevated OfficeDetected=$officeDetected"
    )
} catch {
    Add-PhaseResult "PRECHECK" "FAILED" $_.Exception.Message
    throw
}

# --- ISOLATED ----------------------------------------------------------------
# Prueft, ob eine externe Netzwerksperre aktiv ist (Abschnitt 16.2: muss
# AUSSERHALB von Windows selbst erfolgen, z.B. am Gateway - dieses Skript
# kann sie nicht setzen, nur ihr Vorhandensein erkennen).
try {
    $canReachMicrosoft = $false
    try {
        $probe = Invoke-WebRequest -Uri "http://www.msftconnecttest.com/connecttest.txt" -UseBasicParsing -TimeoutSec 5
        $canReachMicrosoft = ($probe.StatusCode -eq 200)
    } catch {
        $canReachMicrosoft = $false
    }

    if ($canReachMicrosoft) {
        Add-PhaseResult "ISOLATED" "NOT_ISOLATED" (
            "Microsoft direkt erreichbar - keine externe Netzwerksperre aktiv. " +
            "Fuer eine echte Erstinstallation muesste diese Sperre VOR diesem " +
            "Skript am Gateway gesetzt sein (Abschnitt 16.2)."
        )
    } else {
        Add-PhaseResult "ISOLATED" "OK" "Microsoft nicht direkt erreichbar - Isolation wirkt wie erwartet."
    }
} catch {
    Add-PhaseResult "ISOLATED" "FAILED" $_.Exception.Message
}

# --- HARDEN (nur Audit, keine Apply-Funktion) --------------------------------
try {
    if ([string]::IsNullOrEmpty($PSScriptRoot)) {
        Add-PhaseResult "HARDEN" "SKIPPED" "Inline-Aufruf ohne lokales Audit-Skript. Fuer den Audit das ZIP-Paket verwenden."
    } else {
        $auditScript = Join-Path $PSScriptRoot "..\privacy-engine\Invoke-PrivacyAudit.ps1"
        if (Test-Path -LiteralPath $auditScript -PathType Leaf) {
            $auditJson = & $auditScript
            Add-PhaseResult "HARDEN" "AUDIT_ONLY" (
                "Nur Bestandsaufnahme durchgefuehrt (Profil '$Profile' noch nicht " +
                "angewendet - keine Apply-Funktion vorhanden, siehe docs/PRIVACY.md). " +
                "Audit-Groesse: $($auditJson.Length) Zeichen JSON."
            )
        } else {
            Add-PhaseResult "HARDEN" "SKIPPED" "Invoke-PrivacyAudit.ps1 nicht gefunden unter $auditScript"
        }
    }
} catch {
    Add-PhaseResult "HARDEN" "FAILED" $_.Exception.Message
}

# --- CONFIGURE ----------------------------------------------------------------
try {
    $configDir = "C:/ProgramData/PrivateWindowsUpdates"
    New-Item -ItemType Directory -Force -Path $configDir | Out-Null
    $configFile = "$configDir/server-config.json"
    @{ ServerUrl = $ServerUrl; Profile = $Profile; ConfiguredAt = (Get-Date -Format "o") } |
        ConvertTo-Json | Set-Content -Path $configFile
    Add-PhaseResult "CONFIGURE" "OK" "Lokale Serverkonfiguration geschrieben: $configFile"
} catch {
    Add-PhaseResult "CONFIGURE" "FAILED" $_.Exception.Message
}

# --- CONNECT -------------------------------------------------------------------
try {
    $health = Invoke-RestMethod -Uri "$ServerUrl/api/v1/health" -TimeoutSec 10
    if ($health.status -eq "ok") {
        Add-PhaseResult "CONNECT" "OK" "Eigener Server unter $ServerUrl erreichbar."
    } else {
        Add-PhaseResult "CONNECT" "FAILED" "Unerwartete Health-Antwort: $($health | ConvertTo-Json -Compress)"
    }
} catch {
    Add-PhaseResult "CONNECT" "FAILED" $_.Exception.Message
}

# --- VALIDATE ------------------------------------------------------------------
# Nutzt bewusst dieselbe, bereits real erprobte Logik aus
# Invoke-UpdateCheck.ps1 (Katalog-Info-Abfrage) statt einer neuen,
# ungetesteten Variante.
try {
    $info = Invoke-RestMethod -Uri "$ServerUrl/api/v1/catalogs/windows/latest/info" -TimeoutSec 15
    if ($info.sha256) {
        Add-PhaseResult "VALIDATE" "OK" "Katalog-Metadaten abrufbar (sha256=$($info.sha256))."
    } else {
        Add-PhaseResult "VALIDATE" "FAILED" "Katalog-Metadaten unvollstaendig."
    }
} catch {
    Add-PhaseResult "VALIDATE" "FAILED" $_.Exception.Message
}

# --- READY -----------------------------------------------------------------
$failed = $script:Phases.Values | Where-Object { $_.State -eq "FAILED" }
if ($failed.Count -gt 0) {
    Add-PhaseResult "READY" "FAILED" "$($failed.Count) Phase(n) fehlgeschlagen - externe Internetsperre bliebe aktiv (Abschnitt 16.4)."
} else {
    Add-PhaseResult "READY" "READY" "Alle Phasen abgeschlossen (ISOLATED kann auf einem bereits verbundenen Testrechner korrekt NOT_ISOLATED melden, siehe Skriptkopf)."
}

$script:Phases.Values | ConvertTo-Json -Depth 4
