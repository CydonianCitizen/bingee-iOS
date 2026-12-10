"""Verify and measure the production M1.2 DDL with host SQLite."""

import platform
import re
import sqlite3
import statistics
import tempfile
import time
from contextlib import closing
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCHEMA = ROOT / "Bingee/Data/Persistence/PortableSchema.swift"


def install(db):
    db.execute("PRAGMA foreign_keys = ON")
    ddl = re.search(r'let sql = """\n(.*?)\n\s*"""', SCHEMA.read_text(encoding="utf-8"), re.S)
    db.executescript(ddl[1])


def verify(db):
    install(db)
    db.executescript("""
        INSERT INTO media (id, kind, title, runtime_minutes)
            VALUES (1, 'MOVIE', X'C3A9', 97), (2, 'SERIES', X'65CC81', 25), (3, 'SERIES', X'43', NULL);
        INSERT INTO media_aliases VALUES ('TMDB', 'MOVIE', 1, 1),
            ('TMDB', 'SERIES', 1, 2), ('TMDB', 'SERIES', 10, 2);
        INSERT INTO library_membership VALUES (2, 0, 0);
        INSERT INTO abandoned_series (media_id) VALUES (2);
        INSERT INTO favorites VALUES (2, NULL, NULL);
        INSERT INTO ratings VALUES (2, 10, -1, 999999998, -1, 999999999);
        INSERT INTO series_completion (media_id, completed_s, completed_ns, watched_day)
            VALUES (2, 31556889864403199, 999999999, -365243219162);
        INSERT INTO movie_viewing (media_id, watched_s, watched_ns, watched_day)
            VALUES (1, -31557014167219200, 0, 365241780471);
        INSERT INTO media_genres VALUES (1, 0, X'F09F8EA5', 'TMDB', 9223372036854775807),
            (1, 1, X'65CC81', NULL, NULL);
        INSERT INTO seasons (id, media_id, source, external_id, position, declared_count)
            VALUES (1, 2, 'TMDB', 1, 0, 2), (2, 2, 'TMDB', 2, 1, 0);
        INSERT INTO episodes (id, season_id, source, external_id, position, title)
            VALUES (1, 1, 'TMDB', 1, 1, X'');
        INSERT INTO episode_viewing VALUES (1, -1, 999999999);
        INSERT INTO retained_media VALUES (2, 2, 'METADATA_ONLY'), (2, 2, 'POSITIVE_SERIES_RUNTIME');
        INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day)
            VALUES (1, NULL, NULL, 'MOVIE_RELEASE', 20605),
                   (2, 1, 1, 'EPISODE_AIRING', 20606);
        INSERT INTO season_cache_state VALUES (1, 'ITALIAN', 0, 0);
    """)
    invalid = [
        "UPDATE media SET kind='SERIES' WHERE id=1",
        "INSERT INTO media_aliases VALUES ('TMDB','MOVIE',1,1)",
        "INSERT INTO media_aliases VALUES ('TMDB','MOVIE',2,2)",
        "INSERT INTO media_aliases VALUES ('TMDB','MOVIE',0,1)",
        "INSERT INTO media_aliases VALUES ('IMDB','MOVIE',2,1)",
        "INSERT INTO media_aliases VALUES ('TMDB','MOVIE',9223372036854775808,1)",
        "INSERT INTO seasons (media_id,source,external_id,position) VALUES (1,'TMDB',4,0)",
        "INSERT INTO seasons (media_id,source,external_id,position) VALUES (2,'TMDB',4,0)",
        "INSERT INTO seasons (media_id,source,external_id,position) VALUES (2,'IMDB',4,2)",
        "INSERT INTO seasons (media_id,source,external_id,position,declared_count) VALUES (2,'TMDB',4,2,-1)",
        "INSERT INTO seasons (media_id,source,external_id,position,is_known_empty) VALUES (2,'TMDB',4,2,1)",
        "UPDATE seasons SET media_id=3 WHERE id=1",
        "INSERT INTO episodes (season_id,source,external_id,position,title) VALUES (1,'TMDB',4,1,X'')",
        "INSERT INTO episodes (season_id,source,external_id,position,title) VALUES (999,'TMDB',4,1,X'')",
        "INSERT INTO episodes (season_id,source,external_id,position,title) VALUES (2,'TMDB',4,0,X'')",
        "INSERT INTO episodes (season_id,source,external_id,position,title) VALUES (2,'IMDB',4,1,X'')",
        "INSERT INTO library_membership VALUES (NULL,0,0)",
        "UPDATE episodes SET season_id=2 WHERE id=1",
        "INSERT INTO favorites VALUES (1,NULL,0)",
        "INSERT INTO favorites VALUES (1,0,NULL)",
        "INSERT INTO favorites VALUES (1,0,1000000000)",
        "INSERT INTO favorites VALUES (1,0,1.5)",
        "INSERT INTO ratings VALUES (1,11,0,0,0,0)",
        "INSERT INTO ratings VALUES (1,8,0,1,0,0)",
        "INSERT INTO movie_viewing (media_id,watched_s,watched_ns) VALUES (2,0,0)",
        "INSERT INTO series_completion (media_id,completed_s,completed_ns) VALUES (1,0,0)",
        "INSERT INTO abandoned_series (media_id) VALUES (1)",
        "INSERT INTO abandoned_series (media_id) VALUES (3)",
        "INSERT INTO media_genres VALUES (1,2,X'41',NULL,1)",
        "INSERT INTO media_genres VALUES (1,2,X'41','TMDB',NULL)",
        "INSERT INTO media_genres VALUES (1,2,X'41','TMDB',9223372036854776000)",
        "INSERT INTO retained_media VALUES (1,2,'POSITIVE_SERIES_RUNTIME')",
        "INSERT INTO retained_media VALUES (3,2,'POSITIVE_SERIES_RUNTIME')",
        "INSERT INTO retained_media VALUES (1,2,'OTHER')",
        "INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day) VALUES (1,NULL,NULL,'MOVIE_RELEASE',1)",
        "INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day) VALUES (2,NULL,NULL,'MOVIE_RELEASE',1)",
        "INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day) VALUES (3,1,NULL,'SEASON_PREMIERE',1)",
        "INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day) VALUES (2,2,1,'EPISODE_AIRING',1)",
        "UPDATE media SET runtime_minutes=0 WHERE id=1",
        "UPDATE media SET release_day=365241780472 WHERE id=1",
        "UPDATE portable_preferences SET lead_days=2",
        "UPDATE portable_preferences SET watched_movies='TABLE'",
        "UPDATE portable_preferences SET language='FR'",
        "UPDATE portable_preferences SET notify_episodes=2",
        "DELETE FROM portable_preferences",
        "DELETE FROM restore_state",
        "UPDATE seasons SET declared_count=0,is_known_empty=1 WHERE id=1",
    ]
    for sql in invalid:
        try:
            with db:
                db.execute(sql)
        except sqlite3.IntegrityError:
            if db.in_transaction:
                db.rollback()
            continue
        raise AssertionError(f"Accepted invalid SQL: {sql}")
    assert db.execute("SELECT id, hex(title) FROM media ORDER BY title").fetchall() == [
        (3, "43"), (2, "65CC81"), (1, "C3A9")
    ]
    assert db.execute("SELECT genre_id, typeof(genre_id) FROM media_genres WHERE position=0").fetchone() == (
        9223372036854775807, "integer"
    )
    with db:
        db.execute("UPDATE seasons SET is_known_empty=1 WHERE id=2")
        db.execute("INSERT INTO episodes (season_id,source,external_id,position,title) VALUES (2,'TMDB',2,1,X'')")
        db.execute("UPDATE seasons SET is_known_empty=0,declared_count=1 WHERE id=2")
        db.execute("DELETE FROM library_membership WHERE media_id=2")
    assert db.execute("SELECT count(*) FROM abandoned_series").fetchone() == (0,)
    for table in ("favorites", "ratings", "series_completion", "episode_viewing"):
        assert db.execute(f"SELECT count(*) FROM {table}").fetchone() == (1,)
    assert db.execute("SELECT count(*) FROM retained_media").fetchone() == (2,)
    assert db.execute("PRAGMA foreign_key_check").fetchall() == []
    print(f"SQLite assertions passed, including {len(invalid)} rejected SQL mutations")


def checkpoint_size(db, path):
    db.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchall()
    return path.stat().st_size


def median_read(db, sql):
    timings = []
    for _ in range(50):
        start = time.perf_counter_ns()
        db.execute(sql).fetchall()
        timings.append((time.perf_counter_ns() - start) / 1000)
    return statistics.median(timings)


def populate(db, *, series_count, movie_count, seasons_per_series, episodes_per_season):
    total_media = series_count + movie_count
    total_seasons = series_count * seasons_per_series
    total_episodes = total_seasons * episodes_per_season
    max_n = max(total_media, total_seasons, total_episodes)
    db.executescript(f"""
        CREATE TEMP TABLE numbers AS
          WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<{max_n})
          SELECT i FROM n;
    """)
    db.execute(f"""
        INSERT INTO media (id,kind,title,runtime_minutes)
        SELECT i, CASE WHEN i<={series_count} THEN 'SERIES' ELSE 'MOVIE' END,
          CAST('Synthetic title '||i AS BLOB), CASE WHEN i>{series_count} THEN 97 END
        FROM numbers WHERE i<={total_media}
    """)
    db.execute("INSERT INTO media_aliases SELECT 'TMDB',kind,id,id FROM media")
    db.execute("INSERT INTO media_aliases SELECT 'TMDB',kind,id+1000000,id FROM media WHERE id%5=0")
    db.execute("INSERT INTO library_membership SELECT id, id*100, 0 FROM media WHERE id%5<>0")
    db.execute(f"""
        INSERT INTO abandoned_series (media_id)
        SELECT media_id FROM library_membership WHERE media_id<={series_count} AND media_id%7=0
    """)
    db.execute("INSERT INTO favorites SELECT id, NULL, NULL FROM media WHERE id%3=0")
    db.execute("INSERT INTO ratings SELECT id, 1+id%10, id, 0, id, 1 FROM media WHERE id%4=0")
    db.execute("INSERT INTO movie_viewing (media_id,watched_s,watched_ns) SELECT id, id, 0 FROM media WHERE kind='MOVIE' AND id%2=0")
    db.execute("INSERT INTO series_completion (media_id,completed_s,completed_ns) SELECT id, id, 0 FROM media WHERE kind='SERIES' AND id%8=0")
    db.execute("INSERT INTO media_genres SELECT id, 0, X'4472616D61', 'TMDB', 18 FROM media")
    db.execute("INSERT INTO media_genres SELECT id, 1, X'4C6567616379', NULL, NULL FROM media")
    db.execute(f"""
        INSERT INTO seasons (id,media_id,source,external_id,position,declared_count)
        SELECT i,(i-1)/{seasons_per_series}+1,'TMDB',i,(i-1)%{seasons_per_series},{episodes_per_season}
        FROM numbers WHERE i<={total_seasons}
    """)
    db.execute(f"""
        INSERT INTO episodes (id,season_id,source,external_id,position,title)
        SELECT i,(i-1)/{episodes_per_season}+1,'TMDB',i,(i-1)%{episodes_per_season}+1,CAST('Synthetic episode '||i AS BLOB)
        FROM numbers WHERE i<={total_episodes}
    """)
    db.execute("INSERT INTO episode_viewing SELECT id, id/100, id%100 FROM episodes WHERE id%8<>0")
    db.execute("INSERT INTO retained_media SELECT id, 2, 'METADATA_ONLY' FROM media WHERE id%20=0")
    db.execute(f"""
        INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day)
        SELECT id, NULL, NULL, 'MOVIE_RELEASE', 20600 + (id % 365)
        FROM media WHERE kind='MOVIE' AND id <= {series_count} + 500
    """)
    db.execute(f"""
        INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day)
        SELECT media_id, id, NULL, 'SEASON_PREMIERE', 20600 + (id % 365)
        FROM seasons WHERE id <= 500
    """)


def measure(label, path, *, series_count, movie_count, seasons_per_series, episodes_per_season):
    print(f"\n=== Workload: {label} ===")
    with closing(sqlite3.connect(path)) as db:
        install(db)
        db.execute("PRAGMA journal_mode = WAL")
        start = time.perf_counter()
        with db:
            populate(
                db,
                series_count=series_count,
                movie_count=movie_count,
                seasons_per_series=seasons_per_series,
                episodes_per_season=episodes_per_season,
            )
        print(f"Population and commit: {time.perf_counter()-start:.3f} s")
        cardinalities = {
            table: db.execute(f'SELECT count(*) FROM "{table}"').fetchone()[0]
            for (table,) in db.execute(
                "SELECT name FROM sqlite_schema WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
            )
        }
        print("Cardinalities:", cardinalities)
        assert db.execute("PRAGMA foreign_key_check").fetchall() == []
        db.execute("ANALYZE")
        print(f"Database (checkpointed): {checkpoint_size(db, path)} bytes")
        indexes = db.execute("SELECT name,tbl_name FROM sqlite_schema WHERE type='index' ORDER BY tbl_name, name").fetchall()
        for name, table in indexes:
            columns = db.execute("SELECT name FROM pragma_index_info(?) ORDER BY seqno", (name,)).fetchall()
            print(f"Index {name} on {table}: {', '.join(c[0] for c in columns)}")
        queries = {
            "qualified identity": f"SELECT media_id FROM media_aliases WHERE source='TMDB' AND kind='SERIES' AND external_id={series_count + 1000000}",
            "alias set": f"SELECT external_id FROM media_aliases WHERE media_id={series_count}",
            "seasons": f"SELECT * FROM seasons WHERE media_id={series_count} ORDER BY position",
            "season by ref": f"SELECT * FROM seasons WHERE source='TMDB' AND external_id={series_count * seasons_per_series}",
            "episodes": f"SELECT * FROM episodes WHERE season_id={series_count * seasons_per_series - 1} ORDER BY position",
            "episode by ref": f"SELECT * FROM episodes WHERE source='TMDB' AND external_id={series_count * seasons_per_series * episodes_per_season}",
            "ordered genres": f"SELECT * FROM media_genres WHERE media_id={series_count + 1} ORDER BY position",
            "personal rating": f"SELECT * FROM ratings WHERE media_id={series_count}",
            "episode chronology": "SELECT * FROM episode_viewing ORDER BY watched_s DESC, watched_ns DESC, episode_id DESC LIMIT 100",
            "membership delete": f"DELETE FROM library_membership WHERE media_id={series_count - 1}",
            "season delete": f"DELETE FROM seasons WHERE id={series_count * seasons_per_series}",
            "episode delete": f"DELETE FROM episodes WHERE id={series_count * seasons_per_series * episodes_per_season}",
        }
        for qlabel, sql in queries.items():
            plan = [line[3] for line in db.execute("EXPLAIN QUERY PLAN " + sql)]
            timing = f", median {median_read(db, sql):.1f} us" if sql.startswith("SELECT") else ""
            print(f"{qlabel}: {plan}{timing}")
        db.execute("VACUUM")
        full = checkpoint_size(db, path)
        db.execute("CREATE INDEX redundant_seasons_media ON seasons (media_id)")
        db.execute("CREATE INDEX redundant_episodes_season ON episodes (season_id)")
        db.execute("VACUUM")
        with_redundant_prefixes = checkpoint_size(db, path)
        db.execute("DROP INDEX redundant_seasons_media")
        db.execute("DROP INDEX redundant_episodes_season")
        db.execute("DROP INDEX episode_viewing_chronology")
        db.execute("VACUUM")
        without_chronology = checkpoint_size(db, path)
        db.execute("DROP INDEX media_aliases_owner")
        db.execute("VACUUM")
        constraints_only = checkpoint_size(db, path)
        for qlabel in ("episode chronology", "alias set"):
            sql = queries[qlabel]
            plan = [line[3] for line in db.execute("EXPLAIN QUERY PLAN " + sql)]
            print(f"{qlabel} without optional index: {plan}, median {median_read(db, sql):.1f} us")
        print(f"Compacted bytes: all indexes={full}, with redundant prefixes={with_redundant_prefixes} "
              f"(+{with_redundant_prefixes - full}), without chronology={without_chronology}, "
              f"constraint indexes only={constraints_only}")


def verify_wal(path):
    with closing(sqlite3.connect(path)) as writer, closing(sqlite3.connect(path)) as reader:
        install(writer)
        writer.execute("PRAGMA journal_mode = WAL")
        def language(db):
            return db.execute("SELECT language FROM portable_preferences").fetchone()[0]

        reader.execute("BEGIN")
        assert language(reader) == "ENGLISH"
        with writer:
            writer.execute("UPDATE portable_preferences SET language='ITALIAN'")
        assert language(reader) == "ENGLISH"
        reader.commit()
        assert language(reader) == "ITALIAN"

        try:
            with writer:
                writer.execute("UPDATE portable_preferences SET language='ENGLISH'")
                assert language(reader) == "ITALIAN"
                writer.execute("INSERT INTO ratings VALUES (10,9,0,0,0,0)")
        except sqlite3.IntegrityError:
            assert language(reader) == "ITALIAN"
        else:
            raise AssertionError("Expected orphan rating to roll back preferences")
    print("Independent WAL connections verified pre-commit isolation, read snapshot and rollback")


if __name__ == "__main__":
    print(platform.platform(), platform.machine(), platform.python_version(), sqlite3.sqlite_version)
    with closing(sqlite3.connect(":memory:")) as connection:
        verify(connection)
    with tempfile.TemporaryDirectory(prefix="bingee-m12-") as directory:
        verify_wal(Path(directory) / "wal.sqlite")
        measure(
            "Large library (2k titles, 3k seasons, 36k episodes)",
            Path(directory) / "large-library.sqlite",
            series_count=500,
            movie_count=1500,
            seasons_per_series=6,
            episodes_per_season=12,
        )
        measure(
            "Legacy over-v3 stress (12.5k titles, 10k seasons, 120k episodes, 105k viewings)",
            Path(directory) / "legacy-stress.sqlite",
            series_count=2000,
            movie_count=10500,
            seasons_per_series=5,
            episodes_per_season=12,
        )
