set -eu
d=$(dirname "$0")
c=$1
export TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_GENERATED_FIXTURES_DIR=$d/generated
phone=${PHONE:-EFA51C14-905F-4339-8D43-D3E4C129B624}
pad=${PAD:-94A513A1-186A-461E-8421-D3126E503F89}
function repeatVerification {
 local n=$1 id=$2
 shift 2
 xcodebuild -project Bingee.xcodeproj -configuration "$c" -derivedDataPath "$d/dd-$c" -clonedSourcePackagesDirPath "$d/Packages" -disableAutomaticPackageResolution -skipPackageUpdates -jobs 4 -scheme Bingee -parallel-testing-enabled NO -testLanguage en -testRegion US ENABLE_TESTABILITY=YES -destination "id=$id" -resultBundlePath "$d/$n.xcresult" "$@" test-without-building >"$d/$n.log" 2>&1 || echo "$n failed"
 xcrun xcresulttool get test-results summary --path "$d/$n.xcresult" >"$d/$n.json"
}
export TEST_RUNNER_BINGEE_CONFORMANCE_OUT_DIR=$d/out-Release-retry
repeatVerification Release-retry "$phone"
unset TEST_RUNNER_BINGEE_CONFORMANCE_OUT_DIR
python3 -B conformance-runs/M1/final-remediation/verify-remediation.py "$PWD" "$d/out-Release-retry" "$d/generated" >"$d/Release-retry.compare" 2>&1
repeatVerification Release-tmdb "$phone" -only-testing:BingeeTests/TMDBClientTests -test-iterations 10
