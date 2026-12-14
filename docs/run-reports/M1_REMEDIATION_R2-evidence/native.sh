set -eu
d=/private/tmp/r2
id=EFA51C14-905F-4339-8D43-D3E4C129B624
export TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_GENERATED_FIXTURES_DIR=$d/generated
c=$1
shift
args=(-project Bingee.xcodeproj -scheme Bingee -configuration "$c" -derivedDataPath "$d/dd-$c" -clonedSourcePackagesDirPath "$d/Packages" -disableAutomaticPackageResolution -skipPackageUpdates -destination "id=$id" -jobs 4)
if [[ $1 == build ]]; then
 xcodebuild "${args[@]}" clean build >"$d/$c-build.log" 2>&1
else
 run=$1
 shift
 if [[ $run == "$c" ]]; then export TEST_RUNNER_BINGEE_CONFORMANCE_OUT_DIR=$d/artifacts-$c; fi
 xcodebuild "${args[@]}" -parallel-testing-enabled NO -testLanguage en -testRegion US -resultBundlePath "$d/$run.xcresult" ENABLE_TESTABILITY=YES "$@" test >"$d/$run.log" 2>&1
 xcrun xcresulttool get test-results summary --path "$d/$run.xcresult" >"$d/$run.json"
fi
