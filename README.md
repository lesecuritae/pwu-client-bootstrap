# PWU Client Bootstrap

![Schild mit Update-Pfeilen zwischen Server und Windows-Client](assets/banner.png)

PowerShell-Client und Docker-Downloadserver für eine selbst gehostete Windows- und Office-Update-Infrastruktur.

Das Windows-Skript prüft den Rechner und die Erreichbarkeit des Update-Servers, führt mit dem ZIP-Paket einen lokalen Datenschutz-Audit aus und schreibt die Serveradresse nach `C:\ProgramData\PrivateWindowsUpdates\server-config.json`. Es prüft außerdem, ob der Server Katalogmetadaten liefert. Für das Schreiben unter `ProgramData` kann eine administrative PowerShell erforderlich sein.

Der Docker-Container liefert den Client aus. Der eigentliche Update-Server wird separat vorausgesetzt. Der Audit liest lokale Einstellungen und wendet keine Härtung an. Der Bootstrap versucht einmal, den Microsoft-Verbindungstest zu erreichen, um eine bestehende Netzwerksperre zu prüfen.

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

Für den vollständigen Ablauf `pwu-client-bootstrap.zip` und die Prüfsumme `pwu-client-bootstrap.zip.sha256` vom Downloadserver laden. Die SHA-256-Prüfsumme lässt sich mit `Get-FileHash .\pwu-client-bootstrap.zip` vergleichen. Das ZIP entpacken und beide Skripte vor dem Start prüfen. Ihre relativen Pfade bleiben erhalten.

```powershell
Expand-Archive .\pwu-client-bootstrap.zip -DestinationPath .\pwu-client-bootstrap
Set-Location .\pwu-client-bootstrap
.\bootstrap\Bootstrap-PrivateWindows.ps1
```

Ohne Voreinstellung fragt der Client in einer interaktiven Windows-PowerShell nach der Serveradresse. Eine Adresse ohne Schema wird als HTTP interpretiert. Für nicht interaktive Ausführung den Server beim Build vorbelegen oder beim Aufruf angeben.

```powershell
.\bootstrap\Bootstrap-PrivateWindows.ps1 -ServerUrl https://updates.example.org
```

### Einzeiler für einen eigenen HTTPS-Downloadserver

Bei einem mit `PWU_SERVER_URL` gebauten Image ist der parameterlose Einzeiler verfügbar. Er führt den vom Server gelieferten Code direkt aus. Für eine prüfbare Ausführung mit lokalem Datenschutz-Audit das ZIP verwenden. Der Einzeiler überspringt den lokalen Audit und meldet dafür `HARDEN SKIPPED`.

```powershell
irm https://downloads.example.org/bootstrap.ps1 | iex
```

## English summary

Build the Docker image to serve the Windows client bundle. Extract the ZIP and run the bootstrap script in Windows PowerShell. Set `PWU_SERVER_URL` at build time or pass `-ServerUrl` to select your existing update server. The bundle includes a read-only privacy audit.
