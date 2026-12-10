"""Verify an extracted bootstrap directory using its manifest."""
import hashlib
import json
from pathlib import Path, PurePosixPath
import sys

root = Path(__file__).resolve().parents[2]
manifest = json.loads((root / "MANIFEST.json").read_bytes())
expected = {entry["path"]: entry for entry in manifest["files"]}
if len(expected) != len(manifest["files"]):
    sys.exit("Duplicate path in manifest.")
actual = {file.relative_to(root).as_posix() for file in root.rglob("*")
          if file.is_file()} - {"MANIFEST.json"}
if actual != expected.keys():
    sys.exit(f"Unexpected files: {sorted(actual - expected.keys())}; "
             f"missing files: {sorted(expected.keys() - actual)}")
for name, entry in sorted(expected.items()):
    file = root / Path(PurePosixPath(name))
    if file.is_symlink() or not file.resolve().is_relative_to(root):
        sys.exit(f"Invalid file: {name}")
    payload = file.read_bytes()
    if len(payload) != entry["sizeBytes"] or hashlib.sha256(payload).hexdigest() != entry["sha256"]:
        sys.exit(f"Content mismatch: {name}")
print(f"Verified {len(expected)} packaged files.")
