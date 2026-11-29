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

## Frisch installiertes Windows vorbereiten

Der vorhandene PWU-Broker wird vom mitgelieferten Client über seine API angesprochen. Windows Update verwendet für einen WSUS eine eigene Schnittstelle. Trage die Adresse des PWU-Brokers deshalb in den PWU-Client ein. Er kann den Offline-Katalog und die Updatepakete vom Broker abholen.

1. Bereite ein Windows-Installationsmedium als beschreibbaren Ordner vor. Die Serveradresse muss aus dem Installationsnetz erreichbar sein, bevor ein Windows-Konto oder Tailscale eingerichtet ist.
2. Kopiere die Setup-Dateien mit Python aus diesem Repository in das Medium. Der Befehl erhält vorhandene Setup-Hooks und bricht bei einer Kollision ab.

```powershell
python .\prepare_windows_setup.py D:\Win11-Medium --layout media --server-url https://updates.example.org
```

Die Dateien landen unter `sources\$OEM$\$$\Setup\Scripts`. Windows Setup kopiert sie nach `%WINDIR%\Setup\Scripts`. Der Setup-Hook registriert einen SYSTEM-Task und startet ihn. Der Task wartet über begrenzte Wiederholungsversuche auf einen erreichbaren Broker mit fertigem Katalog. Weitere Start- und Anmeldeereignisse können ihn erneut auslösen, bis die Einrichtung erfolgreich ist. Status und Fehler stehen in `%WINDIR%\Setup\Scripts\PrivateWindowsUpdates\setup.log` und `first-boot.log`.

- **Nur mit LAN-HTTP.** Gib die ganze URL einschließlich `http://` und Port an und ergänze `--allow-http`. Verwende dafür ein vertrauenswürdiges, isoliertes Installationsnetz. Bei HTTPS muss die frische Windows-Installation dem Zertifikat vertrauen.
- **Updates nach dem Start suchen.** Ergänze `--agent-root D:\private-windows-updates\client` mit dem geprüften Checkout des Broker-Clients. Damit führt der Task nach der Einrichtung den Offline-Scan aus und legt bis zu drei gefundene Updates zum Installieren ab. Der Task installiert keine Updates und startet Windows nicht neu.
- **Vorhandenes Setup oder OEM-Schlüssel.** Nutze `--manual-hook` und rufe in deinem vorhandenen Setup-Hook oder als Administrator nach der ersten Anmeldung `%WINDIR%\Setup\Scripts\PrivateWindowsUpdates\Invoke-PwuFirstBoot.ps1 -Register` mit Windows PowerShell auf. Windows kann `SetupComplete.cmd` bei OEM-Schlüsseln überspringen. [Microsoft zu SetupComplete](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/add-a-custom-script-to-windows-setup) · [Erste Anmeldung mit FirstLogonCommands](https://learn.microsoft.com/en-us/windows-hardware/customize/desktop/unattend/microsoft-windows-shell-setup-firstlogoncommands)
- **Gemountetes Windows-Image.** Arbeite auf einer Kopie von `install.wim`, mounte den gewünschten Index schreibbar mit DISM und führe denselben Befehl mit `--layout image` und dem Mountverzeichnis aus. Erst nach erfolgreichem Staging das Image mit `DISM /Unmount-Image /MountDir:<Pfad> /Commit` übernehmen. `/Discard` verwirft die Änderung an der gemounteten Kopie. [Microsoft zu DISM](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/mount-and-modify-a-windows-image-using-dism)

Wenn Windows **bereits während der OOBE keinen Microsoft-Kontakt haben darf**, muss das Gerät vor dem ersten Start in ein Installationsnetz mit ausgehendem Internetzugriff gesperrt werden. Erlaube dort nur die lokale Infrastruktur, die Setup und Broker brauchen. Zum Abnahmetest gehören ein frischer Installationslauf auf der vorgesehenen Windows-Edition und ein Gateway-Protokoll für die gesamte Zeit von Setup bis zum ersten erfolgreichen PWU-Lauf.

## Erprobter Installationspfad

Windows 11 Enterprise LTSC 2024 wurde in einer VMware-VM über das vorbereitete Medium frisch installiert. Die VM hatte keine Standardroute ins Internet. Nach einer vorübergehenden HTTP-503-Antwort wiederholte der SYSTEM-Task die Katalogprüfung selbstständig und speicherte anschließend die Broker-Konfiguration. Der native Windows Update Agent las danach den über den Broker geladenen Offline-Katalog. Der Client lud das dabei gefundene Microsoft-Paket KB890830 (x64, v5.147) vollständig und prüfte dessen SHA-256. Nach Prüfung der Microsoft-Signatur lief das Paket in der VM separat im Erkennungsmodus mit Exitcode 0 und neuem Scanprotokoll. Die Installation kumulativer Windows-Updates und Office-Updates bleibt separat zu prüfen.

Für eine Installation mit Tailscale kann das Windows-MSI auf dem Medium liegen. Die erste Anmeldung im Tailnet braucht weiterhin eine Verbindung zum Tailscale-Koordinationsdienst. Falls die Registrierung ohne Browser erfolgen soll, erst nach der Installation einen einmalig nutzbaren Auth Key bereitstellen. Der Schlüssel gehört weder ins Installationsmedium noch in ein verteiltes Skript. [Windows-MSI](https://tailscale.com/docs/install/windows/msi) · [Auth Keys](https://tailscale.com/docs/features/access-control/auth-keys)

## Tests

- Windows PowerShell 5.1: `python tests/smoke_bootstrap.py`
- Installationsträger und gemountetes Image: `python -m unittest discover -s tests -p 'test_*.py'`
- SYSTEM-Task und Wiederholung: Windows-Job in GitHub Actions
- Docker: `bash tests/smoke_distribution.sh dist`

## English summary

The Docker image serves the Windows client bundle. Verify the release ZIP against the expected GitHub repository, workflow, and tag before extracting it. Run the bootstrap with `-CheckOnly` to test the server and catalog without changing the local configuration. A failed check preserves the previous configuration and returns exit code 1. Bare hostnames use HTTPS by default. Use `-AllowHttp` only for an explicitly entered HTTP address on a trusted LAN.
