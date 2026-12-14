set -eu
d=$(dirname "$0")
export TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_GENERATED_FIXTURES_DIR=$d/generated
phone=${PHONE:-EFA51C14-905F-4339-8D43-D3E4C129B624}
pad=${PAD:-94A513A1-186A-461E-8421-D3126E503F89}
python3 -B ios-bootstrap-v2/backup/fixtures/generate.py --boundary "$d/generated"
for c in Debug Release; do
 args=(-project Bingee.xcodeproj -configuration "$c" -derivedDataPath "$d/dd-$c" -clonedSourcePackagesDirPath "$d/Packages" -disableAutomaticPackageResolution -skipPackageUpdates -jobs 4)
 for s in BingeeWidgets Bingee; do
 xcodebuild "${args[@]}" -destination "id=$phone" -scheme "$s" clean build >"$d/$c-$s.log" 2>&1
 done
 args+=(-scheme Bingee -parallel-testing-enabled NO -testLanguage en -testRegion US ENABLE_TESTABILITY=YES)
 xcodebuild "${args[@]}" -destination "id=$phone" build-for-testing >"$d/$c-compile.log" 2>&1
 function executeVerification {
 local n=$1 id=$2
 shift 2
 xcodebuild "${args[@]}" -destination "id=$id" -resultBundlePath "$d/$n.xcresult" "$@" test-without-building >"$d/$n.log" 2>&1 || echo "$n failed"
 xcrun xcresulttool get test-results summary --path "$d/$n.xcresult" >"$d/$n.json"
 }
 export TEST_RUNNER_BINGEE_CONFORMANCE_OUT_DIR=$d/out-$c
 executeVerification "$c" "$phone"
 unset TEST_RUNNER_BINGEE_CONFORMANCE_OUT_DIR
 for i in 1 2 3; do
 executeVerification "$c-focus$i" "$phone" -only-testing:BingeeTests/PersistenceTransactionTests -only-testing:BingeeTests/BackupConcurrencyAndLiveExportTests -only-testing:BingeeTests/TMDBClientTests -only-testing:BingeeTests/BingeeTests
 done
 if [[ $c == Release ]]; then
 executeVerification no-output "$phone" -only-testing:BingeeTests
 executeVerification ipad "$pad" -only-testing:BingeeUITests
 fi
done
