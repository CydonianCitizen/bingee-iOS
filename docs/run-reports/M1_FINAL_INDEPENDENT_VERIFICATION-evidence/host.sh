set -eu
d=$(dirname "$0")
h=$PWD/conformance-runs/M1/ios-to-android/harness
export R2_HARNESS=$h/verify-interruption.py
mkdir "$d/iso"
cp -R Bingee BingeeTests "$d/iso/"
ln -s "$PWD/ios-bootstrap-v2" "$d/iso/"
cp ios-bootstrap-v2/backup/reference/android-reference-minimal-v3.json "$d/min.json"
sed "s@/private/tmp/b16@$d@g" docs/run-reports/M1.6-evidence/BarrierAudit.swift >"$d/iso/BingeeTests/BarrierAudit.swift"
cp docs/run-reports/M1_REMEDIATION_R2-evidence/LivePeer.swift "$d/iso/BingeeTests/"
cat >"$d/iso/BingeeTests/Ownership.swift" <<SWIFT
import Foundation
import Testing
@testable import Bingee
struct Ownership {
 @Test func independentClose() async throws {
  let url=URL(fileURLWithPath:"$d/current.sqlite")
  let a=try AppDatabase.makeDatabase(at:url)
  defer {try? a.close()}
  let b=try AppDatabase.makeDatabase(at:url)
  try b.close()
  let f=try await a.captureFence()
  try await a.write(expecting:f) { _ in }
  #expect(try await a.coordinationState().revision == 1)
 }
}
SWIFT
bash "$h/run-macos.sh" "$d/iso" "$d/Packages/checkouts/GRDB.swift" "$d/mac" "$d/host-out" --filter 'BarrierAudit|LivePeer|Ownership'
python3 -B "$R2_HARNESS" "$d/mac"
