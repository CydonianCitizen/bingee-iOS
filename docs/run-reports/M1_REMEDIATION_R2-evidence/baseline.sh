set -eu
d=/private/tmp/r2
e=docs/run-reports/M1.6-evidence
r=docs/run-reports/M1_REMEDIATION_R2-evidence
shasum -a256 -c "$r/POST_R1_SHA256SUMS"
cp ios-bootstrap-v2/backup/reference/android-reference-minimal-v3.json "$d/min.json"
mkdir "$d/iso"
cp -R Bingee BingeeTests "$d/iso"
ln -s "$PWD/ios-bootstrap-v2" "$d/iso"
sed -e '/@Test func bytePreview/,/^ }/d' -e 's@/tmp/b16@/tmp/r2@g' "$e/AuditOnly.swift" >"$d/iso/BingeeTests/AuditOnly.swift"
sed 's@/tmp/b16@/tmp/r2@g' "$e/BarrierAudit.swift" >"$d/iso/BingeeTests/BarrierAudit.swift"
cp "$r/ExtraAudit.swift" "$d/iso/BingeeTests/"
python3 -B "$e/sql.py"
bash conformance-runs/M1/ios-to-android/harness/run-macos.sh "$d/iso" "$d/Packages/checkouts/GRDB.swift" "$d/mac" "$d/out" --filter 'AuditOnly|BarrierAudit|ExtraAudit'
