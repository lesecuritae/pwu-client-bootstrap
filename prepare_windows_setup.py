"""Stage a PWU bootstrap on writable Windows media or an offline Windows image."""
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import urlsplit
import argparse
import json
import shutil

from package_client import validate_server_url

ROOT = Path(__file__).resolve().parent
PUBLIC_FILES = (
    "bootstrap/Bootstrap-PrivateWindows.ps1",
    "privacy-engine/Invoke-PrivacyAudit.ps1",
)
AGENT_FILES = (
    "common/ClientHelpers.psm1",
    "update-agent/Invoke-UpdateCheck.ps1",
)
PAYLOAD = "PrivateWindowsUpdates"


def stage(root: Path, layout: str, server_url: str, *, allow_http=False, agent=None, manual=False):
    url = validate_server_url(server_url)
    if urlsplit(url).scheme == "http" and not allow_http:
        raise ValueError("HTTP requires --allow-http and a trusted deployment network.")
    if layout == "media":
        if not (root / "sources").is_dir():
            raise ValueError("Use a writable Windows installation media directory containing sources/.")
        subdirs = ("sources", "$OEM$", "$$", "Setup", "Scripts")
    elif layout == "image":
        if not (root / "Windows/System32").is_dir():
            raise ValueError("Use the root of a mounted offline Windows image.")
        subdirs = ("Windows", "Setup", "Scripts")
    else:
        raise ValueError(f"Unsupported layout: {layout}")

    scripts = root
    if root.is_symlink():
        raise ValueError("The destination must not be a symbolic link.")
    for name in subdirs:
        scripts /= name
        if scripts.is_symlink():
            raise ValueError(f"Refusing a symbolic link in the Windows Setup destination: {scripts}")

    hook = scripts / "SetupComplete.cmd"
    payload = scripts / PAYLOAD
    if payload.exists() or payload.is_symlink():
        raise FileExistsError(f"A PWU payload already exists: {payload}")
    if not manual and (hook.exists() or hook.is_symlink()):
        raise FileExistsError(f"An existing SetupComplete.cmd is present. Use --manual-hook to keep it: {hook}")

    files = [(ROOT / name, name) for name in PUBLIC_FILES]
    if agent is not None:
        files += [(agent / name, name) for name in AGENT_FILES]
    files += [(ROOT / "provisioning/Invoke-PwuFirstBoot.ps1", "Invoke-PwuFirstBoot.ps1")]
    if missing := [source for source, _ in files if not source.is_file()]:
        raise FileNotFoundError(f"Missing PWU source file: {missing[0]}")

    scripts.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="pwu-stage-", dir=scripts) as temporary:
        staged = Path(temporary) / PAYLOAD
        staged.mkdir()
        for source, name in files:
            target = staged / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
        (staged / "setup.json").write_text(json.dumps({
            "Version": 1,
            "ServerUrl": url,
            "AllowHttp": allow_http,
            "Scan": agent is not None,
        }, indent=2) + "\n", encoding="utf-8")
        payload.mkdir()
        try:
            shutil.copytree(staged, payload, dirs_exist_ok=True)
            if not manual:
                data = (ROOT / "provisioning/SetupComplete.cmd").read_text(encoding="ascii")
                stream = hook.open("x", encoding="ascii", newline="\r\n")
                try:
                    with stream:
                        stream.write(data)
                except OSError:
                    hook.unlink()
                    raise
        except BaseException:
            shutil.rmtree(payload)
            raise
    return payload


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--layout", choices=("media", "image"), required=True)
    parser.add_argument("--server-url", required=True)
    parser.add_argument("--allow-http", action="store_true")
    parser.add_argument("--manual-hook", action="store_true",
                        help="Stage the payload without creating or changing SetupComplete.cmd.")
    parser.add_argument("--agent-root", type=Path,
                        help="Trusted client directory from the PWU broker repo. Enables download-only scanning.")
    args = parser.parse_args()
    try:
        payload = stage(args.root, args.layout, args.server_url, allow_http=args.allow_http,
                        agent=args.agent_root, manual=args.manual_hook)
    except (ValueError, OSError) as error:
        parser.exit(1, f"PWU staging failed: {error}\n")
    print(payload)


if __name__ == "__main__":
    main()
