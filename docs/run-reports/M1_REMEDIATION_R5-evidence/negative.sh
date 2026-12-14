set -eu
d=$(dirname "$0")
c=$1
p="$d/dd-$c/Build"
dev=$(xcode-select -p)/Platforms/iPhoneSimulator.platform/Developer
args=(-plugin-path "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins/testing" -I "$d/Packages/checkouts/GRDB.swift/Sources/GRDBSQLite" -typecheck -swift-version 6 -target x86_64-apple-ios17.0-simulator -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" -I "$p/Products/$c-iphonesimulator" -I "$dev/usr/lib" -F "$dev/Library/Frameworks" -Xcc "-fmodule-map-file=$p/Intermediates.noindex/GeneratedModuleMaps-iphonesimulator/GRDB.modulemap")
(echo 'import Testing'; echo '@testable import Bingee'; sed -n '/^func testIdentifier/,/^let testPreferences/{ /^let testPreferences/!p; }' BingeeTests/Persistence/PortableRecordTests.swift) >"$d/Helpers.swift"
xcrun swiftc "${args[@]}" "$d/Helpers.swift" BingeeTests/Backup/ExportBoundaryR5Tests.swift
if xcrun swiftc "${args[@]}" "$d/Helpers.swift" docs/run-reports/M1_FINAL_INDEPENDENT_VERIFICATION-evidence/SealProbe.swift >"$d/$c-seal.txt" 2>&1; then exit 1; fi
if xcrun swiftc "${args[@]}" "$d/Forbidden.swift" >"$d/$c-forge.txt" 2>&1; then exit 1; fi
grep -E 'swift:[0-9]+:[0-9]+: error:' "$d/$c-"{seal,forge}.txt
