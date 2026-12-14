#!/usr/bin/env python3
"""Verify the sealed packages, reconstruct the candidate tree, and check the Swift return."""

import argparse
from collections import Counter
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[3]
RUN = ROOT / "conformance-runs/M1"
BOOTSTRAP = ROOT / "ios-bootstrap-v2"
TEST_FIXTURES = ROOT / "BingeeTests/Conformance/Fixtures/M15"
PARENT = "f204d8ec23f43b10d6500093676f83369b8bcaf2"
CANDIDATE = "777a85099d909a8534f62523cfab3869019aa04b"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def checksums(text):
    rows = [line.split(maxsplit=1) for line in text.splitlines()]
    result = {name: digest for digest, name in rows}
    assert len(result) == len(rows)
    return result


def read_package(name, prefix):
    archive = RUN / name
    expected = checksums((RUN / (name + ".sha256")).read_text())
    assert expected == {name: sha(archive.read_bytes())}, name
    with ZipFile(archive) as sealed:
        assert sealed.testzip() is None
        files = [entry for entry in sealed.infolist() if not entry.is_dir()]
        assert all(entry.filename.startswith(prefix + "/") for entry in files)
        paths = {entry.filename.removeprefix(prefix + "/"): sealed.read(entry) for entry in files}
        assert len(paths) == len(files)
    manifest_bytes = paths.pop("MANIFEST.json")
    manifest = json.loads(manifest_bytes)["files"]
    sums = checksums(paths.pop("SHA256SUMS").decode())
    assert sums.pop("MANIFEST.json") == sha(manifest_bytes)
    assert len(manifest) == len(paths) == len(sums)
    assert {row["path"] for row in manifest} == set(paths) == set(sums)
    for row in manifest:
        name_in_zip = row["path"]
        contents = paths[name_in_zip]
        assert row["bytes"] == len(contents) and row["sha256"] == sums[name_in_zip] == sha(contents), name_in_zip
    print(f"{name}: {expected[name]}, {len(paths)} individual payload hashes match")
    return paths


def verify_git_tree(android, patch, source_sums, changed_paths, work):
    def git(*args, **kwargs):
        return subprocess.check_output(["git", *args], **kwargs).strip()

    objects = git("-C", android, "rev-parse", "--path-format=absolute", "--git-path", "objects").decode()
    git("init", "--quiet", work)
    env = dict(os.environ, GIT_ALTERNATE_OBJECT_DIRECTORIES=objects)

    def scratch_git(*args):
        return git("-C", work, *args, env=env)

    patch_path = work / "reference.patch"
    patch_path.write_bytes(patch)
    assert scratch_git("cat-file", "-t", PARENT) == b"commit"
    scratch_git("read-tree", PARENT)
    scratch_git("apply", "--cached", "--check", patch_path)
    scratch_git("apply", "--cached", patch_path)
    tree = scratch_git("write-tree").decode()
    assert tree == CANDIDATE and scratch_git("cat-file", "-t", tree) == b"tree"
    assert scratch_git("diff", "--cached", "--name-only", PARENT).splitlines() == changed_paths.splitlines()

    # The source manifest measures Windows archive bytes after Git's checkout conversion.
    expected = checksums(source_sums.decode())
    archived = subprocess.check_output(
        ["git", "-C", work, "-c", "core.autocrlf=true", "archive", "--format=zip", tree], env=env,
    )
    with ZipFile(io.BytesIO(archived)) as snapshot:
        names = {path for path in snapshot.namelist() if not path.endswith("/")}
        assert names == set(expected), names ^ set(expected)
        for name in sorted(names):
            assert sha(snapshot.read(name)) == expected[name], name
    print(f"Git tree {tree}, parent commit {PARENT}: all {len(expected)} archived source hashes match")


def verify_lint(baseline, candidate):
    def inventory(path):
        findings = Counter()
        for item in ET.parse(path).getroot().findall("issue"):
            locations = []
            for loc in item.findall("location"):
                name = loc.attrib["file"].replace("\\", "/")
                if "/src/" in name and name.startswith(("C:/", "c:/")):
                    name = name.split("/src/", 1)[1]
                locations.append((name, loc.get("line"), loc.get("column")))
            findings[(item.get("id"), item.get("severity"), item.get("message"), tuple(locations))] += 1
        return findings

    old, new = inventory(baseline), inventory(candidate)
    assert set(key[1] for key in old | new) == {"Warning"}
    assert new == old and sum(new.values()) == 28, (new - old, old - new)
    for rule, severity, msg, locations in sorted(new):
        for _ in range(new[(rule, severity, msg, locations)]):
            print(f"pre-existing\t{rule}\t{locations}\t{msg}")
    print("Android lint: 28 matched by rule, severity, message and normalized location; 0 new; 0 removed")


def verify_swift_return(origin, corrected, swift_output, work):
    harness_path = RUN / "ios-to-android/harness/verify-artifacts.py"
    assert harness_path.read_bytes() == origin["harness/verify-artifacts.py"]
    spec = importlib.util.spec_from_file_location("ios_verify_artifacts", harness_path)
    harness = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(harness)
    comparator = BOOTSTRAP / "backup/expected/compare.py"
    for profile in ("minimal", "full"):
        expected = json.loads(origin[f"expected/ios-origin-{profile}-facts.json"])["portableFacts"]
        android_name = f"conf-d-ios-origin-{profile}-after-android.json"
        evidence = json.loads((swift_output / f"CONF-D/conf-d-{profile}-swift-sqlite.json").read_bytes())
        assert evidence["first"] == evidence["reopened"], profile
        print(f"CONF-D/{profile}: Keychain {evidence['keychainStatus']}")
        for stage, coordinates in {"first": (2, 2), "reopened": (2, 2), "repeated": (4, 3)}.items():
            db = evidence[stage]
            assert (db["restoreGeneration"], db["restoreRevision"]) == coordinates, stage
            harness.verify_sqlite(db, expected, f"CONF-D/{profile}/{stage}")
        actual = swift_output / f"CONF-D/conf-d-{profile}-after-swift.json"
        swift_bytes = actual.read_bytes()
        assert evidence["outputSHA256"] == sha(swift_bytes)
        for label, comparand in {
            "ios-origin": origin[f"CONF-B/ios-origin-{profile}-v3.json"],
            "android-return": corrected[f"CONF-D/{android_name}"],
            "independent-expected": json.dumps({"formatId": "bingee-backup", "schemaVersion": 3,
                                               "exportedAt": "2026-06-02T00:00:00Z",
                                               "data": expected}, ensure_ascii=False).encode(),
        }.items():
            path = work / f"{profile}-{label}.json"
            path.write_bytes(comparand)
            print(f"{profile}/{label}: SHA-256 {sha(comparand)}, byte_equal={swift_bytes == comparand}", flush=True)
            if label != "independent-expected":
                assert swift_bytes == comparand
            harness.compare(comparator, path, actual)
        assert evidence["inputSHA256"] == sha(corrected[f"CONF-D/{android_name}"])

    civil = swift_output / "civil-date"
    coherent = civil / "swift-coherent-clock.json"
    rollback = civil / "swift-clock-rollback.json"
    for actual, label in ((coherent, "coherent"), (rollback, "original")):
        expected = corrected[f"CONF-E/e-future-date-at-cutoff-clocks-{label}-clock.json"]
        assert actual.read_bytes() == expected
        print(f"{actual.name}: SHA-256 {sha(expected)}, byte-identical to corrected Android")
    harness.compare(comparator, coherent, rollback)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--android-git", type=Path)
    parser.add_argument("--lint", type=Path, nargs=2, metavar=("PINNED_XML", "CORRECTED_XML"))
    parser.add_argument("--swift-output", type=Path)
    args = parser.parse_args()
    origin = read_package("m1-conformance-ios-to-android.zip", "ios-to-android")
    historical = read_package("m1-conformance-android-to-ios.zip", "android-to-ios")
    corrected = read_package("m1-conformance-android-to-ios-corrected.zip", "android-to-ios-corrected")
    for suffix in ("zip", "zip.sha256"):
        name = f"m1-conformance-android-to-ios.{suffix}"
        assert corrected[f"original/{name}"] == (RUN / name).read_bytes(), name
    for route in ("conf-b-full-blocked.txt", "conf-d-ios-origin-full-blocked.txt"):
        folder = "CONF-B" if route.startswith("conf-b") else "CONF-D"
        assert corrected[f"verification/pinned-reproduced-{route}"] == historical[f"{folder}/{route}"]
    print("Nested historical archive and both reproduced failure traces match the preserved originals")
    fixture_map = {
        **{Path(name).name: data for name, data in corrected.items()
           if (name.startswith("CONF-D/") and name.endswith("-after-android.json"))
           or name.endswith(("-coherent-clock.json", "-original-clock.json"))},
        "control-numeric-token-1024-exact.json": origin[
            "parser-differential/controls/control-numeric-token-1024-exact.json"
        ],
    }
    assert len(fixture_map) == 5
    for filename, data in fixture_map.items():
        assert (TEST_FIXTURES / filename).read_bytes() == data
    print("Five Swift test fixtures match sealed archive bytes")
    patch = corrected["source/reference.patch"]
    source_sums = corrected["source/SOURCE_SHA256SUMS"]
    reference = corrected["source/proposed-reference.txt"].decode()
    for digest in (CANDIDATE, PARENT, sha(patch), sha(source_sums)):
        assert digest in reference
    print(f"Patch SHA-256 {sha(patch)}; source manifest SHA-256 {sha(source_sums)}")
    with tempfile.TemporaryDirectory(prefix="bingee-m15-verify-") as directory:
        work = Path(directory)
        if args.android_git:
            verify_git_tree(args.android_git, patch, source_sums, corrected["source/changed-source-paths.txt"], work)
        if args.lint:
            verify_lint(*args.lint)
        if args.swift_output:
            verify_swift_return(origin, corrected, args.swift_output, work)


if __name__ == "__main__":
    main()
