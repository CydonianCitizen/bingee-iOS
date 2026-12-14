set -eu
d=$(dirname "$0")
c=$1
export TZ=UTC LC_ALL=en_US.UTF-8
args=(-project Bingee.xcodeproj -configuration "$c" -derivedDataPath "$d/dd-$c" -clonedSourcePackagesDirPath "$d/Packages" -disableAutomaticPackageResolution -skipPackageUpdates -jobs 4 -destination id=EFA51C14-905F-4339-8D43-D3E4C129B624)
for s in BingeeWidgets Bingee; do
 xcodebuild "${args[@]}" -scheme "$s" clean build >"$d/$c-$s.log" 2>&1
done
xcodebuild "${args[@]}" -scheme Bingee -parallel-testing-enabled NO -testLanguage en -testRegion US ENABLE_TESTABILITY=YES build-for-testing >"$d/$c-compile.log" 2>&1
