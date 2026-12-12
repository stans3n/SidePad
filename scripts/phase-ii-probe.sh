#!/bin/sh
# From a logged-in Mac. Compile instrumentation only into temporary V2 demos.
set -eu
cd "$(dirname "$0")/.."
repo=$PWD
root=$(mktemp -d /private/tmp/sidepad-layout.XXXXXX)
mkdir "$root/shots"
echo "$root"
unset SIDEPAD_LIVE_CODEX SIDEPAD_LIVE_DEEPSEEK_V2 SIDEPAD_LIVE_DEEPSEEK
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
case "${1:-both}" in
    before|after|gestures-080|gestures-081) variants="$1" ;;
    both) variants="before after" ;;
    *) echo "usage: sh scripts/phase-ii-probe.sh [before|after|both|gestures-080|gestures-081]" >&2; exit 2 ;;
esac
for label in $variants; do
    cd "$repo"
    dir="$root/$label"
    mkdir "$dir"
    if [ "$label" = before ]; then
        git archive c56097a9bf780d20bfeb7a9bfb747ab50d9020e8 Package.swift Sources Tests scripts Info.plist | tar -xf - -C "$dir"
    elif [ "$label" = gestures-080 ]; then
        git archive 2315e27 Package.swift Sources Tests scripts Info.plist | tar -xf - -C "$dir"
    else
        cp -R Package.swift Sources Tests scripts Info.plist "$dir"
    fi
    case "$label" in
        gestures-*) cp scripts/probes/GestureProbe.swift "$dir/Sources/SidePad/" ;;
        *) cp scripts/probes/WorkspaceProbe.swift "$dir/Sources/SidePad/" ;;
    esac
    if [ "$label" = after ]; then cp scripts/probes/Measurements.swift "$dir/Sources/SidePad/"; fi
    cd "$dir"
    python3 - "$label" <<'PYTHON'
import pathlib,sys
def patch(name,before,after):
    p=pathlib.Path(name)
    s=p.read_text()
    assert before in s, (name,before)
    p.write_text(s.replace(before,after,1))
old = sys.argv[1] == 'before'
if not old:
    patch("Sources/SidePad/WorkspaceStore.swift", "let data = try JSONEncoder().encode(snapshot)",
          "Measurements.encoded += 1\n            let data = try JSONEncoder().encode(snapshot)")
    patch("Sources/SidePad/WebContent.swift", "func load(_ url: URL) {",
          "func load(_ url: URL) { Measurements.loads += 1")
if sys.argv[1] == 'after':
    patch('Sources/SidePad/SidePadApp.swift', 'private var statusItem: NSStatusItem?', 'var statusItem: NSStatusItem?')
    patch("Sources/SidePad/WebContent.swift", '["http", "https", "about", "blob"]',
          '["http", "https", "about", "blob", "offline-asset"]')
    patch("Sources/SidePad/WebContent.swift", "return configuration",
          'configuration.setURLSchemeHandler(ProbeScheme(), forURLScheme: "offline-asset")\n        return configuration')
name = 'Side Pad' if old else 'SidePad'
patch('Sources/SidePad/SidePadApp.swift','NSLog("'+name+' started")','Task { await WorkspaceProbe.run(controller) }')
patch('Sources/SidePad/AI/AISettingsStore.swift','func refreshCredentialStatus() {','func refreshCredentialStatus() { if Bundle.main.object(forInfoDictionaryKey: "SidePadDemo") != nil { return }')
# Match appearance and accessibility fixtures without changing macOS defaults.
for file, name, preference in [('WorkspaceView', 'reduceTransparency', 'ReduceTransparency'),
                               ('DesignSystem', 'opaque', 'ReduceTransparency'),
                               ('DesignSystem', 'reduced', 'ReduceMotion')]:
    source = r'@Environment(\.accessibility'+preference+') private var '
    system = 'system'+preference
    patch('Sources/SidePad/'+file+'.swift', source+name,
          source+system+'\n    private var '+name+': Bool { '+system+' || ProbeOptions.shared.reduced }')
patch('Sources/SidePad/Threads/ThreadsDemo.swift','attachments: AttachmentStore(defaults: defaults, defaultDirectory: directory.appendingPathComponent("Attachments")))\n        return controller',
      """attachments: AttachmentStore(defaults: defaults, defaultDirectory: directory.appendingPathComponent("Attachments")),
            webSession: WebContent(loadPage: false, icons: FaviconStore(directory: directory.appendingPathComponent("Icons")),
                                   fixtureHTML: WorkspaceProbe.html))
        return controller""")
PYTHON
    . scripts/toolchain.sh
    flags=""
    if [ "$label" = after ]; then flags="-Xswiftc -DNEXT"; fi
    configuration="${SIDEPAD_PROBE_CONFIGURATION:-debug}"
    swift build --disable-sandbox -c "$configuration" $flags
    bin=$(swift build --disable-sandbox -c "$configuration" --show-bin-path)
    app="$dir/.build/SidePad QA.app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp "$bin/SidePad" "$app/Contents/MacOS/"
    ditto "$bin/SidePad_SidePad.bundle" "$app/Contents/Resources/SidePad_SidePad.bundle"
    cp Info.plist "$app/Contents/"
    if [ "$label" = after ] || [ "$label" = gestures-081 ]; then
        cp "$repo"/Brand/SidePad.icns "$repo"/Brand/SidePadTemplate*.png "$app/Contents/Resources/"
    fi
    /usr/libexec/PlistBuddy -c "Add :SidePadDemo bool true" -c "Add :SidePadDemoV2 bool true" "$app/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier local.SidePad.LayoutProbe.$label.$(uuidgen)" "$app/Contents/Info.plist"
    codesign --force --sign - "$app"
    codesign --verify --strict "$app"
    icons="$dir/.build/Threads V2 Demo Data/Icons"
    mkdir -p "$icons" "$dir/.build/Demo Workspace-v1"
    printf '%s' '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" fill="#166f62" rx="7"/><circle cx="16" cy="16" r="9" fill="none" stroke="white" stroke-width="4"/></svg>' > "$icons/favicon-chatgpt.com"
    printf '%s' '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" fill="#31569e" rx="7"/><path fill="white" d="M3 25 L14 5 L20 17 L23 12 L30 25Z"/></svg>' > "$icons/favicon-atlas.example.org"
    /usr/libexec/PlistBuddy -c 'Print :SidePadDemoV2' "$app/Contents/Info.plist" | grep -qx true
    export SIDEPAD_PROBE_LABEL="$label" SIDEPAD_PROBE_OUTPUT="$root/shots"
    "$app/Contents/MacOS/SidePad"
    if [ "$label" = after ]; then
        SIDEPAD_PROBE_REOPEN=1 "$app/Contents/MacOS/SidePad"
    fi
done
echo "Isolated results in $root/shots"
