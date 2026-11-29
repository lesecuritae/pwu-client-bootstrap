"""Check the staging contract without touching a real installation image."""
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from prepare_windows_setup import stage


class SetupMediaTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def media(self):
        (self.root / "sources").mkdir()
        return self.root / "sources" / "$OEM$" / "$$" / "Setup" / "Scripts"

    def image(self):
        (self.root / "Windows/System32").mkdir(parents=True)
        return self.root / "Windows/Setup/Scripts"

    def test_media_with_native_hook(self):
        scripts = self.media()
        payload = stage(self.root, "media", "https://updates.example.org/")
        self.assertEqual(payload, scripts / "PrivateWindowsUpdates")
        self.assertIn(b"-Register", (scripts / "SetupComplete.cmd").read_bytes())
        self.assertIn(b"\r\n", (scripts / "SetupComplete.cmd").read_bytes())
        for path in ("bootstrap/Bootstrap-PrivateWindows.ps1",
                     "privacy-engine/Invoke-PrivacyAudit.ps1", "Invoke-PwuFirstBoot.ps1"):
            self.assertTrue((payload / path).is_file())
        self.assertEqual(json.loads((payload / "setup.json").read_text()), {
            "Version": 1, "ServerUrl": "https://updates.example.org", "AllowHttp": False, "Scan": False,
        })

    def test_image_preserves_existing_hook(self):
        scripts = self.image()
        scripts.mkdir(parents=True)
        hook = scripts / "SetupComplete.cmd"
        hook.write_bytes(b"local setup hook")
        with self.assertRaises(FileExistsError):
            stage(self.root, "image", "https://updates.example.org")
        self.assertEqual(list(scripts.iterdir()), [hook])
        payload = stage(self.root, "image", "https://updates.example.org", manual=True)
        self.assertEqual(hook.read_bytes(), b"local setup hook")
        self.assertTrue((payload / "setup.json").is_file())
        with self.assertRaises(FileExistsError):
            stage(self.root, "image", "https://updates.example.org", manual=True)

    def test_download_only_agent_and_explicit_http(self):
        self.media()
        client = self.root / "fixture-client"
        for item in ("common/ClientHelpers.psm1", "update-agent/Invoke-UpdateCheck.ps1"):
            file = client / item
            file.parent.mkdir(parents=True)
            file.write_text("# fixture", encoding="utf-8")
        with self.assertRaises(ValueError):
            stage(self.root, "media", "http://192.0.2.110:8711", agent=client)
        payload = stage(self.root, "media", "http://192.0.2.110:8711", agent=client, allow_http=True)
        config = json.loads((payload / "setup.json").read_text())
        self.assertTrue(config["Scan"] and config["AllowHttp"])
        self.assertEqual(len(list((payload / "update-agent").iterdir())), 1)

    def test_rejects_credentials_and_invalid_port(self):
        scripts = self.media()
        for url in ("https://user:pw@example.org", "https://example.org:0", "https://example.org?key=1"):
            with self.subTest(url=url), self.assertRaises(ValueError):
                stage(self.root, "media", url)
        self.assertFalse(scripts.exists())

    def test_refuses_missing_agent_files_before_staging(self):
        scripts = self.media()
        with self.assertRaises(FileNotFoundError):
            stage(self.root, "media", "https://updates.example.org", agent=self.root)
        self.assertFalse(scripts.exists())


if __name__ == "__main__":
    unittest.main()
