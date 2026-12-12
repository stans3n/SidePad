"""Build and verify a complete macOS bundle before touching any prior install."""
import datetime
import pathlib
import plistlib
import shutil
import subprocess
import sys
import tempfile

Path = pathlib.Path
root = Path(__file__).resolve().parent.parent
build = root / ".build"
binary, variant = Path(sys.argv[1]), sys.argv[2]
info = plistlib.loads((root / "Info.plist").read_bytes())
name = "SidePad"
demo = variant in ("--demo", "--demo-preview", "--demo-v2")
if demo:
    v2 = variant == "--demo-v2"
    name += " Threads V2 Demo" if v2 else " Threads Demo"
    info["CFBundleIdentifier"] = "local.SidePad.ThreadsV2Demo" if v2 else "local.SidePad.ThreadsDemo"
    info["SidePadDemo"] = True
    if v2:
        info["SidePadDemoV2"] = True
    if variant == "--demo-preview":
        info["SidePadDemoPreview"] = True
info["CFBundleName"] = info["CFBundleDisplayName"] = name
destination = build / (name + ".app")


def run(*cmd):
    subprocess.run(cmd, check=True)


def ensure_stopped():
    # Check the bundle ID, so running an isolated QA app cannot block a main build.
    # Fail closed if Launch Services cannot be queried.
    result = subprocess.check_output([
        "/usr/bin/swift", "-e", """import AppKit
let apps = NSRunningApplication.runningApplications(withBundleIdentifier: CommandLine.arguments.last!)
print(apps.filter { !$0.isTerminated }.count)""", info["CFBundleIdentifier"]
    ], text=True)
    if result.strip() != "0":
        sys.exit(f"{name} is running. Save temporary input, quit normally and run the build again. No bundle replaced.")


def replace(staged, temporary):
    candidates = [destination]
    if not demo:
        candidates.extend([build / "SidePad Threads.app",
                           build / "Adaptive-Glass-20261212" / "SidePad Threads.app"])
    previous = []
    for app in candidates:
        if app.is_symlink() or app.parent.resolve() != app.parent:
            sys.exit(f"Unexpected symbolic link at {app}")
        if not app.exists():
            continue
        old = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        if old.get("CFBundleIdentifier") != info["CFBundleIdentifier"] or old.get("CFBundleExecutable") != "SidePad":
            sys.exit(f"Unexpected bundle at {app}")
        previous.append(app)

    ensure_stopped()
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S-%f")
    if previous and not demo:
        archive = build / "SidePad-Archives" / stamp
        archive.mkdir(parents=True)
        for index, app in enumerate(previous):
            saved = archive / f"{index}-{app.stem}.zip"
            run("/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app, saved)
            run("/usr/bin/unzip", "-tq", saved)
            print(f"Archived {app} at {saved}")

    ensure_stopped()
    moved = {}
    try:
        for index, app in enumerate(previous):
            retired = temporary / f"previous-{index}"
            app.rename(retired)
            moved[app] = retired
        staged.rename(destination)
    except BaseException:
        for app, retired in moved.items():
            retired.rename(app)
        raise


with tempfile.TemporaryDirectory(prefix=".sidepad-stage-", dir=build) as stage:
    staged = Path(stage) / destination.name
    contents = staged / "Contents"
    (contents / "MacOS").mkdir(parents=True)
    (contents / "Resources").mkdir()
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    executable = contents / "MacOS/SidePad"
    shutil.copy2(binary / "SidePad", executable)
    resources = "SidePad_SidePad.bundle"
    run("/usr/bin/ditto", binary / resources, contents / "Resources" / resources)
    for asset in ("SidePad.icns", "SidePadTemplate.png", "SidePadTemplate@2x.png"):
        shutil.copy2(root / "Brand" / asset, contents / "Resources" / asset)
    run("/usr/bin/codesign", "--force", "--sign", "-", staged)
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", staged)
    report = subprocess.check_output([executable, "--verify-resources"], text=True)
    if str(contents / "Resources" / resources) not in report:
        sys.exit("Resource check did not use the staged bundle.")
    print(report.strip())
    # Exercise another location to catch paths accidentally resolved against SwiftPM's build tree.
    moved = Path(stage) / "Moved" / destination.name
    moved.parent.mkdir()
    staged.rename(moved)
    moved_report = subprocess.check_output([moved / "Contents/MacOS/SidePad", "--verify-resources"],
                                            cwd=moved.parent, text=True)
    if str(moved / "Contents/Resources" / resources) not in moved_report or "Icons verified" not in moved_report:
        sys.exit("Moved bundle did not resolve its own resources.")
    print(moved_report.strip())
    if variant != "--verify-only":
        replace(moved, Path(stage))
        print(destination)
