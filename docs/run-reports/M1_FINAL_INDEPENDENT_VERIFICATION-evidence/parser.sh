set -eu
d=$(dirname "$0")
sed '/@testable import Bingee/d' $(rg -l 'struct MemoryBackupByteSource' BingeeTests) >"$d/Memory.swift"
for opt in O Onone; do
swiftc -$opt -module-cache-path "$d/cache" Bingee/Domain/Values/ExactText.swift Bingee/Data/Backup/{ExactJSONInteger,BackupLimits,BackupInputReader,StrictJSONReader}.swift docs/run-reports/M1.6-evidence/parser/*.swift "$d/Memory.swift" -o "$d/parse"
"$d/parse"
done
