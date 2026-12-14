"""Write or verify the exact file inventory of the M1.5a handoff."""
import argparse
import hashlib
import json
from pathlib import Path
import tempfile
import zipfile

EXCLUDED = {"MANIFEST.json", "SHA256SUMS"}
REQUIRED = {
    "README.md", "SOURCE_PROVENANCE.md", "harness/ANDROID.md", "harness/SWIFT.md",
    "CONF-B/ios-origin-minimal-v3.json", "CONF-B/ios-origin-full-v3.json",
    "CONF-C/conf-c-android-origin-minimal-after-ios.json",
    "CONF-C/conf-c-android-origin-full-after-ios.json",
    "CONF-A/conf-a-minimal-ios-verification.json", "CONF-A/conf-a-full-ios-verification.json",
    "CONF-D/README.md", "CONF-E/conf-e-ios-database-verification.json",
    "CONF-F/conf-f-ios-rejected-corpus-zero-mutation.json", "parser-differential/vectors.json",
    "expected/ios-origin-minimal-facts.json", "expected/ios-origin-full-facts.json",
    "verification/SOURCE_SHA256SUMS", "verification/comparisons.log",
    "verification/native-test-summary.json", "harness/run-macos.sh", "harness/verify-artifacts.py",
    "harness/run-compiled-macos.sh", "harness/swift-testing-loader.c", "harness/verify-interruption.py",
    "verification/commands.log", "verification/host-regression.log", "verification/host-targeted.log",
    "CONF-E/README.md", "CONF-F/README.md", "parser-differential/README.md",
}


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


def inventory(root):
    entries = []
    for path in sorted(root.rglob("*")):
        name = path.relative_to(root).as_posix()
        if path.is_symlink():
            raise ValueError(f"Unexpected symlink {name}")
        if path.is_file() and name not in EXCLUDED:
            entries.append({"path": name, "bytes": path.stat().st_size, "sha256": digest(path)})
    missing = REQUIRED - {entry["path"] for entry in entries}
    if missing:
        raise ValueError(f"Missing files: {sorted(missing)}")
    return entries


def checksums(root, entries):
    values = {entry["path"]: entry["sha256"] for entry in entries}
    values["MANIFEST.json"] = digest(root / "MANIFEST.json")
    return "".join(f"{sha256}  {name}\n" for name, sha256 in sorted(values.items()))


def verify(root):
    doc = json.loads((root / "MANIFEST.json").read_bytes())
    entries = inventory(root)
    if doc["files"] != entries:
        recorded = {e["path"]: e for e in doc["files"]}
        actual = {e["path"]: e for e in entries}
        changed = sorted(name for name in recorded.keys() | actual.keys() if recorded.get(name) != actual.get(name))
        raise ValueError(f"Manifest mismatch: {changed}")
    if (root / "SHA256SUMS").read_bytes() != checksums(root, entries).encode("utf-8"):
        raise ValueError("SHA256SUMS mismatch")
    print(f"Verified {len(entries)} payload files, manifest and checksums.")
    return {f"{root.name}/{name}" for name in ({e["path"] for e in entries} | EXCLUDED)}


def build(root, archive_path):
    entries = inventory(root)
    doc = {
        "milestone": "M1.5a",
        "androidRevision": "f204d8ec23f43b10d6500093676f83369b8bcaf2",
        "androidReference": {"version": "1.3.1", "build": 12, "roomSchema": 9, "writer": 3, "readers": [1, 2, 3]},
        "swiftArtifactRuntime": "macOS 26.7.3 x86_64",
        "iosGitHead": (root / "verification/git-head.txt").read_text().strip(),
        "iosSourceManifest": "verification/SOURCE_SHA256SUMS",
        "clock": {"export": "2026-06-02T00:00:00Z", "restore": "2026-06-02T12:00:00Z",
                  "zone": "UTC", "localDate": "2026-06-02", "locale": "en-US"},
        "routes": {"CONF-A": "pass_scoped_m1_with_m14_ios_and_m15a_macos_evidence", "CONF-B": "android_pending",
                   "CONF-C": "ios_intermediate_verified_android_pending",
                   "CONF-D": "android_and_ios_return_pending",
                   "CONF-E": "ios_scoped_android_pending", "CONF-F": "ios_scoped_android_pending",
                   "parserDifferential": "swift_verified_android_pending"},
        "files": entries,
    }
    (root / "MANIFEST.json").write_bytes((json.dumps(doc, indent=2) + "\n").encode())
    (root / "SHA256SUMS").write_bytes(checksums(root, entries).encode())
    filenames = verify(root)
    with zipfile.ZipFile(archive_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for name in sorted(filenames):
            info = zipfile.ZipInfo(name, (2026, 12, 11, 0, 0, 0))
            info.external_attr = 0o100644 << 16
            archive.writestr(info, (root / name.split("/", 1)[1]).read_bytes(),
                             compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    verify_zip(root, archive_path, filenames)
    checksum = f"{digest(archive_path)}  {archive_path.name}\n"
    archive_path.with_name(archive_path.name + ".sha256").write_bytes(checksum.encode("utf-8"))
    print(checksum, end="")


def verify_zip(root, archive_path, filenames):
    with tempfile.TemporaryDirectory(prefix="bingee-verify-archive-") as directory:
        with zipfile.ZipFile(archive_path) as archive:
            members = archive.namelist()
            if len(members) != len(filenames) or set(members) != filenames:
                raise ValueError("Unexpected ZIP paths or duplicate entries")
            archive.extractall(directory)
        extracted = Path(directory) / root.name
        verify(extracted)
        for name in EXCLUDED:
            if (root / name).read_bytes() != (extracted / name).read_bytes():
                raise ValueError(f"Extracted {name} differs from source")
        print("Isolated ZIP extraction verified.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--build-zip", type=Path)
    action.add_argument("--verify-zip", type=Path)
    args = parser.parse_args()
    if args.build_zip:
        build(args.root, args.build_zip)
    else:
        filenames = verify(args.root)
        if args.verify_zip:
            verify_zip(args.root, args.verify_zip, filenames)
            expected = f"{digest(args.verify_zip)}  {args.verify_zip.name}\n"
            checksum = args.verify_zip.with_name(args.verify_zip.name + ".sha256").read_bytes()
            if checksum != expected.encode("utf-8"):
                raise ValueError("ZIP checksum mismatch")
            print(expected, end="")
