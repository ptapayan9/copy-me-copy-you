import hashlib
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

package = runpy.run_path("Scripts/inspect-package.py")
release = runpy.run_path("Scripts/release")
app = "Copy Me Copy You.app"


class DistributionChecks(unittest.TestCase):
    def test_local_signature_refused(self):
        check = subprocess.run(["Scripts/check-signature", "build/" + app, "dev.copyme.copyyou"],
                               capture_output=True, text=True)
        self.assertNotEqual(check.returncode, 0)
        self.assertIn("Developer ID Application signature required", check.stderr)

    def test_unexpected_contents(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            shutil.copytree(Path("build") / app, root / app)
            shutil.copyfile("Setup.txt", root / "Start Here.txt")
            (root / "Applications").symlink_to("/Applications")
            package["inspect"](root)
            extra = root / app / "Contents/Resources/unexpected.txt"
            extra.write_text("unexpected")
            with self.assertRaisesRegex(SystemExit, "Unexpected app entry"):
                package["inspect"](root)
            extra.unlink()
            (root / "Applications").unlink()
            (root / "Applications").symlink_to("/tmp")
            with self.assertRaisesRegex(SystemExit, "shortcut"):
                package["inspect"](root)

    def test_draft_provenance_and_digests(self):
        files = {"fixture.dmg": b"abc", "SHA256SUMS": b"example"}
        fixture = {"tagName": "v1.0.0", "targetCommitish": "expected", "isDraft": True, "isPrerelease": False,
                   "assets": [{"name": name, "id": i, "size": len(data), "downloadCount": 0,
                               "digest": "sha256:" + hashlib.sha256(data).hexdigest()}
                              for i, (name, data) in enumerate(files.items())]}
        def validate(value, assets=files):
            release["validate"](value, "v1.0.0", "expected", False, assets)
        validate(fixture)
        for change in [{"tagName": "v0.1.0"}, {"targetCommitish": "other"}, {"isDraft": False},
                       {"isPrerelease": True}, {"assets": fixture["assets"][:1]}]:
            with self.assertRaises(SystemExit):
                validate(dict(fixture, **change))
        with self.assertRaisesRegex(SystemExit, "digest mismatch"):
            validate(fixture, dict(files, **{"fixture.dmg": b"bad"}))
        ids = release["asset_ids"](fixture)
        fixture["assets"][0]["downloadCount"] += 1
        self.assertEqual(ids, release["asset_ids"](fixture))
        fixture["assets"][0]["id"] += 100
        self.assertNotEqual(ids, release["asset_ids"](fixture))
        with patch.object(subprocess, "check_output", return_value=b"xyz"):
            with self.assertRaisesRegex(SystemExit, "download mismatch"):
                release["verify_latest"](files)

    def test_readme_update_is_scoped(self):
        with tempfile.TemporaryDirectory() as folder:
            doc = Path(folder) / "README.md"
            doc.write_text("title\n<!-- release-link -->\npending\n<!-- /release-link -->\nfooter\n")
            update = release["readme_link"]
            with patch.dict(update.__globals__, ROOT=Path(folder)):
                update()
                value = doc.read_text()
                self.assertIn("/releases/latest/download/Copy-Me-Copy-You.dmg", value)
                self.assertIn("/releases/latest/download/SHA256SUMS", value)
                self.assertTrue(value.startswith("title\n") and value.endswith("footer\n"))
                doc.write_text("no markers")
                with self.assertRaises(SystemExit):
                    update()
                self.assertEqual(doc.read_text(), "no markers")


if __name__ == "__main__":
    unittest.main(verbosity=2)
