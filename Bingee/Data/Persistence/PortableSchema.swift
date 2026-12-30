import Foundation
import GRDB

enum PortableSchema {
    static let migration = "v1_baseline"
    static let listsMigration = "v2_custom_lists_release_precision"

    static let listRecencyMigration = "v3_local_list_recency"
    static let withdrawalMigration = "v4_local_episode_withdrawal"
    static let completionOriginMigration = "v5_series_completion_origin"
    static let movieReleaseMigration = "v6_movie_release_events"
    static let migrations = [migration, listsMigration, listRecencyMigration, withdrawalMigration,
                             completionOriginMigration, movieReleaseMigration]

    static let listsSQL = """
        ALTER TABLE media ADD COLUMN release_year INTEGER
            CHECK (release_year IS NULL OR (release_day IS NULL AND release_year BETWEEN 1 AND 9999));
        CREATE TABLE custom_lists (
            id TEXT PRIMARY KEY NOT NULL COLLATE BINARY,
            name BLOB NOT NULL CHECK (length(name) BETWEEN 1 AND 360),
            position INTEGER NOT NULL UNIQUE CHECK (position >= 0),
            CHECK (length(id) = 36 AND id = lower(id) AND
                substr(id,9,1) = '-' AND substr(id,14,1) = '-' AND
                substr(id,19,1) = '-' AND substr(id,24,1) = '-' AND
                substr(id,15,1) = '4' AND substr(id,20,1) IN ('8','9','a','b') AND
                length(replace(id,'-','')) = 32 AND replace(id,'-','') NOT GLOB '*[^0-9a-f]*')
        ) STRICT;
        CREATE TABLE custom_list_items (
            list_id TEXT NOT NULL REFERENCES custom_lists(id) ON DELETE CASCADE,
            media_id INTEGER NOT NULL REFERENCES media(id) ON DELETE RESTRICT,
            position INTEGER NOT NULL CHECK (position >= 0),
            PRIMARY KEY (list_id, media_id),
            UNIQUE (list_id, position)
        ) STRICT;
        CREATE INDEX custom_list_items_media ON custom_list_items(media_id, list_id);
        """

    /// The viewings that completed a series, recorded when the app completes it (D-10).
    /// A migrated or restored completion has no rows here: its origin is unknown.
    static let completionOriginSQL = """
        CREATE TABLE series_completion_viewings (
            episode_id INT NOT NULL PRIMARY KEY REFERENCES episode_viewing ON DELETE CASCADE,
            media_id INTEGER NOT NULL REFERENCES series_completion ON DELETE CASCADE
        ) STRICT;
        CREATE INDEX series_completion_viewings_media ON series_completion_viewings (media_id);
        """

    /// Movies first saved from a list had no release event. Existing events stay as they are.
    static let movieReleaseSQL = """
        INSERT INTO release_events (media_id, event_type, event_day)
        SELECT id, 'MOVIE_RELEASE', release_day FROM media
        WHERE kind = 'MOVIE' AND release_day IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM release_events r WHERE r.media_id = media.id)
        """

    /// Checks invariants that SQLite cannot express with row-local constraints.
    static func validateLists(_ db: Database) throws {
        let lists = try Row.fetchAll(db, sql: "SELECT id, name, position FROM custom_lists ORDER BY position")
        guard lists.count <= 1000 else { throw PersistenceError.invalidRecord }
        var total = 0
        for (index, row) in lists.enumerated() {
            let name: Data = row["name"]
            guard CustomListID(row["id"]) != nil, row["position"] as Int == index,
                  let text = String(data: name, encoding: .utf8), CustomListName(text) != nil else {
                throw PersistenceError.invalidRecord
            }
            // Positions are unique per list, so the two endpoints and the count prove continuity.
            guard let count = try Int.fetchOne(db, sql: """
                SELECT count(*) FROM custom_list_items WHERE list_id = ?
                HAVING count(*) = 0 OR (min(position) = 0 AND max(position) = count(*) - 1)
                """, arguments: [row["id"] as String]) else { throw PersistenceError.invalidRecord }
            total += count
            guard count <= 50_000, total <= 100_000 else { throw PersistenceError.invalidRecord }
        }
        let distinct = try Int.fetchOne(db, sql: "SELECT count(DISTINCT media_id) FROM custom_list_items") ?? 0
        guard distinct <= 50_000 else { throw PersistenceError.invalidRecord }
        let missingPrimary = try Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM custom_list_items i WHERE NOT EXISTS (
                SELECT 1 FROM media_aliases a WHERE a.media_id = i.media_id AND a.is_alias = 0))
            """)
        guard missingPrimary != true else { throw PersistenceError.invalidRecord }
    }

    static let legacyMigrations: Set<String> = [
        "v0_foundation_bootstrap", "v1_portable_persistence", "v2_media_integrity",
        "v3_release_event_indexes", "v4_media_details", "v5_calendar_refresh",
        "v6_background_refresh", "v7_release_notifications"
    ]

    // GRDB runs this and the migration ledger update in one transaction, checking FKs before commit.
    static func upgradeLegacyDatabase(_ db: Database) throws {
        // The old restore inserted sorted references. Neither rowid nor the FK witness
        // identifies the original TMDB request. Keep the legacy text order per owner.
        try db.execute(sql: """
            ALTER TABLE media_aliases ADD COLUMN is_alias INTEGER NOT NULL DEFAULT 0 CHECK (is_alias IN (0, 1));
            UPDATE media_aliases SET is_alias = 1
            WHERE rowid IN (
                SELECT alias_row FROM (
                    SELECT rowid AS alias_row, row_number() OVER (
                        PARTITION BY media_id, source, kind ORDER BY CAST(external_id AS TEXT)
                    ) AS position FROM media_aliases
                ) WHERE position > 1
            );
            CREATE UNIQUE INDEX media_aliases_primary ON media_aliases (media_id) WHERE is_alias = 0;

            CREATE TEMP TABLE saved_retention AS SELECT * FROM retained_media;
            DROP TABLE retained_media;
            \(retentionSQL)
            INSERT INTO retained_media SELECT * FROM saved_retention;
            DROP TABLE saved_retention;
            \(retentionIntegritySQL)
            """)
    }

    private static let retentionSQL = """
        CREATE TABLE retained_media (
            media_id INTEGER NOT NULL REFERENCES media ON DELETE CASCADE,
            source_version INTEGER NOT NULL CHECK (source_version IN (1, 2, 3, 4)),
            reason TEXT NOT NULL CHECK (reason IN ('METADATA_ONLY', 'POSITIVE_SERIES_RUNTIME')),
            PRIMARY KEY (media_id, reason)
        ) STRICT;

        CREATE TRIGGER retained_media_check_insert BEFORE INSERT ON retained_media
        WHEN NEW.reason = 'POSITIVE_SERIES_RUNTIME'
         AND NOT EXISTS (
             SELECT 1 FROM media WHERE id = NEW.media_id AND kind = 'SERIES' AND runtime_minutes IS NOT NULL
         )
        BEGIN
            SELECT RAISE(ABORT, 'positive series runtime retention requires a series with runtime');
        END;

        CREATE TRIGGER retained_media_check_update BEFORE UPDATE ON retained_media
        WHEN NEW.reason = 'POSITIVE_SERIES_RUNTIME'
         AND NOT EXISTS (
             SELECT 1 FROM media WHERE id = NEW.media_id AND kind = 'SERIES' AND runtime_minutes IS NOT NULL
         )
        BEGIN
            SELECT RAISE(ABORT, 'positive series runtime retention requires a series with runtime');
        END;
        """

    private static let retentionIntegritySQL = """
        CREATE TRIGGER retention_keep_source BEFORE INSERT ON retained_media
        WHEN EXISTS (SELECT 1 FROM retained_media WHERE media_id = NEW.media_id
                     AND source_version <> NEW.source_version) BEGIN
            SELECT RAISE(ABORT, 'inconsistent import source');
        END;

        CREATE TRIGGER retention_immutable BEFORE UPDATE ON retained_media
        WHEN NEW.media_id IS NOT OLD.media_id OR NEW.source_version IS NOT OLD.source_version
          OR NEW.reason IS NOT OLD.reason BEGIN
            SELECT RAISE(ABORT, 'import retention is immutable');
        END;

        CREATE TRIGGER retention_keep_reason BEFORE DELETE ON retained_media
        WHEN EXISTS (SELECT 1 FROM media WHERE id = OLD.media_id) BEGIN
            SELECT RAISE(ABORT, 'delete the owning media to remove import retention');
        END;
        """

    // STRICT guarantees exact storage classes after lossless coercion. INT keys reject NULL
    // instead of allocating a rowid, while keeping rowids so SQLite/GRDB can observe changes.
    static let sql = """
        CREATE TABLE media (
            id INTEGER PRIMARY KEY AUTOINCREMENT CHECK (id > 0),
            kind TEXT NOT NULL CHECK (kind IN ('MOVIE', 'SERIES')),
            title BLOB NOT NULL CHECK (length(title) > 0),
            original_title BLOB,
            overview BLOB,
            poster_url BLOB,
            release_day INTEGER CHECK (release_day BETWEEN -365243219162 AND 365241780471),
            runtime_minutes INTEGER CHECK (runtime_minutes BETWEEN 1 AND 2147483647),
            UNIQUE (id, kind)
        ) STRICT;

        CREATE TRIGGER media_keep_kind BEFORE UPDATE OF kind ON media
        WHEN OLD.kind <> NEW.kind BEGIN
            SELECT RAISE(ABORT, 'media kind is immutable');
        END;

        CREATE TABLE media_aliases (
            source TEXT NOT NULL CHECK (source = 'TMDB'),
            kind TEXT NOT NULL CHECK (kind IN ('MOVIE', 'SERIES')),
            external_id INTEGER NOT NULL CHECK (external_id > 0),
            media_id INTEGER NOT NULL,
            is_alias INTEGER NOT NULL DEFAULT 0 CHECK (is_alias IN (0, 1)),
            PRIMARY KEY (source, kind, external_id),
            FOREIGN KEY (media_id, kind) REFERENCES media (id, kind) ON DELETE CASCADE
        ) STRICT;
        CREATE INDEX media_aliases_owner ON media_aliases (media_id);
        CREATE UNIQUE INDEX media_aliases_primary ON media_aliases (media_id) WHERE is_alias = 0;

        CREATE TABLE media_genres (
            media_id INTEGER NOT NULL REFERENCES media ON DELETE CASCADE,
            position INTEGER NOT NULL CHECK (position BETWEEN 0 AND 99),
            name BLOB NOT NULL CHECK (length(name) > 0),
            source TEXT,
            genre_id INTEGER,
            PRIMARY KEY (media_id, position),
            CHECK ((source IS NULL AND genre_id IS NULL) OR
                   (source IS NOT NULL AND source = 'TMDB' AND genre_id IS NOT NULL AND genre_id > 0))
        ) STRICT;

        CREATE TABLE library_membership (
            media_id INT NOT NULL PRIMARY KEY REFERENCES media ON DELETE CASCADE,
            added_s INTEGER NOT NULL CHECK (added_s BETWEEN -31557014167219200 AND 31556889864403199),
            added_ns INTEGER NOT NULL CHECK (added_ns BETWEEN 0 AND 999999999)
        ) STRICT;

        CREATE TABLE abandoned_series (
            media_id INT NOT NULL PRIMARY KEY REFERENCES library_membership ON DELETE CASCADE,
            kind TEXT GENERATED ALWAYS AS ('SERIES') VIRTUAL,
            FOREIGN KEY (media_id, kind) REFERENCES media (id, kind) ON DELETE CASCADE
        ) STRICT;

        CREATE TABLE favorites (
            media_id INT NOT NULL PRIMARY KEY REFERENCES media ON DELETE CASCADE,
            added_s INTEGER CHECK (added_s BETWEEN -31557014167219200 AND 31556889864403199),
            added_ns INTEGER CHECK (added_ns BETWEEN 0 AND 999999999),
            CHECK ((added_s IS NULL) = (added_ns IS NULL))
        ) STRICT;

        CREATE TABLE ratings (
            media_id INT NOT NULL PRIMARY KEY REFERENCES media ON DELETE CASCADE,
            value INTEGER NOT NULL CHECK (value BETWEEN 1 AND 10),
            rated_s INTEGER NOT NULL CHECK (rated_s BETWEEN -31557014167219200 AND 31556889864403199),
            rated_ns INTEGER NOT NULL CHECK (rated_ns BETWEEN 0 AND 999999999),
            updated_s INTEGER NOT NULL CHECK (updated_s BETWEEN -31557014167219200 AND 31556889864403199),
            updated_ns INTEGER NOT NULL CHECK (updated_ns BETWEEN 0 AND 999999999),
            CHECK ((updated_s, updated_ns) >= (rated_s, rated_ns))
        ) STRICT;

        CREATE TABLE movie_viewing (
            media_id INT NOT NULL PRIMARY KEY,
            kind TEXT GENERATED ALWAYS AS ('MOVIE') VIRTUAL,
            watched_s INTEGER NOT NULL CHECK (watched_s BETWEEN -31557014167219200 AND 31556889864403199),
            watched_ns INTEGER NOT NULL CHECK (watched_ns BETWEEN 0 AND 999999999),
            watched_day INTEGER CHECK (watched_day BETWEEN -365243219162 AND 365241780471),
            FOREIGN KEY (media_id, kind) REFERENCES media (id, kind) ON DELETE CASCADE
        ) STRICT;

        CREATE TABLE series_completion (
            media_id INT NOT NULL PRIMARY KEY,
            kind TEXT GENERATED ALWAYS AS ('SERIES') VIRTUAL,
            completed_s INTEGER NOT NULL CHECK (completed_s BETWEEN -31557014167219200 AND 31556889864403199),
            completed_ns INTEGER NOT NULL CHECK (completed_ns BETWEEN 0 AND 999999999),
            watched_day INTEGER CHECK (watched_day BETWEEN -365243219162 AND 365241780471),
            FOREIGN KEY (media_id, kind) REFERENCES media (id, kind) ON DELETE CASCADE
        ) STRICT;

        CREATE TABLE seasons (
            id INTEGER PRIMARY KEY AUTOINCREMENT CHECK (id > 0),
            media_id INTEGER NOT NULL,
            kind TEXT GENERATED ALWAYS AS ('SERIES') VIRTUAL,
            source TEXT NOT NULL DEFAULT 'TMDB' CHECK (source = 'TMDB'),
            external_id INTEGER NOT NULL CHECK (external_id > 0),
            position INTEGER NOT NULL CHECK (position BETWEEN 0 AND 2147483647),
            name BLOB,
            overview BLOB,
            poster_url BLOB,
            air_day INTEGER CHECK (air_day BETWEEN -365243219162 AND 365241780471),
            declared_count INTEGER CHECK (declared_count BETWEEN 0 AND 2147483647),
            is_known_empty INTEGER NOT NULL DEFAULT 0 CHECK (is_known_empty IN (0, 1)),
            CHECK (is_known_empty = 0 OR (declared_count IS NOT NULL AND declared_count = 0)),
            UNIQUE (source, external_id),
            UNIQUE (media_id, position),
            UNIQUE (id, is_known_empty),
            FOREIGN KEY (media_id, kind) REFERENCES media (id, kind) ON DELETE CASCADE
        ) STRICT;

        CREATE TABLE episodes (
            id INTEGER PRIMARY KEY AUTOINCREMENT CHECK (id > 0),
            season_id INTEGER NOT NULL,
            requires_nonempty INTEGER GENERATED ALWAYS AS (0) VIRTUAL,
            source TEXT NOT NULL DEFAULT 'TMDB' CHECK (source = 'TMDB'),
            external_id INTEGER NOT NULL CHECK (external_id > 0),
            position INTEGER NOT NULL CHECK (position BETWEEN 1 AND 2147483647),
            title BLOB NOT NULL,
            overview BLOB,
            air_day INTEGER CHECK (air_day BETWEEN -365243219162 AND 365241780471),
            runtime_minutes INTEGER CHECK (runtime_minutes BETWEEN 1 AND 2147483647),
            still_url BLOB,
            UNIQUE (source, external_id),
            UNIQUE (season_id, position),
            FOREIGN KEY (season_id, requires_nonempty) REFERENCES seasons (id, is_known_empty)
                ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED
        ) STRICT;

        CREATE TRIGGER seasons_keep_parent BEFORE UPDATE OF media_id ON seasons
        WHEN OLD.media_id <> NEW.media_id BEGIN
            SELECT RAISE(ABORT, 'season parent is immutable');
        END;

        CREATE TRIGGER episodes_keep_parent BEFORE UPDATE OF season_id ON episodes
        WHEN OLD.season_id <> NEW.season_id BEGIN
            SELECT RAISE(ABORT, 'episode parent is immutable');
        END;

        CREATE TABLE episode_viewing (
            episode_id INT NOT NULL PRIMARY KEY REFERENCES episodes ON DELETE CASCADE,
            watched_s INTEGER NOT NULL CHECK (watched_s BETWEEN -31557014167219200 AND 31556889864403199),
            watched_ns INTEGER NOT NULL CHECK (watched_ns BETWEEN 0 AND 999999999)
        ) STRICT;
        CREATE INDEX episode_viewing_chronology ON episode_viewing (watched_s, watched_ns, episode_id);

        CREATE TABLE portable_preferences (
            singleton INT NOT NULL PRIMARY KEY CHECK (singleton = 1),
            theme TEXT NOT NULL DEFAULT 'SYSTEM_DEFAULT' CHECK (theme IN ('SYSTEM_DEFAULT', 'LIGHT', 'DARK')),
            language TEXT NOT NULL DEFAULT 'ENGLISH' CHECK (language IN ('ENGLISH', 'ITALIAN')),
            hide_spoilers INTEGER NOT NULL DEFAULT 0 CHECK (hide_spoilers IN (0, 1)),
            watched_movies TEXT NOT NULL DEFAULT 'LIST' CHECK (watched_movies IN ('LIST', 'GRID')),
            watched_series TEXT NOT NULL DEFAULT 'LIST' CHECK (watched_series IN ('LIST', 'GRID')),
            watch_later_movies TEXT NOT NULL DEFAULT 'LIST' CHECK (watch_later_movies IN ('LIST', 'GRID')),
            watch_later_series TEXT NOT NULL DEFAULT 'LIST' CHECK (watch_later_series IN ('LIST', 'GRID')),
            favorite_movies TEXT NOT NULL DEFAULT 'LIST' CHECK (favorite_movies IN ('LIST', 'GRID')),
            favorite_series TEXT NOT NULL DEFAULT 'LIST' CHECK (favorite_series IN ('LIST', 'GRID')),
            lead_days INTEGER NOT NULL DEFAULT 1 CHECK (lead_days IN (0, 1, 3, 7)),
            notify_movies INTEGER NOT NULL DEFAULT 1 CHECK (notify_movies IN (0, 1)),
            notify_seasons INTEGER NOT NULL DEFAULT 1 CHECK (notify_seasons IN (0, 1)),
            notify_episodes INTEGER NOT NULL DEFAULT 1 CHECK (notify_episodes IN (0, 1))
        ) STRICT;
        INSERT INTO portable_preferences (singleton) VALUES (1);

        \(retentionSQL)

        CREATE TABLE release_events (
            id INTEGER PRIMARY KEY AUTOINCREMENT CHECK (id > 0),
            media_id INTEGER NOT NULL,
            season_id INTEGER REFERENCES seasons ON DELETE CASCADE,
            episode_id INTEGER REFERENCES episodes ON DELETE CASCADE,
            event_type TEXT NOT NULL CHECK (event_type IN ('MOVIE_RELEASE', 'SEASON_PREMIERE', 'EPISODE_AIRING')),
            event_day INTEGER NOT NULL CHECK (event_day BETWEEN -365243219162 AND 365241780471),
            required_media_kind TEXT GENERATED ALWAYS AS (
                CASE event_type WHEN 'MOVIE_RELEASE' THEN 'MOVIE' ELSE 'SERIES' END
            ) VIRTUAL,
            CHECK (
                (event_type = 'MOVIE_RELEASE' AND season_id IS NULL AND episode_id IS NULL) OR
                (event_type = 'SEASON_PREMIERE' AND season_id IS NOT NULL AND episode_id IS NULL) OR
                (event_type = 'EPISODE_AIRING' AND season_id IS NOT NULL AND episode_id IS NOT NULL)
            ),
            FOREIGN KEY (media_id, required_media_kind) REFERENCES media (id, kind) ON DELETE CASCADE
        ) STRICT;
        CREATE UNIQUE INDEX release_events_unique_movie ON release_events (media_id) WHERE event_type = 'MOVIE_RELEASE';
        CREATE UNIQUE INDEX release_events_unique_season ON release_events (season_id) WHERE event_type = 'SEASON_PREMIERE';
        CREATE UNIQUE INDEX release_events_unique_episode ON release_events (episode_id) WHERE event_type = 'EPISODE_AIRING';

        CREATE TRIGGER release_events_parent_insert BEFORE INSERT ON release_events
        WHEN (NEW.season_id IS NOT NULL AND EXISTS (
                  SELECT 1 FROM seasons WHERE id = NEW.season_id AND media_id <> NEW.media_id
              ))
          OR (NEW.episode_id IS NOT NULL AND EXISTS (
                  SELECT 1 FROM episodes WHERE id = NEW.episode_id AND season_id <> NEW.season_id
              ))
        BEGIN
            SELECT RAISE(ABORT, 'release event parent mismatch');
        END;

        CREATE TRIGGER release_events_parent_update BEFORE UPDATE ON release_events
        WHEN (NEW.season_id IS NOT NULL AND EXISTS (
                  SELECT 1 FROM seasons WHERE id = NEW.season_id AND media_id <> NEW.media_id
              ))
          OR (NEW.episode_id IS NOT NULL AND EXISTS (
                  SELECT 1 FROM episodes WHERE id = NEW.episode_id AND season_id <> NEW.season_id
              ))
        BEGIN
            SELECT RAISE(ABORT, 'release event parent mismatch');
        END;

        CREATE TABLE season_cache_state (
            season_id INT NOT NULL PRIMARY KEY REFERENCES seasons ON DELETE CASCADE,
            language TEXT NOT NULL CHECK (language IN ('ENGLISH', 'ITALIAN')),
            fetched_s INTEGER NOT NULL CHECK (fetched_s BETWEEN -31557014167219200 AND 31556889864403199),
            fetched_ns INTEGER NOT NULL CHECK (fetched_ns BETWEEN 0 AND 999999999)
        ) STRICT;

        CREATE TABLE restore_state (
            singleton INT NOT NULL PRIMARY KEY CHECK (singleton = 1),
            generation INTEGER NOT NULL DEFAULT 0 CHECK (generation >= 0),
            revision INTEGER NOT NULL DEFAULT 0 CHECK (revision >= 0)
        ) STRICT;
        INSERT INTO restore_state (singleton) VALUES (1);

        CREATE TRIGGER keep_portable_preferences BEFORE DELETE ON portable_preferences BEGIN
            SELECT RAISE(ABORT, 'portable preferences are replaced in place');
        END;

        CREATE TRIGGER keep_restore_state BEFORE DELETE ON restore_state BEGIN
            SELECT RAISE(ABORT, 'restore state survives replacement');
        END;

        CREATE INDEX release_events_media ON release_events (media_id);
        CREATE INDEX release_events_season ON release_events (season_id);
        CREATE INDEX release_events_episode ON release_events (episode_id);

        CREATE UNIQUE INDEX media_aliases_owned_ref ON media_aliases(media_id, external_id);
        CREATE TABLE media_requirements (
            media_id INT PRIMARY KEY REFERENCES media ON DELETE CASCADE,
            alias_id INTEGER NOT NULL,
            runtime_reason TEXT,
            FOREIGN KEY (media_id, alias_id) REFERENCES media_aliases(media_id, external_id)
                DEFERRABLE INITIALLY DEFERRED,
            FOREIGN KEY (media_id, runtime_reason) REFERENCES retained_media(media_id, reason)
                DEFERRABLE INITIALLY DEFERRED
        ) STRICT;

        CREATE TRIGGER media_require_insert AFTER INSERT ON media BEGIN
            INSERT INTO media_requirements VALUES (NEW.id, 0,
                CASE WHEN NEW.kind = 'SERIES' AND NEW.runtime_minutes IS NOT NULL
                     THEN 'POSITIVE_SERIES_RUNTIME' END);
        END;

        CREATE TRIGGER media_require_alias AFTER INSERT ON media_aliases BEGIN
            UPDATE media_requirements SET alias_id = NEW.external_id
            WHERE media_id = NEW.media_id AND alias_id = 0;
        END;

        CREATE TRIGGER media_alias_immutable BEFORE UPDATE ON media_aliases
        WHEN OLD.media_id IS NOT NEW.media_id OR OLD.external_id IS NOT NEW.external_id
          OR OLD.kind IS NOT NEW.kind OR OLD.source IS NOT NEW.source BEGIN
            SELECT RAISE(ABORT, 'alias identity and ownership are immutable');
        END;

        CREATE TRIGGER media_alias_removed AFTER DELETE ON media_aliases BEGIN
            UPDATE media_requirements SET alias_id = coalesce(
                (SELECT min(external_id) FROM media_aliases WHERE media_id = OLD.media_id), 0)
            WHERE media_id = OLD.media_id AND alias_id = OLD.external_id;
        END;

        CREATE TRIGGER media_requirements_no_replace BEFORE INSERT ON media_requirements
        WHEN EXISTS (SELECT 1 FROM media_requirements WHERE media_id = NEW.media_id) BEGIN
            SELECT RAISE(ABORT, 'media requirements already exist');
        END;

        CREATE TRIGGER media_keep_requirements BEFORE DELETE ON media_requirements
        WHEN EXISTS (SELECT 1 FROM media WHERE id = OLD.media_id) BEGIN
            SELECT RAISE(ABORT, 'media requires identity');
        END;

        CREATE TRIGGER media_keep_requirement_owner BEFORE UPDATE ON media_requirements
        WHEN NEW.media_id IS NOT OLD.media_id OR NEW.runtime_reason IS NOT OLD.runtime_reason BEGIN
            SELECT RAISE(ABORT, 'media requirements are immutable');
        END;

        CREATE TRIGGER media_keep_series_runtime BEFORE UPDATE OF runtime_minutes ON media
        WHEN OLD.kind = 'SERIES' AND OLD.runtime_minutes IS NOT NEW.runtime_minutes BEGIN
            SELECT RAISE(ABORT, 'series runtime is import-only');
        END;

        \(retentionIntegritySQL)

        CREATE TABLE media_details (
            media_id INT NOT NULL PRIMARY KEY REFERENCES media ON DELETE CASCADE,
            language TEXT NOT NULL CHECK(language IN ('ENGLISH','ITALIAN')),
            fetched_s INTEGER NOT NULL, fetched_ns INTEGER NOT NULL,
            status TEXT, backdrop TEXT, season_count INTEGER, episode_count INTEGER
        ) STRICT;
        CREATE TRIGGER invalidate_moved_season AFTER UPDATE OF external_id, position ON seasons
        WHEN OLD.external_id != NEW.external_id OR OLD.position != NEW.position
        BEGIN
            DELETE FROM season_cache_state WHERE season_id = OLD.id;
        END;

        CREATE TABLE calendar_refresh (
            singleton INTEGER PRIMARY KEY CHECK(singleton=1),
            attempted TEXT NOT NULL, succeeded TEXT,
            job TEXT NOT NULL, base_revision INTEGER, last_revision INTEGER
        ) STRICT;

        CREATE TABLE background_refresh_titles (
            media_id INTEGER PRIMARY KEY REFERENCES media ON DELETE CASCADE,
            attempted_s INTEGER NOT NULL, attempted_ns INTEGER NOT NULL,
            season_first INTEGER, season_cursor INTEGER
        ) STRICT;
        CREATE TABLE background_refresh_schedule (
            singleton INTEGER PRIMARY KEY CHECK(singleton=1),
            regular_due INTEGER NOT NULL,
            retry_due INTEGER, attempts INTEGER NOT NULL CHECK(attempts BETWEEN 1 AND 3),
            not_before INTEGER
        ) STRICT;

        CREATE TABLE release_notification_ledger (
            request_id TEXT PRIMARY KEY NOT NULL,
            state TEXT NOT NULL CHECK(state IN ('planned','submitting','accepted','pending',
                'delivered','failed','cancelled','ambiguous')),
            updated REAL NOT NULL, token TEXT, expires REAL,
            catch_up INTEGER NOT NULL CHECK(catch_up IN (0, 1)),
            CHECK((token IS NULL AND expires IS NULL) OR (token IS NOT NULL AND expires IS NOT NULL))
        ) STRICT;
        CREATE TABLE release_notification_aliases (
            identity TEXT NOT NULL,
            request_id TEXT NOT NULL REFERENCES release_notification_ledger ON DELETE CASCADE,
            PRIMARY KEY(identity, request_id)
        ) STRICT;
        CREATE INDEX release_notification_alias_owner ON release_notification_aliases(request_id);

        CREATE TABLE foundation_media_items (
            id TEXT NOT NULL PRIMARY KEY,
            kind_raw_value TEXT NOT NULL,
            title TEXT NOT NULL,
            release_year INTEGER,
            status_raw_value TEXT NOT NULL,
            personal_rating INTEGER,
            updated_s INTEGER NOT NULL CHECK (updated_s BETWEEN -31557014167219200 AND 31556889864403199),
            updated_ns INTEGER NOT NULL CHECK (updated_ns BETWEEN 0 AND 999999999)
        ) STRICT;
        CREATE INDEX foundation_media_items_chronology ON foundation_media_items (updated_s, updated_ns, id);
        """
}
