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
for label in before after; do
    cd "$repo"
    dir="$root/$label"
    mkdir "$dir"
    if [ "$label" = before ]; then
        git archive 308186e78ecb7a6909155ae9ca6078dd2c7a5c9e Package.swift Sources Tests scripts Info.plist | tar -xf - -C "$dir"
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
html = '#"<body style="font:17px system-ui;padding:40px;color:#43628b">Offline website fixture</body>"#'
if sys.argv[1]=='before':
    patch('Sources/SidePad/WebContent.swift','configuration.websiteDataStore = .default()', 'configuration.websiteDataStore = .nonPersistent()')
    patch('Sources/SidePad/WebContent.swift','webView?.load(URLRequest(url: url))','webView?.loadHTMLString('+html+', baseURL: nil)')
else:
    patch('scripts/build-threads-app.sh','swift build --disable-sandbox','swift build --disable-sandbox -Xswiftc -DADAPTIVE')
    # Exercise local accessibility fallbacks without writing system preferences.
    for file, name, preference in [('WorkspaceView', 'reduceTransparency', 'ReduceTransparency'),
                                  ('DesignSystem', 'opaque', 'ReduceTransparency'),
                                  ('SettingsCategoryPicker', 'opaque', 'ReduceTransparency'),
                                  ('SettingsCategoryPicker', 'reduceMotion', 'ReduceMotion')]:
        source = r'@Environment(\.accessibility'+preference+') private var '
        system = 'system'+preference
        patch('Sources/SidePad/'+file+'.swift', source+name,
              source+system+'\n    private var '+name+': Bool { '+system+' || ProbeOptions.shared.reduced }')
    patch('Sources/SidePad/Threads/ThreadsDemo.swift','attachments: AttachmentStore(defaults: defaults, defaultDirectory: directory.appendingPathComponent("Attachments")))\n        return controller',
          '''attachments: AttachmentStore(defaults: defaults, defaultDirectory: directory.appendingPathComponent("Attachments")),
            webSession: WebContent(loadPage: false, icons: FaviconStore(directory: directory.appendingPathComponent("Icons")),
                                   fixtureHTML: '''+html+'''))
        return controller''')
PY
    sh scripts/build-threads-app.sh --demo-v2
    app="$dir/.build/SidePad Threads V2 Demo.app"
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
