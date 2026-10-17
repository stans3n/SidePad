#!/usr/bin/env python3
"""Build an isolated, disposable GUI preview from this or a baseline checkout."""
import argparse
import os
from pathlib import Path
import plistlib
import re
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--source", type=Path, default=Path(__file__).resolve().parents[1])
parser.add_argument("--label", default="Preview")
parser.add_argument("--output", type=Path)
args = parser.parse_args()
if not re.fullmatch(r"[A-Za-z0-9-]+", args.label):
    parser.error("--label must contain only letters, numbers and hyphens")
source = args.source.resolve()
output = args.output or source / ".build" / "preview"
app = output.resolve() / f"SidePad {args.label} QA.app"
executable = app / "Contents" / "MacOS" / "SidePadPreview"
executable.parent.mkdir(parents=True, exist_ok=True)
info = plistlib.loads((source / "Info.plist").read_bytes())
info.update(CFBundleExecutable="SidePadPreview", CFBundleIdentifier="local.SidePad.QA." + args.label,
            CFBundleName=f"SidePad {args.label} QA")
(app / "Contents" / "Info.plist").write_bytes(plistlib.dumps(info))
sources = sorted(p for p in (source / "Sources" / "SidePad").glob("*.swift")
                 if p.name != "SidePadApp.swift")
driver = Path(__file__).with_name("PreviewApp.swift")
subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
                "-module-name", "SidePadPreview", *map(str, sources), str(driver),
                "-o", str(executable)], env=os.environ.copy(), check=True)
subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True)
print(app)
