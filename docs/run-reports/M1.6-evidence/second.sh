set -e
d=/private/tmp/b16
work=$d/mac
cp $d/BarrierAudit.swift $work/BingeeTests/
export TMPDIR="$work/tmp" TZ=UTC LC_ALL=en_US.UTF-8 CLANG_MODULE_CACHE_PATH="$work/clang-cache"
xcrun swift build --package-path "$work" --disable-sandbox --manifest-cache local --jobs 4 --build-tests
bash conformance-runs/M1/ios-to-android/harness/run-compiled-macos.sh "$work" --filter BarrierAudit
