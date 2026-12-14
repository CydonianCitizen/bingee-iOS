#!/bin/bash
# Execute the production Swift core and Swift Testing suites on macOS with pinned GRDB.
set -euo pipefail

if [[ $# -lt 4 ]]; then
    echo "Usage: $0 IOS_REPO GRDB_GIT_CHECKOUT EMPTY_BUILD_DIR ARTIFACT_DIR [swift test options]" >&2
    exit 2
fi
repo=$(cd "$1" && pwd -P)
grdb=$(cd "$2" && pwd -P)
mkdir -p "$3" "$4"
work=$(cd "$3" && pwd -P)
export BINGEE_CONFORMANCE_OUT_DIR
BINGEE_CONFORMANCE_OUT_DIR=$(cd "$4" && pwd -P)
shift 4

test -z "$(ls -A "$work")"
revision=92a554cd0d5e8d67cb18993c6054e73fe42c066c
test "$(git -C "$grdb" rev-parse "$revision^{commit}")" = "$revision"
mkdir -p "$work/vendor/GRDB.swift" "$work/Bingee/App" "$work/tmp"
git -C "$grdb" archive "$revision" | tar -xf - -C "$work/vendor/GRDB.swift"
cp -R "$repo/Bingee/Core" "$repo/Bingee/Data" "$repo/Bingee/Domain" "$work/Bingee/"
cp "$repo/Bingee/App/AppContainer.swift" "$work/Bingee/App/"
cp "$repo/Bingee/Resources/Localizable.xcstrings" "$work/"
cp -R "$repo/BingeeTests" "$work/"
ln -s "$repo/ios-bootstrap-v2" "$work/ios-bootstrap-v2"

cat > "$work/Package.swift" <<'SWIFT'
// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "BingeeConformance",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "vendor/GRDB.swift")],
    targets: [
        .target(name: "Bingee", dependencies: [.product(name: "GRDB", package: "GRDB.swift")], path: "Bingee"),
        .testTarget(name: "BingeeTests", dependencies: ["Bingee", .product(name: "GRDB", package: "GRDB.swift")], path: "BingeeTests")
    ],
    swiftLanguageModes: [.v6]
)
SWIFT

export TMPDIR="$work/tmp" TZ=UTC LC_ALL=en_US.UTF-8
export CLANG_MODULE_CACHE_PATH="$work/clang-cache"

xcrun swift build --package-path "$work" --disable-sandbox --manifest-cache local --jobs 4 --build-tests
exec bash "$(dirname "$0")/run-compiled-macos.sh" "$work" "$@"
