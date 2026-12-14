d=/private/tmp/r1
for opt in Onone O; do
bin=$d/$1$opt
swiftc -g -$opt -module-cache-path $d/cache Bingee/Domain/Values/ExactText.swift Bingee/Data/Backup/{ExactJSONInteger,BackupLimits,BackupInputReader,StrictJSONReader}.swift docs/run-reports/M1.6-evidence/parser/*.swift -o "$bin" || exit 1
/usr/bin/time -l "$bin" >"$bin.log" 2>&1
echo $? >>"$bin.log"
done
