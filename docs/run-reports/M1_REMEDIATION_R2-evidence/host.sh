set -eu
d=/private/tmp/r2
work=$d/mac
h=$PWD/conformance-runs/M1/ios-to-android/harness
cp -R Bingee/Data "$work/Bingee/"
cp -R BingeeTests/ "$work/BingeeTests/"
cp "$d/LivePeer.swift" "$work/BingeeTests/"
sed '/unexpected fence/c\
  let fence = try await db.captureFence(); print("audit recovered fence",fence); #expect(fence.generation == 2)
' "$d/iso/BingeeTests/AuditOnly.swift" > "$work/BingeeTests/AuditOnly.swift"
sed '/#expect(result.didCommitDatabaseChanges/i\
   #expect(result == .cancelledAfterAdmissionRolledBack(invalidatedGeneration:2)); #expect(after.language == .english && after.revision == 0)
' "$d/iso/BingeeTests/BarrierAudit.swift" > "$work/BingeeTests/BarrierAudit.swift"
sed '/try await db.write { _ = try PortableStore.insertMedia/s/^  \(.*\)$/  await #expect(throws: PersistenceError.invalidRecord) { \1 }/; /try await db.write { try .*INSERT INTO media/,+1d' "$d/iso/BingeeTests/ExtraAudit.swift" > "$work/BingeeTests/ExtraAudit.swift"
export TMPDIR="$work/tmp" TZ=UTC LC_ALL=en_US.UTF-8 CLANG_MODULE_CACHE_PATH="$work/clang-cache"
export R2_HARNESS="$h/verify-interruption.py"
xcrun swift build --package-path "$work" --disable-sandbox --manifest-cache local --jobs 2 --build-tests
bash "$h/run-compiled-macos.sh" "$work" --filter 'AuditOnly|BarrierAudit|ExtraAudit|LivePeer|R2Tests'
python3 -B "$R2_HARNESS" "$work"
