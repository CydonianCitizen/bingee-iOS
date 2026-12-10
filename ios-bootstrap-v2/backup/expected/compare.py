"""Compare portable canonical facts in two backups, independently of Android/Swift DTOs."""
import argparse
from decimal import Decimal
import difflib
import json
from pathlib import Path
import re
import sys

INSTANT = re.compile(r"([+-]?\d{4,})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(?:\.(\d{1,9}))?Z")
CLOCK_KEYS = {"favoriteAddedAt", "addedAt", "watchedAt", "completedAt", "ratedAt", "updatedAt"}
MODE_KEYS = ("watchedMovies", "watchedTvSeries", "watchLaterMovies", "watchLaterTvSeries",
             "favoritesMovies", "favoritesTvSeries")

def unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate object member: {key}")
        result[key] = value
    return result

def reject_constant(token):
    raise ValueError(f"non-JSON number: {token}")

def key(ref):
    return ref["source"], ref["externalId"]

def instant(value):
    match = INSTANT.fullmatch(value)
    if match is None:
        raise ValueError(f"expected canonical UTC instant: {value}")
    year, month, day, hour, minute, second = map(int, match.groups()[:6])
    shifted_year = year - (month <= 2)
    era, year_of_era = divmod(shifted_year, 400)
    shifted_month = month + (-3 if month > 2 else 9)
    day_in_era = (365 * year_of_era + year_of_era // 4 - year_of_era // 100
                  + (153 * shifted_month + 2) // 5 + day - 1)
    seconds = (era * 146097 + day_in_era - 719468) * 86400 + hour * 3600 + minute * 60 + second
    nanos = int((match[7] or "").ljust(9, "0"))
    return [seconds, nanos]

def normalize(value, field=""):
    if isinstance(value, dict):
        return {k: normalize(v, k) for k, v in value.items()}
    if isinstance(value, list):
        return [normalize(v) for v in value]
    if value is not None and field in CLOCK_KEYS:
        return instant(value)
    if isinstance(value, Decimal):
        if value != value.to_integral_value():
            raise ValueError(f"nonintegral wire number: {value}")
        return int(value)
    return value

def projection(path):
    doc = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique,
                     parse_float=Decimal, parse_constant=reject_constant)
    if doc["formatId"] != "bingee-backup" or doc["schemaVersion"] not in (1, 2, 3):
        raise ValueError("unsupported backup")
    data = doc["data"]
    for field in ("seriesProgress", "abandonedSeries"):
        data.setdefault(field, [])
    if doc["schemaVersion"] < 3:
        data["preferences"].update(theme="SYSTEM_DEFAULT", language="ENGLISH",
                                   hideEpisodeSpoilers=False,
                                   profileDisplayModes=dict.fromkeys(MODE_KEYS, "LIST"))
    aliases = {}
    for title in data["media"]:
        title.setdefault("isFavorite", False)
        title.setdefault("genres", [])
        for field in ("originalTitle", "overview", "posterUrl", "releaseDate", "favoriteAddedAt", "runtimeMinutes"):
            title.setdefault(field, None)
        for genre in title["genres"]:
            genre.setdefault("source", None)
            genre.setdefault("genreId", None)
        title["externalRefs"].sort(key=key)
        primary = title["externalRefs"][0]
        if title["primaryRef"] not in title["externalRefs"]:
            raise ValueError("primary reference missing from aliases")
        title["primaryRef"] = primary
        for ref in title["externalRefs"]:
            k = (*key(ref), title["mediaType"])
            if k in aliases:
                raise ValueError(f"duplicate qualified alias: {k}")
            aliases[k] = primary
    for group, media_type in {
        "seasons": "SERIES", "library": None, "ratings": None, "movieProgress": "MOVIE",
        "seriesProgress": "SERIES", "abandonedSeries": "SERIES"
    }.items():
        for row in data[group]:
            ref = key(row["mediaRef"])
            selected = media_type or row.get("mediaType")
            if selected is None:
                candidates = [k[2] for k in aliases if k[:2] == ref]
                if len(candidates) != 1:
                    raise ValueError(f"ambiguous or missing media type: {ref}")
                selected = candidates[0]
            row["mediaRef"] = aliases[(*ref, selected)]
            if media_type is None:
                row["mediaType"] = selected
    for group, fields in {
        "seasons": ("name", "overview", "posterUrl", "airDate"),
        "episodes": ("overview", "airDate", "runtimeMinutes", "stillUrl"),
        "movieProgress": ("watchedDate",), "seriesProgress": ("watchedDate",),
    }.items():
        for row in data[group]:
            for field in fields:
                row.setdefault(field, None)
            if group == "seasons":
                row.setdefault("isKnownEmpty", False)
    data = normalize(data)
    for group, records in data.items():
        if isinstance(records, list):
            records.sort(key=lambda row: json.dumps(row, sort_keys=True, ensure_ascii=True))
    return json.dumps(data, sort_keys=True, ensure_ascii=True, indent=2).splitlines(keepends=True)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    args = parser.parse_args()
    before = projection(args.before)
    after = projection(args.after)
    if before != after:
        sys.stdout.writelines(difflib.unified_diff(before, after, "before", "after"))
        return 1
    print("Portable facts match.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
