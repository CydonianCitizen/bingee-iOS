set -e
d=/private/tmp/r1
for opt in Onone O; do
 for phase in old new; do
  src=$d/old
  if [[ $phase == new ]]; then src=Bingee/Data/Backup; fi
  swiftc -g -$opt -module-cache-path $d/cache Bingee/Domain/Values/ExactText.swift Bingee/Data/Backup/{ExactJSONInteger,BackupLimits}.swift "$src"/{BackupInputReader,StrictJSONReader}.swift docs/run-reports/M1.6-evidence/parser/Diagnostics.swift $d/scale/main.swift -o $d/$phase$opt
 done
done
