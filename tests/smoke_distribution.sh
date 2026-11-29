#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass the directory for the downloaded artifacts.}
mkdir -p "$output"
image=pwu-client-smoke
docker build --tag "$image" .
container=$(docker run -d --rm --read-only --cap-drop=ALL --security-opt=no-new-privileges -p 127.0.0.1::8080 "$image")
trap 'docker stop "$container" >/dev/null' EXIT
endpoint="http://$(docker port "$container" 8080/tcp)"
ready=false
for attempt in {1..20}; do
    if curl --fail --silent --noproxy '*' --max-time 2 "$endpoint/bootstrap.ps1" -o "$output/bootstrap.ps1"; then
        ready=true
        break
    fi
    sleep 0.5
done
if [ "$ready" = false ]; then
    docker logs "$container"
    exit 1
fi
for file in pwu-client-bootstrap.zip pwu-client-bootstrap.zip.sha256; do
    curl --fail --silent --show-error --noproxy '*' --max-time 5 "$endpoint/$file" -o "$output/$file"
done
(
    cd "$output"
    sha256sum --check pwu-client-bootstrap.zip.sha256
    python3 - <<'PY'
from pathlib import Path
from zipfile import ZipFile

with ZipFile("pwu-client-bootstrap.zip") as archive:
    assert archive.testzip() is None
    assert set(archive.namelist()) == {
        "bootstrap/Bootstrap-PrivateWindows.ps1",
        "privacy-engine/Invoke-PrivacyAudit.ps1",
    }
    assert archive.read("bootstrap/Bootstrap-PrivateWindows.ps1") == Path("bootstrap.ps1").read_bytes()
PY
)
