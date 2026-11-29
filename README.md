# PWU Client Bootstrap

![Schild mit Update-Pfeilen zwischen Server und Windows-Client](assets/banner.png)

PowerShell-Client und Docker-Downloadserver für eine selbst gehostete Windows- und Office-Update-Infrastruktur.

Das Windows-Skript prüft den Rechner und die Erreichbarkeit des Update-Servers, führt mit dem ZIP-Paket einen lokalen Datenschutz-Audit aus und schreibt die Serveradresse nach `C:\ProgramData\PrivateWindowsUpdates\server-config.json`. Es prüft außerdem, ob der Server Katalogmetadaten liefert. Für das Schreiben unter `ProgramData` kann eine administrative PowerShell erforderlich sein.

Der Docker-Container liefert den Client aus. Der eigentliche Update-Server wird separat vorausgesetzt. Der Audit liest lokale Einstellungen. Standardmäßig kontaktiert der Bootstrap nur den angegebenen Update-Server. Der optionale Schalter `-ProbeMicrosoft` prüft die Erreichbarkeit eines Microsoft-Testendpunkts. Ein fehlgeschlagener Probeaufruf allein beweist keine Isolation.

## Docker starten

```sh
docker compose up -d --build
```

Die Downloads liegen standardmäßig unter `http://127.0.0.1:8080`. Für andere Windows-Rechner den Container über einen eigenen HTTPS-Reverse-Proxy oder Tailscale bereitstellen. Alternativ kann `PWU_BIND_ADDRESS` auf eine LAN-Adresse des Docker-Hosts gesetzt werden. `PWU_PORT` ändert den veröffentlichten Port.

Um den eigenen Update-Server für alle Downloads vorzubelegen, beim Build dessen URL angeben. Die Downloadadresse und die Adresse des Update-Servers können unterschiedlich sein.

```sh
PWU_SERVER_URL=https://updates.example.org docker compose up -d --build
```

## Windows-Client starten

Lade `pwu-client-bootstrap.zip` aus dem gewünschten GitHub-Release. Prüfe bei Releases mit Build-Attestierung die Herkunft mit einer aktuellen GitHub CLI, bevor du das Paket entpackst oder ausführst. Ersetze `vX.Y.Z` durch den gewünschten Tag. Bei einem fehlenden Herkunftsnachweis bricht das Beispiel vor dem Entpacken ab. Eine selbst konfigurierte Kopie aus dem Docker-Downloadserver hat einen eigenen Hash und braucht ihren eigenen vertrauenswürdigen Herkunftsnachweis.

```powershell
gh attestation verify .\pwu-client-bootstrap.zip --repo lesecuritae/pwu-client-bootstrap --signer-workflow lesecuritae/pwu-client-bootstrap/.github/workflows/test.yml --source-ref refs/tags/vX.Y.Z
if ($LASTEXITCODE -ne 0) { throw "Paket-Herkunft konnte nicht verifiziert werden." }
Expand-Archive .\pwu-client-bootstrap.zip -DestinationPath .\pwu-client-bootstrap
Set-Location .\pwu-client-bootstrap
.\bootstrap\Bootstrap-PrivateWindows.ps1 -ServerUrl https://updates.example.org -CheckOnly
```

`-CheckOnly` prüft Server und Katalog, ohne die Konfiguration zu schreiben. Ohne diesen Schalter speichert der Client die Adresse nach erfolgreicher Prüfung. Ein Fehler liefert Exitcode 1. Der lokale Datenschutz-Audit läuft mit dem ZIP-Paket. Beim einzelnen Skript bleibt er aus.

Ohne vorbelegten Server und ohne `-ServerUrl` fragt der Client interaktiv nach der Adresse. Eine Eingabe ohne Schema verwendet HTTPS. Für einen ausdrücklich gewählten HTTP-Server im eigenen LAN gilt beispielsweise:

```powershell
.\bootstrap\Bootstrap-PrivateWindows.ps1 -ServerUrl http://192.168.1.50:8080 -AllowHttp
```

Das Archiv und seine SHA-256-Prüfsumme liegen auch am Docker-Downloadserver. `Get-FileHash` prüft die heruntergeladene Datei gegen eine separat vertrauenswürdig bezogene Prüfsumme. Beim Veröffentlichen eines Tags attestiert der GitHub-Workflow das ZIP aus dem Docker-Testjob. Verwende genau dieses geprüfte ZIP für das Release-Zubehör.

## Tests

- Windows PowerShell 5.1: `python tests/smoke_bootstrap.py`
- Docker: `bash tests/smoke_distribution.sh dist`

## English summary

The Docker image serves the Windows client bundle. Verify the release ZIP against the expected GitHub repository, workflow, and tag before extracting it. Run the bootstrap with `-CheckOnly` to test the server and catalog without changing the local configuration. A failed check preserves the previous configuration and returns exit code 1. Bare hostnames use HTTPS by default. Use `-AllowHttp` only for an explicitly entered HTTP address on a trusted LAN.
