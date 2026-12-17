"""Check the signed app for the target Mac, including the relevant Sparkle slices."""

import argparse
from pathlib import Path
import plistlib
import re
import subprocess


# Keep the release requirement independent of the settings used to build the app.
BASELINE = "14.0"


def version(value, source):
    if not isinstance(value, str) or not re.fullmatch(r"[0-9]+(?:\.[0-9]+){0,2}", value):
        raise SystemExit(f"{source}: missing or invalid macOS version {value!r}")
    parts = tuple(map(int, value.split(".")))
    return parts + (0,) * (3 - len(parts))


def check_version(value, source, *, main=False):
    minimum = version(value, source)
    target = version(BASELINE, "release baseline")
    if minimum > target or (main and minimum != target):
        expected = BASELINE if main else f"{BASELINE} or earlier"
        raise SystemExit(f"{source}: requires macOS {value}, expected {expected}")


def check_plist(path, arch, *, main=False):
    info = plistlib.loads(path.read_bytes())
    if main or "LSMinimumSystemVersion" in info:
        check_version(info.get("LSMinimumSystemVersion"), f"{path} LSMinimumSystemVersion", main=main)
    overrides = info.get("LSMinimumSystemVersionByArchitecture", {})
    if arch in overrides:
        check_version(overrides[arch], f"{path} LSMinimumSystemVersionByArchitecture[{arch}]", main=main)


def check_binary(path, arch, *, main=False):
    # vtool fails when the requested slice is absent. Read minos, not the build SDK.
    result = subprocess.run(
        ["xcrun", "vtool", "-arch", arch, "-show-build", str(path)],
        stdout=subprocess.PIPE, text=True,
    )
    if result.returncode:
        raise SystemExit(f"{path}: cannot inspect the {arch} slice")
    versions = re.findall(r"^\s*platform\s+MACOS\s+minos\s+(\S+)", result.stdout, re.MULTILINE)
    if len(versions) != 1:
        raise SystemExit(f"{path}: expected one macOS build version for {arch}")
    check_version(versions[0], f"{path} ({arch}) minos", main=main)
    print(f"{arch} {path.name}: macOS {versions[0]}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("arch", choices=("arm64", "x86_64"))
    args = parser.parse_args()
    contents = args.app / "Contents"
    check_plist(contents / "Info.plist", args.arch, main=True)
    check_binary(contents / "MacOS/SnapClip", args.arch, main=True)

    # Walk the real framework versions once, skipping aliases such as Versions/Current.
    for path in sorted((contents / "Frameworks").rglob("*")):
        if path.is_symlink() or not path.is_file():
            continue
        if path.name == "Info.plist":
            check_plist(path, args.arch)
        elif path.suffix == ".dylib" or path.stat().st_mode & 0o111:
            check_binary(path, args.arch)


if __name__ == "__main__":
    main()
