set -eu
d=/private/tmp/r2
id=EFA51C14-905F-4339-8D43-D3E4C129B624
export TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_GENERATED_FIXTURES_DIR=$d/generated
c=$1
shift
args=(-project Bingee.xcodeproj -scheme Bingee -configuration "$c" -derivedDataPath "$d/dd-$c" -clonedSourcePackagesDirPath "$d/Packages" -disableAutomaticPackageResolution -skipPackageUpdates -destination "id=$id" -jobs 4)
xcodebuild "${args[@]}" -parallel-testing-enabled NO -testLanguage en -testRegion US ENABLE_TESTABILITY=YES build-for-testing >"$d/$c-compile.log" 2>&1
