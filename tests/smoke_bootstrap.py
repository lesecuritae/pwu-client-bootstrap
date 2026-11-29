"""Exercise the distributed PowerShell script against a disposable broker."""
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
from zipfile import ZipFile
import json
import os
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from package_client import package


@contextmanager
def broker():
    calls = []
    catalog = {"sha256": "a" * 64, "size": 1234}

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            calls.append(self.path)
            if self.path == "/api/v1/health":
                data = {"status": "ok"}
            elif self.path == "/api/v1/catalogs/windows/latest/info" and catalog:
                data = catalog
            else:
                self.send_error(404)
                return
            body = json.dumps(data).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_args):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield f"http://127.0.0.1:{server.server_port}", catalog, calls
        finally:
            server.shutdown()
            thread.join()


def phases(stdout):
    lines = stdout.splitlines()
    return {row["Phase"]: row["State"] for row in json.loads("\n".join(lines[lines.index("["):]))}


def main():
    if os.name != "nt":
        raise SystemExit("Run this test on native Windows PowerShell 5.1.")

    with TemporaryDirectory() as temp, broker() as (url, catalog, calls):
        path = Path(temp)
        package(path, url)
        with ZipFile(path / "pwu-client-bootstrap.zip") as archive:
            assert archive.testzip() is None
            archive.extractall(path / "client")
        script = path / "client/bootstrap/Bootstrap-PrivateWindows.ps1"
        config = path / "server-config.json"
        old = b'{"ServerUrl":"https://previous.example.org"}'
        config.write_bytes(old)
        attempted = []

        def run(*args, destination=config, expected=0):
            result = subprocess.run(
                ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
                 "-File", str(script), "-ConfigPath", str(destination), *args],
                capture_output=True, text=True, timeout=45,
            )
            assert result.returncode == expected, (result.returncode, result.stdout, result.stderr)
            attempted.append(args)
            return phases(result.stdout)

        assert run(expected=1)["PRECHECK"] == "FAILED"
        assert not calls and config.read_bytes() == old
        assert run("-AllowHttp", "-CheckOnly")["CONFIGURE"] == "SKIPPED"
        assert config.read_bytes() == old
        catalog["sha256"] = "not-a-valid-hash"
        assert run("-AllowHttp", expected=1)["VALIDATE"] == "FAILED"
        assert config.read_bytes() == old
        catalog.clear()
        assert run("-AllowHttp", expected=1)["VALIDATE"] == "FAILED"
        assert config.read_bytes() == old
        catalog.update(sha256="a" * 64, size=1234)

        assert run("-AllowHttp", "-ServerUrl", "http://127.0.0.1:1", expected=1)["CONNECT"] == "FAILED"
        assert config.read_bytes() == old
        impossible = config / "cannot-write-here.json"
        assert run("-AllowHttp", destination=impossible, expected=1)["CONFIGURE"] == "FAILED"
        assert config.read_bytes() == old
        assert run("-AllowHttp")["READY"] == "READY"
        assert json.loads(config.read_text(encoding="utf-8"))["ServerUrl"] == url
        new = path / "new" / "server-config.json"
        assert run("-AllowHttp", destination=new)["CONFIGURE"] == "OK"
        assert json.loads(new.read_text(encoding="utf-8"))["ServerUrl"] == url
        assert not list(path.rglob(".pwu-config-*.tmp"))
        print(f"{len(attempted)} native Windows bootstrap cases passed.")


if __name__ == "__main__":
    main()
