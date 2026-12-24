# Benchmark sintetico su iPhone 11

Copia del test temporaneo usato in Debug. Prima delle ottimizzazioni si usava il seguente blocco al posto di quello compreso fra la creazione dello stream e la stampa delle misure.

```swift
   var stream = store.observeViewing(dashboard:true).makeAsyncIterator()
   let value = try await stream.next()!
   let done = ProcessInfo.processInfo.systemUptime
   #expect(value.dashboard == expected)

```

## Versione dopo le ottimizzazioni

```swift
import Testing
import Foundation
import GRDB
@testable import Bingee
struct AuditTiming {
 @Test func measure() async throws {
  let db = try AppDatabase.makeDatabase(inMemory: true)
  defer { try? db.close() }
  let store = PersonalTrackingStore(database: db, clock: { HomeFixture.now }, timeZone: { HomeFixture.zone })
  try await db.write { conn in
   try conn.execute(sql: """
    WITH RECURSIVE seq(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM seq WHERE i<20000)
    INSERT INTO media(id,kind,title) SELECT i, CASE WHEN i%10=1 THEN 'SERIES' ELSE 'MOVIE' END,CAST('Synthetic '||i AS BLOB) FROM seq;
    INSERT INTO media_aliases(source,kind,external_id,media_id,is_alias) SELECT 'TMDB',kind,id,id,0 FROM media;
    INSERT INTO library_membership SELECT id,id,0 FROM media;
    INSERT INTO favorites SELECT id,id,0 FROM media WHERE id%5=0;
    INSERT INTO movie_viewing SELECT id,30000,0,NULL FROM media WHERE kind='MOVIE' AND id%2=0;
    INSERT INTO seasons(id,media_id,external_id,position,declared_count) SELECT id,id,id,1,CASE WHEN id=1 THEN 2000 ELSE 2 END FROM media WHERE kind='SERIES';
    WITH RECURSIVE seq(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM seq WHERE i<2000)
    INSERT INTO episodes(id,season_id,external_id,position,title) SELECT i,1,i,i,CAST('Episode '||i AS BLOB) FROM seq;
    INSERT INTO episodes(id,season_id,external_id,position,title) SELECT id+20000,id,id+20000,1,X'41' FROM seasons WHERE id>1;
    INSERT INTO episodes(id,season_id,external_id,position,title) SELECT id+40000,id,id+40000,2,X'42' FROM seasons WHERE id>1;
    INSERT INTO episode_viewing SELECT id,30000,0 FROM episodes WHERE position=1;
    """)
  }
  let ref = MediaReference(kind:.tvSeries,identifier:ExternalIdentifier(provider:.tmdb,literal:"1")!)
  let expected = try await store.collectionsSnapshot().dashboardPreview()
  for i in 0...5 {
   let start = ProcessInfo.processInfo.systemUptime
   let snap = try await store.mediaDetailsSnapshot(for:ref)!
   let built = ProcessInfo.processInfo.systemUptime
   let sum = snap.seasons[0].episodes.reduce(0) { $0 + snap.markPreviousEligibleCount(before:$1) }
   let end = ProcessInfo.processInfo.systemUptime
   #expect(sum == 1999*1998/2)
   let t = ProcessInfo.processInfo.systemUptime
   var stream = store.observeDashboard().makeAsyncIterator()
   let value = try await stream.next()!
   let done = ProcessInfo.processInfo.systemUptime
   #expect(value.counts == expected.counts)
   #expect(value.watching.map(\.id) == expected.watching.map(\.id))
   #expect(value.favorites.map(\.id) == expected.favorites.map(\.id))
   print("AUDIT11-12",i,(built-start)*1000,(end-built)*1000,(end-start)*1000,(done-t)*1000,sum,expected.counts)
  }
 }
}

```
