#if DEBUG
import Foundation
import GRDB

/// Synthetic rows for fresh, isolated in-memory test databases only.
enum HomeFixture {
    static let day = CivilDate(year: 2026, month: 12, day: 14)!
    static let now = PortableInstant(epochSeconds: day.epochDay * 86400 + 43200, nanoseconds: 0)!
    static let zone = TimeZone(secondsFromGMT: 0)!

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
                    INSERT INTO media_aliases VALUES('TMDB',?,?,?);
                    INSERT INTO library_membership VALUES(?,0,0);
                    """, arguments: [id,kind,Data(title.utf8),release,kind,id,id,id])
                guard id <= 2 else { continue }
                try db.execute(sql: """
                    INSERT INTO seasons(id,media_id,external_id,position,declared_count,air_day)
                    VALUES(?,?,?,1,4,?)
                    """, arguments: [id,id,id,day.epochDay - 3])
                let names = id == 1 ? ["Departure","Signal Fires","The Crossing","First Snow"]
                                    : ["Low Water","The Beacon","Driftwood","Shoreline"]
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
                INSERT INTO media_aliases VALUES('TMDB','SERIES',91,1);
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
}
#endif
