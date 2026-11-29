"""Prepare the two-script distribution for the static file server."""

from hashlib import sha256
from pathlib import Path
from urllib.parse import urlsplit
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo
import argparse


def validate_server_url(server_url: str) -> str:
    url = urlsplit(server_url)
    if (
        url.scheme not in {"http", "https"}
        or not url.hostname
        or url.username is not None
        or url.password is not None
        or "?" in server_url
        or "#" in server_url
        or "\\" in server_url
        or any(c.isspace() or ord(c) < 32 for c in server_url)
    ):
        raise ValueError("PWU_SERVER_URL must be an HTTP(S) URL without credentials, query or fragment")
    # Accessing port also detects malformed or out-of-range port numbers.
    if url.port == 0:
        raise ValueError("PWU_SERVER_URL cannot use port zero")
    return server_url.rstrip("/")


def package(destination: Path, server_url: str) -> None:
    source = Path(__file__).resolve().parent
    bootstrap = Path("bootstrap/Bootstrap-PrivateWindows.ps1")
    audit = Path("privacy-engine/Invoke-PrivacyAudit.ps1")
    script = (source / bootstrap).read_bytes()
    if server_url:
        server_url = validate_server_url(server_url)
        placeholder = b'$DefaultServerUrl = "https://CHANGE-ME.example.ts.net"'
        if script.count(placeholder) != 1:
            raise ValueError("Bootstrap URL placeholder missing or duplicated")
        literal = server_url.replace("'", "''")
        script = script.replace(placeholder, f"$DefaultServerUrl = '{literal}'".encode())

    destination.mkdir(parents=True, exist_ok=True)
    (destination / "bootstrap.ps1").write_bytes(script)
    archive = destination / "pwu-client-bootstrap.zip"
    with ZipFile(archive, "w") as bundle:
        for path, data in ((bootstrap, script), (audit, (source / audit).read_bytes())):
            entry = ZipInfo(path.as_posix())
            bundle.writestr(entry, data, compress_type=ZIP_DEFLATED)
    checksum = sha256(archive.read_bytes()).hexdigest()
    (destination / f"{archive.name}.sha256").write_text(f"{checksum}  {archive.name}\n", encoding="ascii")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--server-url", default="")
    args = parser.parse_args()
    package(args.destination, args.server_url)
