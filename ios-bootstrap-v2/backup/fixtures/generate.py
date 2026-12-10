"""Build additional synthetic backup cases from packaged seeds."""
import argparse
import copy
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
LIMIT = 52_428_800
SMALL = (
    "numeric-id-max", "numeric-id-overflow", "numeric-exact", "numeric-fraction",
    "int32-max", "int32-overflow", "genre-id-max", "genre-id-schema-overflow",
    "genre-omitted-null-pair", "leading-zero", "leading-zero-collision",
    "alias-resolved-rating-collision", "unsupported-artwork", "series-runtime",
    "future-date-at-cutoff", "future-date-before-cutoff", "unicode-precision",
    "duplicate-member", "invalid-utf8",
)
BOUNDARY = (
    "bytes-at-limit", "bytes-over-limit", "episodes-at-limit", "episodes-over-limit",
    "progress-at-limit", "progress-over-limit", "legacy-over-v3",
)

def encode(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode("utf-8")

def ref(id_value):
    return {"source": "TMDB", "externalId": str(id_value)}

def case_bytes(name):
    minimal = json.loads((HERE / "valid-v3-empty.json").read_bytes())
    full = json.loads((HERE / "valid-v3-parity.json").read_bytes())
    data = full["data"]
    if name.startswith("bytes"):
        payload = encode(minimal)
        return payload + b" " * (LIMIT - len(payload) + (name == "bytes-over-limit"))
    if name.startswith(("episodes-", "progress-")) or name == "legacy-over-v3":
        # Distinct episode references under season 11. Each is watched in progress cases.
        total = 100_001 if name.endswith("over-limit") or name == "legacy-over-v3" else 100_000
        episode = {"seasonRef": ref(11), "episodeNumber": 1, "title": "Synthetic",
                   "externalRef": ref(1)}
        episode_count = 100_000 if name.startswith("progress") else total
        data["episodes"] = [dict(episode, externalRef=ref(i), episodeNumber=i)
                            for i in range(1, episode_count + 1)]
        data["episodeProgress"] = ([{"episodeRef": ref(i), "watchedAt": "2026-06-01T12:00:00Z"}
                                   for i in range(1, total + 1)] if name.startswith("progress") else [])
        if name == "legacy-over-v3":
            full["schemaVersion"] = 2
        return encode(full)
    if name == "invalid-utf8":
        return encode(minimal) + b"\xff"
    if name == "duplicate-member":
        return encode(minimal).replace(b'"schemaVersion":3', b'"schemaVersion":4,"schemaVersion":3', 1)
    if name in ("numeric-exact", "numeric-fraction"):
        payload = encode(full)
        return payload.replace(b'"rating":9', b'"rating":9e0' if name == "numeric-exact" else b'"rating":9.5', 1)
    if name in ("numeric-id-max", "numeric-id-overflow"):
        ident = "9223372036854775807" if name.endswith("max") else "9223372036854775808"
        return encode(full).replace(b'"1399"', encode(ident))
    if name in ("int32-max", "int32-overflow"):
        data["media"][0]["runtimeMinutes"] = 2_147_483_647 + (name == "int32-overflow")
    elif name in ("genre-id-max", "genre-id-schema-overflow"):
        data["media"][0]["genres"][0]["genreId"] = (
            9_223_372_036_854_775_807 if name == "genre-id-max" else 9_223_372_036_854_776_000
        )
    elif name == "genre-omitted-null-pair":
        del data["media"][0]["genres"][1]["source"]
        del data["media"][0]["genres"][1]["genreId"]
    elif name == "leading-zero":
        data["movieProgress"][0]["mediaRef"] = ref("001399")
    elif name == "leading-zero-collision":
        data["media"][0]["externalRefs"].append(ref("001399"))
    elif name == "alias-resolved-rating-collision":
        alias = ref(9991399)
        data["media"][0]["externalRefs"].append(alias)
        duplicate = copy.deepcopy(data["ratings"][0])
        duplicate["mediaRef"] = alias
        data["ratings"].append(duplicate)
    elif name == "unsupported-artwork":
        data["media"][0]["posterUrl"] = "https://artwork.invalid/poster.jpg"
    elif name == "series-runtime":
        data["media"][1]["runtimeMinutes"] = 43
    elif name.startswith("future-date"):
        data["movieProgress"][0]["watchedDate"] = "2026-06-03"
        full["exportedAt"] = ("2026-06-02T10:00:00Z" if name == "future-date-at-cutoff"
                              else "2026-06-02T09:59:59.999999999Z")
    elif name == "unicode-precision":
        data["media"][0]["title"] = "e\u0301 é 東京 🎬"
        data["episodeProgress"][0]["watchedAt"] = "1969-12-31T23:59:59.999999999Z"
    else:
        raise ValueError(f"unknown case: {name}")
    return encode(full)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--boundary", action="store_true", help="also emit large byte/record cases")
    args = parser.parse_args()
    args.destination.mkdir(parents=True, exist_ok=True)
    for name in SMALL + (BOUNDARY if args.boundary else ()):
        (args.destination / f"{name}.json").write_bytes(case_bytes(name))

if __name__ == "__main__":
    main()
