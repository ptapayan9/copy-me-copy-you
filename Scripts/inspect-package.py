import plistlib
import re
import subprocess
import sys
from pathlib import Path


def check(ok, reason):
    if not ok:
        raise SystemExit("Installer rejected. " + reason)


def read(*command):
    return subprocess.check_output(command, stderr=subprocess.PIPE)


def inspect(root):
    app = root / "Copy Me Copy You.app"
    guide = root / "Start Here.txt"
    link = root / "Applications"
    allowed = {app.name, guide.name, link.name, ".fseventsd", ".Trashes", ".Spotlight-V100",
               ".metadata_never_index", ".DS_Store"}
    check(all(p.name in allowed for p in root.iterdir()), "Unexpected disk contents.")
    check(app.is_dir() and not app.is_symlink(), "App missing or redirected.")
    check(guide.is_file() and not guide.is_symlink(), "Guide missing or redirected.")
    check(link.is_symlink() and link.readlink() == Path("/Applications"), "Wrong Applications shortcut.")
    files = {"Contents/Info.plist", "Contents/MacOS/Point", "Contents/Resources/Point.icns",
             "Contents/_CodeSignature/CodeResources"}
    expected = files | {"Contents", "Contents/Resources", "Contents/MacOS", "Contents/_CodeSignature"}
    entries = set()
    for path in app.rglob("*"):
        name = str(path.relative_to(app))
        check(not path.is_symlink() and (path.is_file() if name in files else path.is_dir()), "Unexpected app entry.")
        check(not path.stat().st_mode & 0o6022, "Unsafe app file permissions.")
        entries.add(name)
    check(entries == expected, "The app does not match its file list.")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    check(info == plistlib.loads(Path("Mac/Info.plist").read_bytes()), "Release metadata differs from source.")
    check(info["CFBundleIdentifier"] == "dev.copyme.copyyou" and info["CFBundleExecutable"] == "Point",
          "Incorrect application identity.")
    binary = app / "Contents/MacOS/Point"
    check(read("lipo", "-archs", binary).strip() == b"arm64", "Unexpected architecture.")
    dependencies = read("otool", "-L", binary).decode().splitlines()[1:]
    check(dependencies and all(line.strip().startswith(("/System/Library/", "/usr/lib/")) for line in dependencies),
          "Non-system library dependency.")
    entitlements = read("codesign", "--display", "--entitlements", "-", app)
    check(not entitlements or plistlib.loads(entitlements) == {}, "Unreviewed entitlements.")
    private = re.compile(rb"/Users/[^/]+/|/private/var/folders/|-----BEGIN [A-Z ]*PRIVATE KEY-----|"
                         rb"gh[pousr]_[a-zA-Z0-9]{27,}|github_pat_[a-zA-Z0-9_]{45,}|"
                         rb"(?:AKIA|ASIA)[0-9A-Z]{16}|sk-[a-zA-Z0-9_-]{40,}")
    for path in [guide, *(app / f for f in files)]:
        check(not private.search(path.read_bytes()), "Possible local path or credential in " + path.name)
    print("PASS package contents, identity, permissions, entitlements, dependencies and credential checks")


if __name__ == "__main__":
    inspect(Path(sys.argv[1]))
