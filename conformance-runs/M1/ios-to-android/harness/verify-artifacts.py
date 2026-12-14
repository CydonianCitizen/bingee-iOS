"""Verify wire artifacts and direct SQLite facts against independent inputs."""
import argparse
from datetime import date
from decimal import Decimal
import hashlib
import json
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile


def read(path):
    return json.loads(path.read_bytes())


def check(actual, expected, label):
    if actual != expected:
        raise ValueError(f"{label}: expected {expected!r}, got {actual!r}")


def civil(value):
    if value is None:
        return None
    year, month, day = map(int, value.rsplit("-", 2))
    cycles, year = divmod(year - 2000, 400)
    return (date(year + 2000, month, day) - date(1970, 1, 1)).days + cycles * 146097


def timestamp(value):
    if value is None:
        return (None, None)
    day, time = value.removesuffix("Z").split("T")
    hhmmss, _, fraction = time.partition(".")
    hour, minute, second = map(int, hhmmss.split(":"))
    return (civil(day) * 86400 + hour * 3600 + minute * 60 + second,
            int(fraction.ljust(9, "0")))


def identity(ref):
    return ref["source"], int(ref["externalId"])


def fields(row, *names):
    return tuple(row.get(name) for name in names)


def verify_sqlite(db, data, label, source=False, with_cache=False, source_season_counts=None):
    check(db["foreignKeyCheckEmpty"] and db["integrityCheckOK"], True, label)
    check(db["retainedMediaCount"], 0, label + "/retained")
    check(db["foundationShellCount"], 0, label + "/foundation")
    check(db["seasonCacheStateCount"], int(with_cache), label + "/freshness")

    aliases = {(row["kind"], row["source"], row["externalID"]): row["mediaLocalID"]
               for row in db["aliasRows"]}
    media_rows = {row["localID"]: row for row in db["mediaRows"]}
    season_rows = {(row["source"], row["externalID"]): row for row in db["seasonRows"]}
    episode_rows = {(row["source"], row["externalID"]): row for row in db["episodeRows"]}
    expected_aliases = set()

    def media_id(kind, ref):
        return aliases[(kind, *identity(ref))]

    def count(rows, expected_count):
        check(len(db[rows]), expected_count, label + "/" + rows)

    expected_favorites = set()
    for media in data["media"]:
        kind = media["mediaType"]
        local_id = media_id(kind, media["primaryRef"])
        row = media_rows[local_id]
        location = f"{label}/media/{kind}/{media['primaryRef']['externalId']}"
        check(fields(row, "kind", "titleText", "originalTitleText", "overviewText", "posterURLText",
                     "releaseDay", "runtimeMinutes"),
              (kind, *fields(media, "title", "originalTitle", "overview", "posterUrl"),
               civil(media.get("releaseDate")), media.get("runtimeMinutes")), location)
        for ref in media["externalRefs"]:
            expected_aliases.add((kind, *identity(ref)))
            check(media_id(kind, ref), local_id, location + "/alias-owner")
        genres = [fields(g, "position", "nameText", "source", "genreID", "genreIDSQLiteType")
                  for g in db["genreRows"] if g["mediaLocalID"] == local_id]
        expected_genres = [
            (i, *fields(g, "name", "source", "genreId"), "null" if g.get("genreId") is None else "integer")
            for i, g in enumerate(media.get("genres", []))
        ]
        check(genres, expected_genres, location + "/genres")
        if media.get("isFavorite"):
            expected_favorites.add((local_id, *timestamp(media.get("favoriteAddedAt"))))

    source_season_counts = source_season_counts or {}
    expected_seasons = {identity(row["externalRef"]) for row in data["seasons"]}
    if with_cache:
        expected_aliases.add(("SERIES", "TMDB", 999999))
        expected_seasons.add(("TMDB", 9999991))
        cache = season_rows[("TMDB", 9999991)]
        check(cache["mediaLocalID"], aliases[("SERIES", "TMDB", 999999)], label + "/cache")
        check(cache["storedEpisodeCount"], 0, label + "/cacheEpisodes")

    count("mediaRows", len(data["media"]) + int(with_cache))
    count("aliasRows", len(expected_aliases))
    count("genreRows", sum(len(row.get("genres", [])) for row in data["media"]))
    check(aliases.keys(), expected_aliases, label + "/all-aliases")
    check(season_rows.keys(), expected_seasons, label + "/all-seasons")
    for season in data["seasons"]:
        key = identity(season["externalRef"])
        row = season_rows[key]
        declared_count = source_season_counts.get(str(key[1]), season["episodeCount"])
        check(fields(row, "mediaLocalID", "position", "declaredCount", "nameText", "overviewText",
                     "posterURLText", "airDay", "isKnownEmpty", "storedEpisodeCount"),
              (media_id("SERIES", season["mediaRef"]), season["seasonNumber"], declared_count,
               *fields(season, "name", "overview", "posterUrl"), civil(season.get("airDate")), season.get("isKnownEmpty", False),
               sum(identity(e["seasonRef"]) == key for e in data["episodes"])), f"{label}/season/{key}")

    check(episode_rows.keys(), {identity(row["externalRef"]) for row in data["episodes"]}, label + "/all-episodes")
    for episode in data["episodes"]:
        key = identity(episode["externalRef"])
        row = episode_rows[key]
        check(fields(row, "seasonLocalID", "position", "titleText", "overviewText", "airDay",
                     "runtimeMinutes", "stillURLText"),
              (season_rows[identity(episode["seasonRef"])]["localID"], *fields(episode, "episodeNumber",
               "title", "overview"), civil(episode.get("airDate")),
               *fields(episode, "runtimeMinutes", "stillUrl")), f"{label}/episode/{key}")

    values = [
        ("favoriteRows", ("mediaLocalID", "addedS", "addedNS"), expected_favorites),
        ("libraryRows", ("mediaLocalID", "addedS", "addedNS"),
         {(media_id(r["mediaType"], r["mediaRef"]), *timestamp(r["addedAt"])) for r in data["library"]}),
        ("ratingRows", ("mediaLocalID", "value", "ratedS", "ratedNS", "updatedS", "updatedNS"),
         {(media_id(r["mediaType"], r["mediaRef"]), r["rating"], *timestamp(r["ratedAt"]),
           *timestamp(r["updatedAt"])) for r in data["ratings"]}),
        ("movieViewingRows", ("mediaLocalID", "watchedS", "watchedNS", "watchedDay"),
         {(media_id("MOVIE", r["mediaRef"]), *timestamp(r["watchedAt"]), civil(r.get("watchedDate")))
          for r in data["movieProgress"]}),
        ("seriesCompletionRows", ("mediaLocalID", "completedS", "completedNS", "watchedDay"),
         {(media_id("SERIES", r["mediaRef"]), *timestamp(r["completedAt"]), civil(r.get("watchedDate")))
          for r in data["seriesProgress"]}),
        ("episodeViewingRowsChronological", ("episodeLocalID", "watchedS", "watchedNS"),
         {(episode_rows[identity(r["episodeRef"])]["localID"], *timestamp(r["watchedAt"]))
          for r in data["episodeProgress"]}),
    ]
    for table, names, expected in values:
        count(table, len(expected))
        check({fields(row, *names) for row in db[table]}, expected, label + "/" + table)
    abandoned = {media_id("SERIES", r["mediaRef"]) for r in data["abandonedSeries"]}
    check({int(i) for i in db["abandonedSeriesExternalIDs"]},
          {i for (kind, _, i), local_id in aliases.items() if kind == "SERIES" and local_id in abandoned},
          label + "/abandonment")

    prefs = data["preferences"]
    modes = prefs["profileDisplayModes"]
    check(fields(db["preferences"], "theme", "language", "hideSpoilers", "leadDays", "notifyMovies",
                 "notifySeasons", "notifyEpisodes", "watchedMovies", "watchedSeries", "watchLaterMovies",
                 "watchLaterSeries", "favoriteMovies", "favoriteSeries"),
          (*fields(prefs, "theme", "language", "hideEpisodeSpoilers", "notificationLeadDays",
                   "notifyMovieReleases", "notifySeasonPremieres", "notifyEpisodeAirings"),
           *fields(modes, "watchedMovies", "watchedTvSeries", "watchLaterMovies", "watchLaterTvSeries",
                   "favoritesMovies", "favoritesTvSeries")), label + "/preferences")
    events = []
    if not source:
        events.extend(("MOVIE_RELEASE", civil(r["releaseDate"]), media_id("MOVIE", r["primaryRef"]), None, None)
                      for r in data["media"] if r["mediaType"] == "MOVIE" and r.get("releaseDate"))
        events.extend(("SEASON_PREMIERE", civil(r["airDate"]), media_id("SERIES", r["mediaRef"]),
                       season_rows[identity(r["externalRef"])]["localID"], None)
                      for r in data["seasons"] if r.get("airDate"))
        for episode in data["episodes"]:
            if episode.get("airDate"):
                season = season_rows[identity(episode["seasonRef"])]
                events.append(("EPISODE_AIRING", civil(episode["airDate"]), season["mediaLocalID"],
                               season["localID"], episode_rows[identity(episode["externalRef"])]["localID"]))
    count("releaseEventRows", len(events))
    check({fields(r, "eventType", "eventDay", "mediaLocalID", "seasonLocalID", "episodeLocalID")
           for r in db["releaseEventRows"]}, set(events), label + "/derived-release-events")
    print(f"{label}: direct SQLite portable facts, parent links, integrity, technical state and M1 release events match.")


def compare(comparator, before, after, expected_exit=0):
    command = [sys.executable, str(comparator), str(before), str(after)]
    print(shlex.join(command), flush=True)
    completed = subprocess.run(command, check=False)
    print(f"exit {completed.returncode}", flush=True)
    check(completed.returncode, expected_exit, after.name)


def verify(root, bootstrap, generated, scratch):
    comparator = bootstrap / "backup/expected/compare.py"
    refs = bootstrap / "backup/reference"
    fixtures = bootstrap / "backup/fixtures"
    for profile in ("minimal", "full"):
        reference = refs / f"android-reference-{profile}-v3.json"
        ca = root / "CONF-A"
        cc = root / "CONF-C"
        for output in (ca / f"conf-a-{profile}-ios-reexport.json",
                       cc / f"conf-c-android-origin-{profile}-after-ios.json"):
            compare(comparator, reference, output)
            check(output.read_bytes(), reference.read_bytes(), output.name + "/byte-identity")
        data = read(reference)["data"]
        ca_rows = read(ca / f"conf-a-{profile}-ios-verification.json")
        for stage in ("inspectionAfterFirstRestore", "inspectionAfterRepeatRestore"):
            verify_sqlite(ca_rows[stage], data, f"CONF-A/{profile}/{stage}")
        cc_rows = read(cc / f"conf-c-{profile}-ios-assertions.json")
        verify_sqlite(cc_rows["sourceDatabaseInspection"], data, f"CONF-C/{profile}")

        expected_doc = read(root / "expected" / f"ios-origin-{profile}-facts.json")
        expected = expected_doc["portableFacts"]
        envelope = {"formatId": "bingee-backup", "schemaVersion": 3,
                    "exportedAt": "2026-06-02T00:00:00Z", "data": expected}
        envelope_path = scratch / f"expected-{profile}-comparison-envelope.json"
        envelope_path.write_text(json.dumps(envelope, ensure_ascii=False), encoding="utf-8")
        cb = root / "CONF-B"
        output = cb / f"ios-origin-{profile}-v3.json"
        check(fields(read(output), "formatId", "schemaVersion", "exportedAt"),
              fields(envelope, "formatId", "schemaVersion", "exportedAt"), output.name + "/framing")
        compare(comparator, envelope_path, output)
        source_rows = read(cb / f"ios-origin-{profile}-source-assertions.json")
        check(source_rows["sha256"], hashlib.sha256(output.read_bytes()).hexdigest(), output.name)
        verify_sqlite(source_rows["sourceDatabaseInspection"], expected, f"iOS-origin/{profile}/source",
                      source=True, with_cache=(profile == "full"),
                      source_season_counts=expected_doc.get("sourceSeasonDeclaredCounts"))
        verify_sqlite(source_rows["restoredDatabaseInspection"], expected, f"iOS-origin/{profile}/local-receive")

    ce = root / "CONF-E"
    pairs = {
        f"ios-export-{name}.json": fixtures / f"{name}.json"
        for name in ("valid-minimal", "valid-full", "valid-v2-parity")
    }
    for name in ("v1-with-extensions", "v2-without-extensions", "v2-with-ignored-v3-prefs"):
        pairs[f"ios-export-{name}.json"] = ce / f"input-{name}.json"
    offset = ce / "input-v1-offset-instant.json"
    canonical = ce / "input-v1-with-extensions.json"
    check(offset.read_bytes().replace(b"2026-06-01T12:00:00.123+02:00", b"2026-06-01T10:00:00.123Z"),
          canonical.read_bytes(), "CONF-E/offset-only equivalent")
    pairs["ios-export-v1-offset-instant.json"] = canonical
    for case in ("leading-zero", "unsupported-artwork"):
        output = ce / f"ios-export-generated-{case}.json"
        compare(comparator, generated / f"{case}.json", output, expected_exit=1)
        pairs[output.name] = fixtures / "valid-v3-parity.json"
    for case in ("numeric-exact", "genre-omitted-null-pair", "future-date-at-cutoff",
                 "unicode-precision", "genre-id-max", "numeric-id-max", "int32-max"):
        pairs[f"ios-export-generated-{case}.json"] = generated / f"{case}.json"
    for output, original in pairs.items():
        compare(comparator, original, ce / output)

    diff = root / "parser-differential"
    records = read(diff / "vectors.json")
    check(len(records), 12, "differential vectors and controls")
    for row in records:
        raw = (diff / row["file"]).read_bytes()
        check((len(raw), hashlib.sha256(raw).hexdigest()), fields(row, "byteCount", "sha256"), row["file"])
    control = read(diff / "controls/control-ordinary-minimal-v3.json")
    for row in records:
        name = row["file"]
        if name.startswith(("diff-depth-", "diff-unknown-")):
            document = read(diff / name)
            extra_fields = document.keys() - control.keys()
            check(bool(extra_fields), True, name + "/unknown-field-presence")
            check({key: value for key, value in document.items() if key not in extra_fields},
                  control, name + "/otherwise-valid-document")
    rating_vector = json.loads((diff / "diff-numeric-token-1025-exact.json").read_bytes(), parse_float=Decimal)
    rating_control = json.loads((diff / "controls/control-numeric-token-1024-exact.json").read_bytes(), parse_float=Decimal)
    check(rating_vector, rating_control, "numeric differential and control differ only in exact token length")
    check(rating_vector["data"]["ratings"][0]["rating"], 9, "exact numeric rating")
    print("All vectors and controls match their recorded size and digest. Unknown-field vectors have the ordinary valid remainder.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("handoff", type=Path)
    parser.add_argument("bootstrap", type=Path)
    parser.add_argument("generated_boundary_fixtures", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="bingee-compare-") as work:
        verify(args.handoff, args.bootstrap, args.generated_boundary_fixtures, Path(work))
