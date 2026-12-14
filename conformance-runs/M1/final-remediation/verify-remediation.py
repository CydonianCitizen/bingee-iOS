"""Compare the final native Swift artifacts to the sealed M1 conformance evidence."""

import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
from zipfile import ZipFile


def load_verifier(path):
    spec = importlib.util.spec_from_file_location(path.stem, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def assert_identity(actual, expected):
    data = actual.read_bytes()
    assert data == expected, actual
    print(f"{actual.name}: {len(data)} bytes, SHA-256 {hashlib.sha256(data).hexdigest()}, identical")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("repo", type=Path)
    parser.add_argument("native_output", type=Path)
    parser.add_argument("generated_fixtures", type=Path)
    args = parser.parse_args()
    run = args.repo / "conformance-runs/M1"
    swift = args.native_output
    bootstrap = args.repo / "ios-bootstrap-v2"
    comparator = bootstrap / "backup/expected/compare.py"
    previous = load_verifier(run / "final-verification/verify-m15.py")
    handoff = load_verifier(run / "ios-to-android/harness/verify-artifacts.py")
    origin = previous.read_package("m1-conformance-ios-to-android.zip", "ios-to-android")
    corrected = previous.read_package("m1-conformance-android-to-ios-corrected.zip", "android-to-ios-corrected")
    assert handoff.__file__ and Path(handoff.__file__).read_bytes() == origin["harness/verify-artifacts.py"]

    expected = swift / "expected"
    expected.mkdir(exist_ok=True)
    for name in ("minimal", "full"):
        path = f"expected/ios-origin-{name}-facts.json"
        (swift / path).write_bytes(origin[path])

    with tempfile.TemporaryDirectory(prefix="bingee-m15-remediation-verify-") as directory:
        work = Path(directory)
        handoff.verify(swift, bootstrap, args.generated_fixtures, work)
        for profile in ("minimal", "full"):
            for name in (f"CONF-A/conf-a-{profile}-ios-reexport.json",
                         f"CONF-B/ios-origin-{profile}-v3.json",
                         f"CONF-C/conf-c-android-origin-{profile}-after-ios.json"):
                assert_identity(swift / name, origin[name])
            android = corrected[f"CONF-D/conf-d-ios-origin-{profile}-after-android.json"]
            output = swift / f"CONF-D/conf-d-{profile}-after-swift.json"
            assert_identity(output, android)
            assert_identity(output, origin[f"CONF-B/ios-origin-{profile}-v3.json"])
            expected_facts = json.loads(origin[f"expected/ios-origin-{profile}-facts.json"])["portableFacts"]
            received = handoff.read(swift / f"CONF-D/conf-d-{profile}-swift-sqlite.json")
            assert received["first"] == received["reopened"], profile
            assert received["keychainStatus"] == "verified", profile
            assert received["inputSHA256"] == received["outputSHA256"] == previous.sha(android), profile
            for stage, coordinates in {"first": (2, 2), "reopened": (2, 2), "repeated": (4, 3)}.items():
                db = received[stage]
                assert (db["restoreGeneration"], db["restoreRevision"]) == coordinates, stage
                handoff.verify_sqlite(db, expected_facts, f"CONF-D/{profile}/{stage}")
            sealed_return = work / f"android-{profile}.json"
            sealed_return.write_bytes(android)
            handoff.compare(comparator, sealed_return, output)

        cutoff_case = "CONF-E/ios-export-generated-future-date-at-cutoff.json"
        for name, sealed in sorted(origin.items()):
            if name.startswith("CONF-E/ios-export-"):
                current = swift / name
                if name == cutoff_case:
                    # The prior fixture export used midnight, the final test uses the exact legal cutoff.
                    previous_output = work / "historical-cutoff-envelope.json"
                    previous_output.write_bytes(sealed)
                    handoff.compare(comparator, previous_output, current)
                    assert handoff.read(current)["exportedAt"] == "2026-06-02T10:00:00Z"
                    assert_identity(current, sealed.replace(
                        b'"exportedAt":"2026-06-02T00:00:00Z"',
                        b'"exportedAt":"2026-06-02T10:00:00Z"', 1
                    ))
                else:
                    assert_identity(current, sealed)
                stem = current.stem.removeprefix("ios-export-").removeprefix("generated-")
                candidates = [f"CONF-E/e-{stem}-after-android.json", f"CONF-E/e-input-{stem}-after-android.json"]
                [counterpart] = [candidate for candidate in candidates if candidate in corrected]
                android_export = work / Path(counterpart).name
                android_export.write_bytes(corrected[counterpart])
                handoff.compare(comparator, android_export, current)

    records = handoff.read(swift / "CONF-E/conf-e-ios-database-verification.json")
    assert len(records) == 20 and all(record["reopenVerified"] for record in records)
    assert sum(record["importOnly"] for record in records) == 4
    invalid_outcomes = swift / "CONF-F/conf-f-ios-rejected-corpus-zero-mutation.json"
    assert_identity(invalid_outcomes, origin["CONF-F/conf-f-ios-rejected-corpus-zero-mutation.json"])
    rejected = handoff.read(invalid_outcomes)
    assert len(rejected) == 21 and all(row["zeroDatabaseMutationVerified"] for row in rejected)

    coherent = "swift-coherent-clock.json"
    assert_identity(swift / "civil-date" / coherent,
                    corrected["CONF-E/e-future-date-at-cutoff-clocks-coherent-clock.json"])
    assert not (swift / "civil-date/swift-clock-rollback.json").exists()
    canonical = swift / "parser-differential/swift-canonical-long-integral-control.json"
    assert previous.sha(canonical.read_bytes()) == "658142804962da39a7a5d1c27ccdea184f3f0b651540ce2a8ff2c6db933e8f77"
    print("Verified 20 Swift CONF-E database cases, 21 CONF-F zero-mutation cases, the safe retry, and canonical numeric bytes.")


if __name__ == "__main__":
    main()
