#if DEBUG
import Foundation
import GRDB

/// Synthetic rows for fresh, isolated in-memory test databases only.
enum HomeFixture {
    static let day = CivilDate(year: 2026, month: 12, day: 14)!
    static let now = PortableInstant(epochSeconds: day.epochDay * 86400 + 43200, nanoseconds: 0)!
    static let zone = TimeZone(secondsFromGMT: 0)!

    static let episodeNames = [1: ["Departure","Signal Fires","The Crossing","First Snow"],
                               2: ["Low Water","The Beacon","Driftwood","Shoreline"]]

    /// The provider's answer for a seeded season, so that a refresh confirms the stored rows.
    static func seasonJSON(_ id: Int) -> String {
        let rows = (episodeNames[id] ?? []).enumerated().map { offset, name in
            let air = CivilDate(epochDay: day.epochDay - 3 + Int64(offset))!.iso8601
            return #"{"id":\#(id * 10 + offset),"season_number":1,"episode_number":\#(offset + 1),"name":"\#(name)","air_date":"\#(air)","still_path":"/still\#(id * 10 + offset).png"}"#
        }
        return #"{"id":\#(id),"season_number":1,"air_date":"2026-12-11","poster_path":"/season\#(id).png","episodes":[\#(rows.joined(separator: ","))]}"#
    }

    // Additional synthetic viewing dates for the native Statistics screen.
    static func seedViewing(_ database: AppDatabase) async throws {
        try await database.write { db in
            try db.execute(sql: """
                UPDATE episodes SET runtime_minutes=NULL WHERE id=11;
                UPDATE episode_viewing SET watched_s=CASE episode_id
                    WHEN 12 THEN 1748779200 WHEN 41 THEN 1772366400
                    WHEN 42 THEN 1780315200 ELSE watched_s END;
                INSERT INTO movie_viewing VALUES (6,1785585600,0,NULL);
                INSERT INTO media_genres VALUES
                    (6,1,CAST('Adventure' AS BLOB),'TMDB',12),
                    (6,2,CAST('Comedy' AS BLOB),'TMDB',35),
                    (1,2,CAST('Crime' AS BLOB),'TMDB',80),
                    (2,1,CAST('Family' AS BLOB),'TMDB',10751);
                """)
        }
    }

    static func seed(_ database: AppDatabase) async throws {
        try await database.write { db in
            let titles = ["Northbound", "After the Tide", "Paper Satellites", "The Night Ferry",
                          "A Quiet Orbit", "Winter Letters", "Blue Hour"]
            for (index, title) in titles.enumerated() {
                let id = index + 1
                let kind = id <= 2 ? "SERIES" : "MOVIE"
                let release = day.epochDay + Int64(id == 7 ? -1 : id - 2)
                try db.execute(sql: """
                    INSERT INTO media(id,kind,title,release_day) VALUES(?,?,?,?);
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES('TMDB',?,?,?,0);
                    INSERT INTO library_membership VALUES(?,0,0);
                    """, arguments: [id,kind,Data(title.utf8),release,kind,id,id,id])
                guard id <= 2 else { continue }
                try db.execute(sql: """
                    INSERT INTO seasons(id,media_id,external_id,position,declared_count,air_day)
                    VALUES(?,?,?,1,4,?)
                    """, arguments: [id,id,id,day.epochDay - 3])
                let names = episodeNames[id]!
                for (offset, name) in names.enumerated() {
                    let key = id * 10 + offset
                    let air = day.epochDay - 3 + Int64(offset)
                    try db.execute(sql: """
                        INSERT INTO episodes(id,season_id,external_id,position,title,air_day)
                        VALUES(?,?,?,?,?,?)
                        """, arguments: [key,id,key,offset+1,Data(name.utf8),air])
                    if offset < (id == 1 ? 2 : 1) {
                        try db.execute(sql: "INSERT INTO episode_viewing VALUES(?,?,0)",
                                       arguments: [key,air * 86400 + 3600])
                    }
                }
            }
            try db.execute(sql: """
                INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES('TMDB','SERIES',91,1,1);
                UPDATE media SET poster_url = CAST('https://image.tmdb.org/t/p/w342/print' || id || '.png' AS BLOB);
                UPDATE seasons SET poster_url = CAST('https://image.tmdb.org/t/p/w342/season' || id || '.png' AS BLOB);
                UPDATE episodes SET still_url = CAST('https://image.tmdb.org/t/p/w300/still' || id || '.png' AS BLOB);
                INSERT INTO release_events(media_id,event_type,event_day)
                    SELECT id,'MOVIE_RELEASE',release_day FROM media WHERE kind='MOVIE';
                INSERT INTO release_events(media_id,season_id,event_type,event_day)
                    SELECT media_id,id,'SEASON_PREMIERE',air_day FROM seasons;
                INSERT INTO release_events(media_id,season_id,episode_id,event_type,event_day)
                    SELECT s.media_id,s.id,e.id,'EPISODE_AIRING',e.air_day
                    FROM seasons s JOIN episodes e ON e.season_id=s.id;
                """)
        }
    }

    /// Synthetic lists on the seeded home catalog for the on-device poster and reorder tests.
    static func seedLists(_ store: PersonalTrackingStore, singleList: Bool = false) async throws {
        let lists = [("Cinema", [3]), ("Travel", []), ("Comedy", [5, 6, 7]), ("Classics", [1, 3, 2, 4])]
        for (name, titles) in lists.prefix(singleList ? 1 : lists.count) {
            guard let name = CustomListName(name) else { throw PersistenceError.invalidRecord }
            let id = try await store.createList(name: name, expecting: store.customLists().fence)
            for value in titles {
                guard let tmdb = ExternalIdentifier(provider: .tmdb, literal: String(value)) else {
                    throw PersistenceError.invalidRecord
                }
                let reference = MediaReference(kind: value <= 2 ? .tvSeries : .movie, identifier: tmdb)
                try await store.addListItem(id, reference: reference, expecting: store.customLists().fence)
            }
        }
    }

    /// Rich deterministic offline dataset for M3.3 UI tests and screenshots (isolated in-memory DB only).
    static func seedM33(_ database: AppDatabase, hideSpoilers: Bool = false) async throws {
        try await database.write { db in
            func dayNumber(_ year: Int32, _ month: Int32, _ day: Int32) -> Int64 {
                CivilDate(year: year, month: month, day: day)!.epochDay
            }
            func instantSeconds(_ year: Int32, _ month: Int32, _ day: Int32, hour: Int64 = 12) -> Int64 {
                dayNumber(year, month, day) * 86_400 + hour * 3_600
            }

            // 1. Series: Northbound (Watching + Favorite + Rated 9 + Alias 91 + S1 complete + S2 partial/future + Specials)
            try db.execute(
                sql: """
                    INSERT INTO media(id, kind, title, original_title, overview, release_day)
                    VALUES (1, 'SERIES', ?, ?, ?, ?);
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'SERIES', 1, 1, 0);
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'SERIES', 91, 1, 1);
                    INSERT INTO media_genres VALUES (1, 0, ?, 'TMDB', 18);
                    INSERT INTO media_genres VALUES (1, 1, ?, 'TMDB', 9648);
                    INSERT INTO library_membership VALUES (1, ?, 0);
                    INSERT INTO favorites VALUES (1, ?, 0);
                    INSERT INTO ratings VALUES (1, 9, ?, 0, ?, 0);
                    """,
                arguments: [
                    Data("Northbound".utf8),
                    Data("Verso Nord".utf8),
                    Data("A coastal navigation crew charts forgotten northern shipping routes while uncovering signals left by an earlier expedition.".utf8),
                    dayNumber(2025, 9, 1),
                    Data("Drama".utf8),
                    Data("Mystery".utf8),
                    instantSeconds(2026, 12, 1, hour: 10),
                    instantSeconds(2026, 12, 10, hour: 10),
                    instantSeconds(2026, 12, 11, hour: 10),
                    instantSeconds(2026, 12, 11, hour: 10)
                ]
            )
            // Season 1 (complete, 4 episodes: 2 watched, 1 eligible next, 1 future)
            try db.execute(
                sql: """
                    INSERT INTO seasons(id, media_id, external_id, position, name, declared_count, air_day)
                    VALUES (1, 1, 101, 1, ?, 4, ?);
                    INSERT INTO episodes(id, season_id, external_id, position, title, overview, air_day, runtime_minutes)
                    VALUES (11, 1, 1001, 1, ?, ?, ?, 48);
                    INSERT INTO episodes(id, season_id, external_id, position, title, overview, air_day, runtime_minutes)
                    VALUES (12, 1, 1002, 2, ?, ?, ?, 51);
                    INSERT INTO episodes(id, season_id, external_id, position, title, overview, air_day, runtime_minutes)
                    VALUES (13, 1, 1003, 3, ?, ?, ?, 52);
                    INSERT INTO episodes(id, season_id, external_id, position, title, overview, air_day, runtime_minutes)
                    VALUES (14, 1, 1004, 4, ?, ?, ?, 55);
                    INSERT INTO episode_viewing VALUES (11, ?, 0);
                    INSERT INTO episode_viewing VALUES (12, ?, 0);
                    """,
                arguments: [
                    Data("Season 1".utf8),
                    dayNumber(2025, 9, 1),
                    Data("Departure".utf8),
                    Data("The crew leaves port before winter ice closes the northern sound.".utf8),
                    dayNumber(2026, 12, 10),
                    Data("Signal Fires".utf8),
                    Data("An abandoned lighthouse flashes a distress sequence from decades ago.".utf8),
                    dayNumber(2026, 12, 11),
                    Data("The Crossing".utf8),
                    Data("Dense fog forces the vessel through an uncharted narrow passage.".utf8),
                    dayNumber(2026, 12, 13),
                    Data("First Snow".utf8),
                    Data("The expedition reaches the frozen anchorage as storms close in.".utf8),
                    dayNumber(2026, 12, 20),
                    instantSeconds(2026, 12, 11, hour: 19),
                    instantSeconds(2026, 12, 12, hour: 20)
                ]
            )
            // Season 2 (partial coverage: 1 future stored of 3 declared)
            try db.execute(
                sql: """
                    INSERT INTO seasons(id, media_id, external_id, position, name, declared_count, air_day)
                    VALUES (2, 1, 102, 2, ?, 3, ?);
                    INSERT INTO episodes(id, season_id, external_id, position, title, overview, air_day, runtime_minutes)
                    VALUES (21, 2, 2001, 1, ?, ?, ?, 50);
                    """,
                arguments: [
                    Data("Season 2".utf8),
                    dayNumber(2027, 1, 10),
                    Data("Whiteout".utf8),
                    Data("A new voyage begins across the winter strait.".utf8),
                    dayNumber(2027, 1, 10)
                ]
            )
            // Specials (season 0)
            try db.execute(
                sql: """
                    INSERT INTO seasons(id, media_id, external_id, position, name, declared_count, air_day)
                    VALUES (3, 1, 100, 0, ?, 1, ?);
                    INSERT INTO episodes(id, season_id, external_id, position, title, overview, air_day, runtime_minutes)
                    VALUES (31, 3, 3001, 1, ?, ?, ?, 32);
                    """,
                arguments: [
                    Data("Specials".utf8),
                    dayNumber(2026, 11, 1),
                    Data("Behind the Compass".utf8),
                    Data("A short documentary following the chart makers.".utf8),
                    dayNumber(2026, 11, 1)
                ]
            )

            // 2. Series: After the Tide (Watched + Historical Completion with manual date)
            try db.execute(
                sql: """
                    INSERT INTO media(id, kind, title, original_title, overview, release_day)
                    VALUES (2, 'SERIES', ?, ?, ?, ?);
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'SERIES', 2, 2, 0);
                    INSERT INTO media_genres VALUES (2, 0, ?, 'TMDB', 18);
                    INSERT INTO library_membership VALUES (2, ?, 0);
                    INSERT INTO ratings VALUES (2, 8, ?, 0, ?, 0);
                    INSERT INTO series_completion VALUES (2, ?, 0, ?);
                    INSERT INTO seasons(id, media_id, external_id, position, declared_count, air_day)
                    VALUES (4, 2, 201, 1, 2, ?);
                    INSERT INTO episodes(id, season_id, external_id, position, title, air_day, runtime_minutes)
                    VALUES (41, 4, 4001, 1, ?, ?, 45);
                    INSERT INTO episodes(id, season_id, external_id, position, title, air_day, runtime_minutes)
                    VALUES (42, 4, 4002, 2, ?, ?, 47);
                    INSERT INTO episode_viewing VALUES (41, ?, 0);
                    INSERT INTO episode_viewing VALUES (42, ?, 0);
                    """,
                arguments: [
                    Data("After the Tide".utf8),
                    Data("Dopo la marea".utf8),
                    Data("Archivists reconstruct a coastal town's history after a once-in-a-century storm.".utf8),
                    dayNumber(2026, 1, 10),
                    Data("Drama".utf8),
                    instantSeconds(2026, 11, 15, hour: 9),
                    instantSeconds(2026, 12, 10, hour: 18),
                    instantSeconds(2026, 12, 10, hour: 18),
                    instantSeconds(2026, 12, 10, hour: 18),
                    dayNumber(2026, 12, 10),
                    dayNumber(2026, 1, 10),
                    Data("Low Water".utf8),
                    dayNumber(2026, 1, 10),
                    Data("The Beacon".utf8),
                    dayNumber(2026, 1, 17),
                    instantSeconds(2026, 12, 9, hour: 21),
                    instantSeconds(2026, 12, 10, hour: 18)
                ]
            )

            // 3. Series: Iron Lantern (Abandoned)
            try db.execute(
                sql: """
                    INSERT INTO media(id, kind, title, release_day)
                    VALUES (3, 'SERIES', ?, ?);
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'SERIES', 3, 3, 0);
                    INSERT INTO library_membership VALUES (3, ?, 0);
                    INSERT INTO abandoned_series VALUES (3);
                    INSERT INTO seasons(id, media_id, external_id, position, declared_count, air_day)
                    VALUES (5, 3, 301, 1, 3, ?);
                    INSERT INTO episodes(id, season_id, external_id, position, title, air_day)
                    VALUES (51, 5, 5001, 1, ?, ?);
                    INSERT INTO episodes(id, season_id, external_id, position, title, air_day)
                    VALUES (52, 5, 5002, 2, ?, ?);
                    INSERT INTO episodes(id, season_id, external_id, position, title, air_day)
                    VALUES (53, 5, 5003, 3, ?, ?);
                    INSERT INTO episode_viewing VALUES (51, ?, 0);
                    """,
                arguments: [
                    Data("Iron Lantern".utf8),
                    dayNumber(2024, 5, 1),
                    instantSeconds(2026, 10, 1, hour: 10),
                    dayNumber(2024, 5, 1),
                    Data("Ember".utf8),
                    dayNumber(2024, 5, 1),
                    Data("Cinder".utf8),
                    dayNumber(2024, 5, 8),
                    Data("Ash".utf8),
                    dayNumber(2024, 5, 15),
                    instantSeconds(2026, 10, 2, hour: 20)
                ]
            )

            // 4. Series: Starlight Atlas (Watch Later)
            try db.execute(
                sql: """
                    INSERT INTO media(id, kind, title, release_day)
                    VALUES (4, 'SERIES', ?, ?);
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'SERIES', 4, 4, 0);
                    INSERT INTO library_membership VALUES (4, ?, 0);
                    INSERT INTO seasons(id, media_id, external_id, position, declared_count, air_day)
                    VALUES (6, 4, 401, 1, 2, ?);
                    INSERT INTO episodes(id, season_id, external_id, position, title, air_day)
                    VALUES (61, 6, 6001, 1, ?, ?);
                    INSERT INTO episodes(id, season_id, external_id, position, title, air_day)
                    VALUES (62, 6, 6002, 2, ?, ?);
                    """,
                arguments: [
                    Data("Starlight Atlas".utf8),
                    dayNumber(2026, 3, 1),
                    instantSeconds(2026, 12, 3, hour: 12),
                    dayNumber(2026, 3, 1),
                    Data("First Chart".utf8),
                    dayNumber(2026, 3, 1),
                    Data("Meridian".utf8),
                    dayNumber(2026, 3, 8)
                ]
            )

            // 5. Movie: The Glass Observatory (Watched + Manual Date + Favorite + Rated 9)
            try db.execute(
                sql: """
                    INSERT INTO media(id, kind, title, original_title, overview, release_day, runtime_minutes)
                    VALUES (5, 'MOVIE', ?, ?, ?, ?, 118);
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'MOVIE', 5, 5, 0);
                    INSERT INTO media_genres VALUES (5, 0, ?, 'TMDB', 878);
                    INSERT INTO media_genres VALUES (5, 1, ?, 'TMDB', 18);
                    INSERT INTO library_membership VALUES (5, ?, 0);
                    INSERT INTO favorites VALUES (5, ?, 0);
                    INSERT INTO ratings VALUES (5, 9, ?, 0, ?, 0);
                    INSERT INTO movie_viewing VALUES (5, ?, 0, ?);
                    """,
                arguments: [
                    Data("The Glass Observatory".utf8),
                    Data("L'osservatorio di vetro".utf8),
                    Data("An acoustic engineer restores a mountain-top observatory and discovers recordings from an unscheduled broadcast.".utf8),
                    dayNumber(2026, 10, 12),
                    Data("Science Fiction".utf8),
                    Data("Drama".utf8),
                    instantSeconds(2026, 12, 4, hour: 14),
                    instantSeconds(2026, 12, 12, hour: 14),
                    instantSeconds(2026, 12, 5, hour: 21),
                    instantSeconds(2026, 12, 5, hour: 21),
                    instantSeconds(2026, 12, 5, hour: 20),
                    dayNumber(2026, 12, 5)
                ]
            )

            // 6. Movie: Paper Satellites (Watch Later)
            try db.execute(
                sql: """
                    INSERT INTO media(id, kind, title, original_title, overview, release_day, runtime_minutes)
                    VALUES (6, 'MOVIE', ?, ?, ?, ?, 104);
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'MOVIE', 6, 6, 0);
                    INSERT INTO media_genres VALUES (6, 0, ?, 'TMDB', 18);
                    INSERT INTO library_membership VALUES (6, ?, 0);
                    """,
                arguments: [
                    Data("Paper Satellites".utf8),
                    Data("Satelliti di carta".utf8),
                    Data("Two student astronomers build an improvised radio array on a city rooftop.".utf8),
                    dayNumber(2026, 11, 20),
                    Data("Drama".utf8),
                    instantSeconds(2026, 12, 8, hour: 11)
                ]
            )

            // 7. Movie: Midnight Harbor (Out-of-library Favorite + Rated 8)
            try db.execute(
                sql: """
                    INSERT INTO media(id, kind, title, original_title, overview, release_day, runtime_minutes)
                    VALUES (7, 'MOVIE', ?, ?, ?, ?, 96);
                    INSERT INTO media_aliases (source, kind, external_id, media_id, is_alias) VALUES ('TMDB', 'MOVIE', 7, 7, 0);
                    INSERT INTO media_genres VALUES (7, 0, ?, 'TMDB', 53);
                    INSERT INTO favorites VALUES (7, ?, 0);
                    INSERT INTO ratings VALUES (7, 8, ?, 0, ?, 0);
                    """,
                arguments: [
                    Data("Midnight Harbor".utf8),
                    Data("Porto di mezzanotte".utf8),
                    Data("A harbor pilot navigates the last winter crossing before the port closes.".utf8),
                    dayNumber(2025, 8, 15),
                    Data("Thriller".utf8),
                    instantSeconds(2026, 12, 13, hour: 16),
                    instantSeconds(2026, 12, 13, hour: 16),
                    instantSeconds(2026, 12, 13, hour: 16)
                ]
            )

            if hideSpoilers {
                try db.execute(sql: "UPDATE portable_preferences SET hide_spoilers = 1 WHERE singleton = 1")
            }

            try db.execute(sql: """
                UPDATE media SET poster_url = CAST('https://image.tmdb.org/t/p/w342/print' || id || '.png' AS BLOB);
                UPDATE seasons SET poster_url = CAST('https://image.tmdb.org/t/p/w342/season' || id || '.png' AS BLOB);
                UPDATE episodes SET still_url = CAST('https://image.tmdb.org/t/p/w300/still' || id || '.png' AS BLOB);
                INSERT INTO release_events(media_id,event_type,event_day)
                    SELECT id,'MOVIE_RELEASE',release_day FROM media WHERE kind='MOVIE' AND release_day IS NOT NULL;
                INSERT INTO release_events(media_id,season_id,event_type,event_day)
                    SELECT media_id,id,'SEASON_PREMIERE',air_day FROM seasons WHERE air_day IS NOT NULL;
                INSERT INTO release_events(media_id,season_id,episode_id,event_type,event_day)
                    SELECT s.media_id,s.id,e.id,'EPISODE_AIRING',e.air_day
                    FROM seasons s JOIN episodes e ON e.season_id=s.id WHERE e.air_day IS NOT NULL;
                """)
        }
    }
}
#endif
