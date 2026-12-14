d=/private/tmp/b16
swiftc -O -module-cache-path $d/cache Bingee/Domain/Values/ExactText.swift Bingee/Data/Backup/{ExactJSONInteger,BackupLimits,BackupInputReader,StrictJSONReader}.swift $d/parser/*.swift -o $d/parse && $d/parse
