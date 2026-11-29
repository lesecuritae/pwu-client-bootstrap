"""Exercise the first-boot Windows task on a disposable GitHub runner."""
from pathlib import Path
import json
import os
import shutil
import subprocess
import sys
import time

from smoke_bootstrap import broker

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from prepare_windows_setup import stage

TASK = "PrivateWindowsUpdates-FirstBoot"


def powershell(*arguments):
    return subprocess.run(
        ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", *arguments],
        text=True, capture_output=True, check=True, timeout=45,
    ).stdout


def wait_for(predicate, seconds):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(1)
    raise AssertionError(f"Timed out after {seconds} seconds")


def main():
    if os.name != "nt" or os.environ.get("GITHUB_ACTIONS") != "true":
        raise SystemExit("Run the first-boot task smoke test only on a disposable GitHub Windows runner.")

    windows = Path(os.environ["SystemRoot"])
    config_folder = Path(os.environ["ProgramData"]) / "PrivateWindowsUpdates"
    task_guard = f"if (Get-ScheduledTask -TaskName '{TASK}' -ErrorAction SilentlyContinue) {{ exit 1 }}"
    powershell("-Command", task_guard)
    if config_folder.exists():
        raise SystemExit(f"Refusing to use an existing {config_folder}")

    with broker() as (url, catalog, calls):
        catalog.clear()
        payload = stage(windows.parent, "image", url, allow_http=True, manual=True)
        marker = payload / "first-boot.complete"
        logfile = payload / "first-boot.log"
        filename = config_folder / "server-config.json"
        try:
            powershell("-File", str(payload / "Invoke-PwuFirstBoot.ps1"), "-Register")
            stop_phrase = "Der Task versucht es erneut."
            wait_for(lambda: logfile.is_file() and stop_phrase.encode("utf-16-le") in logfile.read_bytes(), 45)
            assert not filename.exists() and not marker.exists()
            catalog.update(sha256="a" * 64, size=1234)
            wait_for(marker.is_file, 105)
            wait_for(lambda: not powershell("-Command",
                f"Get-ScheduledTask -TaskName '{TASK}' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty TaskName").strip(), 15)
            assert json.loads(filename.read_text(encoding="utf-8"))["ServerUrl"] == url
            assert calls.count("/api/v1/catalogs/windows/latest/info") >= 2
            print("SYSTEM first-boot task retried and saved a ready broker configuration.")
        finally:
            powershell("-Command",
                f"Get-ScheduledTask -TaskName '{TASK}' -ErrorAction SilentlyContinue | "
                "Stop-ScheduledTask -ErrorAction SilentlyContinue; "
                f"Get-ScheduledTask -TaskName '{TASK}' -ErrorAction SilentlyContinue | "
                "Unregister-ScheduledTask -Confirm:$false")
            shutil.rmtree(payload)
            if config_folder.exists():
                shutil.rmtree(config_folder)


if __name__ == "__main__":
    main()
