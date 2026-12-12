# Shared by both app variants and the Swift Testing suite.
export MACOSX_DEPLOYMENT_TARGET=26.0
xcode_version=$(xcodebuild -version | awk '/^Xcode / { print $2 }')
sdk_version=$(xcrun --sdk macosx --show-sdk-version)
if [ -z "$xcode_version" ] || [ "${xcode_version%%.*}" -lt 26 ] || [ "${sdk_version%%.*}" -lt 26 ]; then
    echo "SidePad requires Xcode 26 or later with a macOS 26 or newer SDK. Check DEVELOPER_DIR." >&2
    exit 1
fi
