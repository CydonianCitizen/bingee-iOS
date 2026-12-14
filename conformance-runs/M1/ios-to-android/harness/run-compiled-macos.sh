#!/bin/bash
# Host a SwiftPM-built Swift Testing bundle without the app-hosted XCTest launcher.
set -euo pipefail

work=$(cd "$1" && pwd -P)
shift
harness=$(cd "$(dirname "$0")" && pwd -P)
target=$(uname -m)-apple-macosx
export BINGEE_SWIFT_TEST_BUNDLE="$work/.build/$target/debug/BingeeConformancePackageTests.xctest/Contents/MacOS/BingeeConformancePackageTests"
app="$work/ConformanceRunner.app/Contents"
runner="$app/MacOS/swift-testing-loader"
if [[ ! -x "$runner" ]]; then
    mkdir -p "$app/MacOS" "$app/Resources"
    cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleExecutable</key><string>swift-testing-loader</string>
    <key>CFBundleIdentifier</key><string>com.cydoniancitizen.bingee.conformance-host</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
</dict></plist>
PLIST
    xcrun xcstringstool compile "$work/Localizable.xcstrings" --output-directory "$app/Resources"
    xcrun --sdk macosx clang -Wall -Wextra -Werror "$harness/swift-testing-loader.c" -o "$runner"
fi
developer_dir=${DEVELOPER_DIR:-$(xcode-select -p)}
export DYLD_FRAMEWORK_PATH="$developer_dir/Platforms/MacOSX.platform/Developer/Library/Frameworks"
export TMPDIR="$work/tmp" TZ=UTC LC_ALL=en_US.UTF-8
exec "$runner" --testing-library swift-testing --no-parallel "$@"
