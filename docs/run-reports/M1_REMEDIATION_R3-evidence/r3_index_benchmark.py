"""M1.6-R3 before/after SQLite query-plan, cascade performance, storage, and integrity evidence.

Compares the production schema at v2_media_integrity (before v3_release_event_indexes)
against v3_release_event_indexes (after) using host SQLite with PRAGMA foreign_keys = ON.
"""

from __future__ import annotations

import json
import platform
import re
import sqlite3
import statistics
import tempfile
import time
from contextlib import closing
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SCHEMA_SWIFT = ROOT / "Bingee/Data/Persistence/PortableSchema.swift"


def extract_sql_blocks() -> tuple[str, str, str]:
    text = SCHEMA_SWIFT.read_text(encoding="utf-8")
    v1 = re.search(r'static let sql = """\n(.*?)\n\s*"""', text, re.S)
    v2 = re.search(r'static let integritySQL = """\n(.*?)\n\s*"""', text, re.S)
    v3 = re.search(r'static let releaseEventIndexSQL = """\n(.*?)\n\s*"""', text, re.S)
    assert v1 and v2 and v3, "Failed to extract PortableSchema.swift SQL blocks"
    return v1.group(1), v2.group(1), v3.group(1)


def open_db(path: Path, v1: str, v2: str, v3: str | None) -> sqlite3.Connection:
    db = sqlite3.connect(path)
    db.execute("PRAGMA foreign_keys = ON")
    db.execute("PRAGMA journal_mode = WAL")
    db.executescript(v1)
    db.executescript(v2)
    if v3 is not None:
        db.executescript(v3)
    return db


def checkpoint_size(db: sqlite3.Connection, path: Path) -> int:
    db.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchall()
    return path.stat().st_size


def has_dbstat(db: sqlite3.Connection) -> bool:
    try:
        db.execute("SELECT sum(pgsize) FROM dbstat WHERE name = 'release_events'").fetchone()
        return True
    except sqlite3.OperationalError:
        return False


def release_event_index_sizes(db: sqlite3.Connection) -> dict[str, int] | None:
    if not has_dbstat(db):
        return None
    rows = db.execute(
        """
        SELECT name, sum(pgsize)
        FROM dbstat
        WHERE name = 'release_events'
           OR name IN (
               SELECT name FROM sqlite_schema
               WHERE type = 'index' AND tbl_name = 'release_events'
           )
        GROUP BY name
        ORDER BY name
        """
    ).fetchall()
    return {name: int(sz) for name, sz in rows}


def run_m16_f03_workload(label: str, v1: str, v2: str, v3: str | None, *, trials: int = 3) -> dict:
    """Reproduces the exact M16-F03 audit workload:
    20,000 episodes + 20,000 EPISODE_AIRING release events (plus movie & season premiere events),
    then DELETE FROM episodes WHERE season_id = 40 AND position <= 2000.
    """
    insert_ms: list[float] = []
    delete_ms: list[float] = []
    plans: dict[str, list[str]] = {}
    inventory: dict[str, list[str]] = {}
    pre_delete_bytes = 0
    post_delete_bytes = 0
    pre_delete_vacuum_bytes = 0
    post_delete_vacuum_bytes = 0
    dbstat_pre: dict[str, int] | None = None
    remaining_counts: dict[str, int] = {}

    for t in range(trials):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "workload.sqlite"
            with closing(open_db(path, v1, v2, v3)) as db:
                t0 = time.perf_counter()
                db.executescript(
                    """
                    BEGIN IMMEDIATE;
                    INSERT INTO media (id, kind, title, runtime_minutes)
                        VALUES (1, 'SERIES', X'536572696573', NULL),
                               (2, 'MOVIE', X'4D6F766965', 110);
                    INSERT INTO media_aliases
                        VALUES ('TMDB', 'SERIES', 1001, 1),
                               ('TMDB', 'SERIES', 2001, 1),
                               ('TMDB', 'MOVIE', 1002, 2);
                    INSERT INTO library_membership VALUES (1, 1700000000, 0), (2, 1700000000, 0);
                    INSERT INTO seasons (id, media_id, source, external_id, position, declared_count)
                        VALUES (40, 1, 'TMDB', 40, 1, 20000);
                    WITH RECURSIVE seq(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM seq WHERE i < 20000)
                    INSERT INTO episodes (id, season_id, source, external_id, position, title)
                        SELECT i, 40, 'TMDB', i, i, CAST('Episode ' || i AS BLOB) FROM seq;
                    INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day)
                        VALUES (2, NULL, NULL, 'MOVIE_RELEASE', 20600),
                               (1, 40, NULL, 'SEASON_PREMIERE', 20601);
                    INSERT INTO release_events (media_id, season_id, episode_id, event_type, event_day)
                        SELECT 1, 40, id, 'EPISODE_AIRING', 20602 + (id % 365) FROM episodes;
                    COMMIT;
                    """
                )
                insert_ms.append((time.perf_counter() - t0) * 1000.0)
                db.execute("ANALYZE")

                if t == 0:
                    pre_delete_bytes = checkpoint_size(db, path)
                    db.execute("VACUUM")
                    pre_delete_vacuum_bytes = checkpoint_size(db, path)
                    dbstat_pre = release_event_index_sizes(db)
                    idx_rows = db.execute(
                        "SELECT name FROM sqlite_schema WHERE type='index' AND tbl_name='release_events' ORDER BY name"
                    ).fetchall()
                    for (idx_name,) in idx_rows:
                        cols = [r[0] for r in db.execute("SELECT name FROM pragma_index_info(?) ORDER BY seqno", (idx_name,))]
                        inventory[idx_name] = cols

                    probe_queries = {
                        "delete_media": "DELETE FROM media WHERE id = 1",
                        "delete_season": "DELETE FROM seasons WHERE id = 40",
                        "delete_episode_pk": "DELETE FROM episodes WHERE id = 1",
                        "delete_2000_episodes": "DELETE FROM episodes WHERE season_id = 40 AND position <= 2000",
                        "select_by_media": "SELECT * FROM release_events WHERE media_id = 1",
                        "select_by_season": "SELECT * FROM release_events WHERE season_id = 40",
                        "select_by_episode": "SELECT * FROM release_events WHERE episode_id = 1",
                    }
                    for qname, qsql in probe_queries.items():
                        plans[qname] = [r[3] for r in db.execute("EXPLAIN QUERY PLAN " + qsql).fetchall()]

                t1 = time.perf_counter()
                with db:
                    db.execute("DELETE FROM episodes WHERE season_id = 40 AND position <= 2000")
                delete_ms.append((time.perf_counter() - t1) * 1000.0)

                assert db.execute("PRAGMA foreign_key_check").fetchall() == []
                assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)

                if t == 0:
                    remaining_counts = {
                        "episodes": db.execute("SELECT count(*) FROM episodes").fetchone()[0],
                        "release_events_total": db.execute("SELECT count(*) FROM release_events").fetchone()[0],
                        "release_events_episode": db.execute(
                            "SELECT count(*) FROM release_events WHERE event_type = 'EPISODE_AIRING'"
                        ).fetchone()[0],
                        "release_events_season": db.execute(
                            "SELECT count(*) FROM release_events WHERE event_type = 'SEASON_PREMIERE'"
                        ).fetchone()[0],
                        "release_events_movie": db.execute(
                            "SELECT count(*) FROM release_events WHERE event_type = 'MOVIE_RELEASE'"
                        ).fetchone()[0],
                    }
                    post_delete_bytes = checkpoint_size(db, path)
                    db.execute("VACUUM")
                    post_delete_vacuum_bytes = checkpoint_size(db, path)

    return {
        "label": label,
        "trials": trials,
        "insert_ms": [round(x, 2) for x in insert_ms],
        "insert_median_ms": round(statistics.median(insert_ms), 2),
        "delete_ms": [round(x, 2) for x in delete_ms],
        "delete_median_ms": round(statistics.median(delete_ms), 2),
        "pre_delete_bytes": pre_delete_bytes,
        "pre_delete_vacuum_bytes": pre_delete_vacuum_bytes,
        "post_delete_bytes": post_delete_bytes,
        "post_delete_vacuum_bytes": post_delete_vacuum_bytes,
        "dbstat_pre": dbstat_pre,
        "release_event_indexes": inventory,
        "query_plans": plans,
        "remaining_counts": remaining_counts,
    }


def run_r06_populated_workload(
    label: str,
    v1: str,
    v2: str,
    v3: str,
    *,
    series_count: int,
    movie_count: int,
    seasons_per_series: int,
    episodes_per_season: int,
    dense_events: bool,
) -> dict:
    """Measures R-06 populated DB size, index storage overhead, and insert overhead before vs after v3 indexes."""
    total_media = series_count + movie_count
    total_seasons = series_count * seasons_per_series
    total_episodes = total_seasons * episodes_per_season
    max_n = max(total_media, total_seasons, total_episodes)

    def populate_and_measure(include_v3: bool) -> dict:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "r06.sqlite"
            with closing(open_db(path, v1, v2, v3 if include_v3 else None)) as db:
                t0 = time.perf_counter()
                with db:
                    db.execute(
                        f"""
                        CREATE TEMP TABLE numbers AS
                          WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<{max_n})
                          SELECT i FROM n
                        """
                    )
                    db.execute(
                        f"""
                        INSERT INTO media (id,kind,title,runtime_minutes)
                        SELECT i, CASE WHEN i<={series_count} THEN 'SERIES' ELSE 'MOVIE' END,
                          CAST('Synthetic title '||i AS BLOB), CASE WHEN i>{series_count} THEN 97 END
                        FROM numbers WHERE i<={total_media}
                        """
                    )
                    db.execute("INSERT INTO media_aliases SELECT 'TMDB',kind,id,id FROM media")
                    db.execute("INSERT INTO media_aliases SELECT 'TMDB',kind,id+1000000,id FROM media WHERE id%5=0")
                    db.execute("INSERT INTO library_membership SELECT id, id*100, 0 FROM media WHERE id%5<>0")
                    db.execute(
                        f"""
                        INSERT INTO abandoned_series (media_id)
                        SELECT media_id FROM library_membership WHERE media_id<={series_count} AND media_id%7=0
                        """
                    )
                    db.execute("INSERT INTO favorites SELECT id, NULL, NULL FROM media WHERE id%3=0")
                    db.execute("INSERT INTO ratings SELECT id, 1+id%10, id, 0, id, 1 FROM media WHERE id%4=0")
                    db.execute(
                        "INSERT INTO movie_viewing (media_id,watched_s,watched_ns) SELECT id, id, 0 FROM media WHERE kind='MOVIE' AND id%2=0"
                    )
                    db.execute(
                        "INSERT INTO series_completion (media_id,completed_s,completed_ns) SELECT id, id, 0 FROM media WHERE kind='SERIES' AND id%8=0"
                    )
                    db.execute("INSERT INTO media_genres SELECT id, 0, X'4472616D61', 'TMDB', 18 FROM media")
                    db.execute("INSERT INTO media_genres SELECT id, 1, X'4C6567616379', NULL, NULL FROM media")
                    db.execute(
                        f"""
                        INSERT INTO seasons (id,media_id,source,external_id,position,declared_count)
                        SELECT i,(i-1)/{seasons_per_series}+1,'TMDB',i,(i-1)%{seasons_per_series},{episodes_per_season}
                        FROM numbers WHERE i<={total_seasons}
                        """
                    )
                    db.execute(
                        f"""
                        INSERT INTO episodes (id,season_id,source,external_id,position,title)
                        SELECT i,(i-1)/{episodes_per_season}+1,'TMDB',i,(i-1)%{episodes_per_season}+1,CAST('Synthetic episode '||i AS BLOB)
                        FROM numbers WHERE i<={total_episodes}
                        """
                    )
                    db.execute("INSERT INTO episode_viewing SELECT id, id/100, id%100 FROM episodes WHERE id%8<>0")
                    db.execute("INSERT INTO retained_media SELECT id, 2, 'METADATA_ONLY' FROM media WHERE id%20=0")
                    db.execute(
                        f"""
                        INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day)
                        SELECT id, NULL, NULL, 'MOVIE_RELEASE', 20600 + (id % 365)
                        FROM media WHERE kind='MOVIE' AND id <= {series_count} + 500
                        """
                    )
                    db.execute(
                        """
                        INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day)
                        SELECT media_id, id, NULL, 'SEASON_PREMIERE', 20600 + (id % 365)
                        FROM seasons WHERE id <= 500
                        """
                    )
                    if dense_events:
                        db.execute(
                            """
                            INSERT INTO release_events (media_id,season_id,episode_id,event_type,event_day)
                            SELECT s.media_id, e.season_id, e.id, 'EPISODE_AIRING', 20600 + (e.id % 365)
                            FROM episodes e JOIN seasons s ON s.id = e.season_id
                            """
                        )
                populate_ms = (time.perf_counter() - t0) * 1000.0
                assert db.execute("PRAGMA foreign_key_check").fetchall() == []
                db.execute("ANALYZE")
                db.execute("VACUUM")
                vacuum_bytes = checkpoint_size(db, path)
                events_count = db.execute("SELECT count(*) FROM release_events").fetchone()[0]
                return {
                    "populate_ms": round(populate_ms, 2),
                    "vacuum_bytes": vacuum_bytes,
                    "release_events_count": events_count,
                    "dbstat": release_event_index_sizes(db),
                }

    before = populate_and_measure(include_v3=False)
    after = populate_and_measure(include_v3=True)
    return {
        "label": label,
        "media": total_media,
        "seasons": total_seasons,
        "episodes": total_episodes,
        "dense_events": dense_events,
        "before_v3": before,
        "after_v3": after,
        "storage_delta_bytes": after["vacuum_bytes"] - before["vacuum_bytes"],
        "storage_delta_pct": round(100.0 * (after["vacuum_bytes"] - before["vacuum_bytes"]) / before["vacuum_bytes"], 2),
        "populate_delta_ms": round(after["populate_ms"] - before["populate_ms"], 2),
    }


def main() -> None:
    v1, v2, v3 = extract_sql_blocks()
    result = {
        "environment": {
            "platform": platform.platform(),
            "machine": platform.machine(),
            "python": platform.python_version(),
            "sqlite_version": sqlite3.sqlite_version,
        },
        "m16_f03_workload": {
            "before_v3": run_m16_f03_workload("v2_media_integrity (before v3)", v1, v2, None, trials=3),
            "after_v3": run_m16_f03_workload("v3_release_event_indexes (after v3)", v1, v2, v3, trials=3),
        },
        "r06_populated_workloads": [
            run_r06_populated_workload(
                "36k episodes (sparse 1,000 events, M1.2 baseline shape)",
                v1, v2, v3,
                series_count=600, movie_count=1400, seasons_per_series=3, episodes_per_season=20,
                dense_events=False,
            ),
            run_r06_populated_workload(
                "36k episodes (dense 37,000 events)",
                v1, v2, v3,
                series_count=600, movie_count=1400, seasons_per_series=3, episodes_per_season=20,
                dense_events=True,
            ),
            run_r06_populated_workload(
                "120k episodes (dense 121,000 events)",
                v1, v2, v3,
                series_count=1000, movie_count=2000, seasons_per_series=4, episodes_per_season=30,
                dense_events=True,
            ),
        ],
    }
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
