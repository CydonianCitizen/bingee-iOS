import Foundation
import GRDB
import Testing
@testable import Bingee

// Synthetic seed translated from BackupV4EndToEndBenchmarkTest.kt.
// Heavy profiles (> D1) are opt-in: run with TEST_RUNNER_BINGEE_V4_SCALE_BENCH=1.
struct BackupScaleTests {
    @Test func androidProfiles() async throws {
        try await run("D1", 60, 40, 30)
        guard ProcessInfo.processInfo.environment["BINGEE_V4_SCALE_BENCH"] == "1" else { return }
        for (index, factor) in [10, 50, 200, 500, 500].enumerated() {
            try await run(index == 4 ? "D5-100%" : "D\(index+2)", factor*60, factor*40, index == 4 ? 50 : 30)
        }
    }

    private func run(_ name: String, _ movies: Int, _ shows: Int, _ n: Int) async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        let source = try AppDatabase.makeDatabase(at: dir.appendingPathComponent("source.sqlite"))
        defer { try? source.close() }
        let target = try AppDatabase.makeDatabase(at: dir.appendingPathComponent("target.sqlite"))
        defer { try? target.close() }
        try await source.write { db in
            try db.execute(sql: """
                CREATE TEMP TABLE nums(i INTEGER PRIMARY KEY);
                WITH RECURSIVE seq(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM seq WHERE i<\(movies))
                INSERT INTO nums SELECT i FROM seq;
                INSERT INTO media(kind,title,release_year)
                SELECT 'MOVIE',CAST('Movie Title '||i AS BLOB),1970+i%56 FROM nums;
                INSERT INTO media(kind,title,release_year)
                SELECT 'SERIES',CAST('Series Title '||i AS BLOB),1980+i%46 FROM nums WHERE i<=\(shows);
                INSERT INTO media_aliases SELECT 'TMDB',kind,(id-1)%\(movies)+1,id,0 FROM media;
                CREATE TEMP VIEW seed AS SELECT media_id id,external_id i,kind FROM media_aliases;
                INSERT INTO library_membership SELECT id,1735689600+i,0 FROM seed WHERE i%10!=0;
                INSERT INTO favorites SELECT id,1735689660+i,0 FROM seed WHERE i%5=0 AND (kind='SERIES' OR i%20!=0);
                INSERT INTO favorites SELECT id,NULL,NULL FROM seed WHERE kind='MOVIE' AND i%20=0;
                INSERT INTO ratings SELECT id,i%10+1,1735689600+i,0,1735689600+i+
                    CASE WHEN i%6!=0 THEN 0 WHEN kind='MOVIE' THEN 3600 ELSE 7200 END,0 FROM seed WHERE i%3=0;
                INSERT INTO movie_viewing SELECT id,1748779200+i,0,CASE WHEN i%4=0 THEN 20240 END
                    FROM seed WHERE kind='MOVIE' AND i%2=0;
                INSERT INTO series_completion SELECT id,1748779200+i,0,CASE WHEN i%8=0 THEN 20240 END
                    FROM seed WHERE kind='SERIES' AND i%4=0;
                INSERT INTO abandoned_series SELECT id FROM seed WHERE kind='SERIES' AND i%15=0 AND i%10!=0;
                INSERT INTO seasons(media_id,external_id,position)
                    SELECT a.i+\(movies),a.i*10+b.i,b.i-1 FROM nums a CROSS JOIN nums b
                    WHERE a.i<=\(shows) AND b.i<=\(n/10+1) AND (b.i>1 OR a.i%10=0);
                INSERT INTO episodes(season_id,external_id,position,title)
                    SELECT s.id,(a.i-1)*\(n)+b.i,(b.i-1)%10+1,X'' FROM nums a CROSS JOIN nums b
                    JOIN seasons s ON s.media_id=a.i+\(movies) AND s.position=
                      CASE WHEN b.i=1 AND a.i%10=0 THEN 0 ELSE (b.i-1)/10+1 END
                    WHERE a.i<=\(shows) AND b.i<=\(n);
                INSERT INTO episode_viewing SELECT id,1748779200+((external_id-1)%\(n))*1800,0 FROM episodes;
                """)
        }
        let instant = PortableInstant(epochSeconds: 1785837600, nanoseconds: 0)!
        let file = dir.appendingPathComponent("a.json")
        let second = dir.appendingPathComponent("b.json")
        let restore = BackupRestoreService(database: target)
        let start = ContinuousClock.now
        let info = try await BackupExportService(database: source, clock: { instant }).exportV4(to: file)
        let exported = ContinuousClock.now
        let plan = try await restore.prepareImport(from: file)
        let prepared = ContinuousClock.now
        _ = try await restore.applyRestore(plan: plan, confirmation: .confirmReplaceAllPortableData(for: plan))
        let committed = ContinuousClock.now
        _ = try await BackupExportService(database: target, clock: { instant }).exportV4(to: second)
        let finished = ContinuousClock.now
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let disk = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).reduce(0) {
            $0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        }
        print("P3BENCH \(name) \(info.byteCount) \(start.duration(to: exported)) \(exported.duration(to: prepared)) \(prepared.duration(to: committed)) \(committed.duration(to: finished)) rss=\(usage.ru_maxrss) disk=\(disk)")
        #expect(info.watchedEpisodeCount == shows*n)
        #expect(fm.contentsEqual(atPath: file.path, andPath: second.path))
        // Compare persisted facts independently of either wire codec. Fresh databases
        // allocate media IDs in matching order. Synthetic season IDs are local.
        for query in ["SELECT kind,hex(title),release_day,release_year FROM media ORDER BY id",
                      "SELECT * FROM media_aliases ORDER BY media_id",
                      "SELECT e.external_id,s.media_id,s.position,e.position,v.watched_s,v.watched_ns FROM episodes e JOIN seasons s ON s.id=e.season_id JOIN episode_viewing v ON e.id=v.episode_id ORDER BY e.external_id"]
            + ["library_membership","ratings","favorites","movie_viewing","series_completion","abandoned_series"].map({ "SELECT * FROM \($0) ORDER BY media_id" }) {
            let matched = try await source.read { db in
                let rows = try Row.fetchCursor(db, sql: query)
                let other = try DatabaseQueue(path: dir.appendingPathComponent("target.sqlite").path)
                defer { try? other.close() }
                return try other.read { db in
                    let restored = try Row.fetchCursor(db, sql: query)
                    while let row = try rows.next() {
                        guard try restored.next() == row else { return false }
                    }
                    return try restored.next() == nil
                }
            }
            #expect(matched, "\(name) \(query)")
        }
    }
}
