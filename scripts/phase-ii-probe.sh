#!/bin/sh
# Run from a macOS login session. Only the two uniquely named demo copies run.
set -eu
cd "$(dirname "$0")/.."
repo=$PWD
root=$(mktemp -d "$TMPDIR/sidepad-probe.XXXXXX")
mkdir "$root/shots"
echo "$root"
unset SIDEPAD_LIVE_DEEPSEEK_V2 SIDEPAD_LIVE_CODEX
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
for label in before after; do
    cd "$repo"
    dir="$root/$label"
    mkdir "$dir"
    if [ "$label" = before ]; then
        git archive 315ad672001cd529a19502a620abb4d6bcf70c83 Package.swift Sources Tests scripts Info.plist | tar -xf - -C "$dir"
    else
        cp -R Package.swift Sources Tests scripts Info.plist "$dir"
    fi
    cp scripts/probes/WorkspaceProbe.swift "$dir/Sources/SidePad/"
    cd "$dir"
    python3 - "$label" <<'PY'
import pathlib,sys
def patch(name,before,after):
    p=pathlib.Path(name)
    s=p.read_text()
    assert before in s
    p.write_text(s.replace(before,after,1))
patch('Sources/SidePad/SidePadApp.swift','NSLog("Side Pad started")','Task { await WorkspaceProbe.run(controller) }')
patch('Sources/SidePad/AI/AISettingsStore.swift','func refreshCredentialStatus() {','func refreshCredentialStatus() { if Bundle.main.object(forInfoDictionaryKey: "SidePadDemo") != nil { return }')
if sys.argv[1]=='after':
    patch('scripts/build-threads-app.sh','swift build --disable-sandbox','swift build --disable-sandbox -Xswiftc -DPHASE_TWO')
PY
    sh scripts/build-threads-app.sh --demo-v2
    app="$dir/.build/SidePad Threads V2 Demo.app"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier local.SidePad.PhaseProbe.$label.$(uuidgen)" "$app/Contents/Info.plist"
    codesign --force --sign - "$app"
    mkdir -p "$dir/.build/Threads V2 Demo Data" "$dir/.build/Demo Workspace-v1"
    /usr/libexec/PlistBuddy -c 'Print :SidePadDemoV2' "$app/Contents/Info.plist" | grep -qx true
    export SIDEPAD_PROBE_LABEL="$label" SIDEPAD_PROBE_OUTPUT="$root/shots"
    export SIDEPAD_PROBE_START="$(python3 -c 'import time; print(time.time())')"
    "$app/Contents/MacOS/SidePad"
    if [ "$label" = after ]; then
        SIDEPAD_PROBE_REOPEN=1 "$app/Contents/MacOS/SidePad"
    fi
done
echo "Isolated results in $root/shots"
