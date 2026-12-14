set -eu
work=/private/tmp/r2/mac
cp docs/run-reports/M1_REMEDIATION_R2-evidence/Overflow.swift "$work/BingeeTests/"
export TMPDIR="$work/tmp" TZ=UTC LC_ALL=en_US.UTF-8 CLANG_MODULE_CACHE_PATH="$work/clang-cache"
xcrun swift build --package-path "$work" --disable-sandbox --manifest-cache local --jobs 2 --build-tests
bash conformance-runs/M1/ios-to-android/harness/run-compiled-macos.sh "$work" --filter 'Overflow.revisionExhaustionSurvivesRecovery|revisionExhaustionSurvivesRecovery'
