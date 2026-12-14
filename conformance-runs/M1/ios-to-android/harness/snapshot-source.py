"""Record relevant repository paths and verify copies compiled in the host run."""
import argparse
import hashlib
from pathlib import Path
import subprocess


def git(repo, *args):
    return subprocess.check_output(["git", "-C", str(repo), *args])


def nul_list(data):
    return (path.decode() for path in data.split(b"\0") if path)


def verify_m14(repo, out):
    import re
    report = (repo / "docs/run-reports/M1_ATOMIC_BACKUP_SERVICES.md").read_text(encoding="utf-8")
    lines = []
    for line in report.splitlines():
        path = re.search(r"\]\(\.\./\.\./((?:Bingee|BingeeTests)/[^)]+)\)", line)
        checksum = re.search(r"`([a-f0-9]{64})`", line)
        if path and checksum:
            name = path[1]
            current = hashlib.sha256((repo / name).read_bytes()).hexdigest()
            if current != checksum[1]:
                raise ValueError(f"M1.4 historical source SHA-256 differs for {name}")
            lines.append(f"{current}  {name}")
    if not lines:
        raise ValueError("No M1.4 source digests found")
    (out / "m14-source-hash-reuse.log").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"{len(lines)} M1.4 production/test file hashes agree with current checkout.")


def capture(repo, out, host, handoff):
    scope = ["AGENTS.md", "ARCHITECTURE.md", "Bingee", "BingeeTests", "BingeeUITests", "BingeeWidgets",
             "Bingee.xcodeproj", "Config", "docs/adr/OWNER_DECISIONS.md", "ios-bootstrap-v2",
             str(handoff / "expected"), str(handoff / "harness")]
    listed = set(nul_list(git(repo, "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", *scope)))
    for report in sorted((repo / "docs/run-reports").glob("M1_*.md")):
        if report.name != "M1_CONFORMANCE_IOS_PREPARATION.md":
            listed.add(report.relative_to(repo).as_posix())
    (out / "git-head.txt").write_bytes(git(repo, "rev-parse", "HEAD"))
    (out / "git-source-status.txt").write_bytes(git(repo, "status", "--porcelain=v1", "--untracked-files=all", "--", *scope))
    (out / "git-status.txt").write_bytes(git(repo, "status", "--porcelain=v1", "--branch", "--untracked-files=all"))
    (out / "source-working-tree.diff").write_bytes(git(repo, "diff", "HEAD", "--no-ext-diff", "--no-color", "--", *scope))
    untracked = git(repo, "ls-files", "--others", "--exclude-standard", "--", *scope)
    (out / "untracked-source-inventory.txt").write_bytes(untracked)
    checksums = []
    host_copies = []
    for name in sorted(listed):
        path = repo / name
        sha256 = hashlib.sha256(path.read_bytes()).hexdigest()
        checksums.append(f"{sha256}  {name}")
        if (host / name).is_file():
            if (host / name).read_bytes() != path.read_bytes():
                raise ValueError(f"Host build source differs at {name}")
            host_copies.append(name)
    (out / "SOURCE_SHA256SUMS").write_text("\n".join(checksums) + "\n", encoding="utf-8")
    (out / "host-matching-source-files.txt").write_text("\n".join(host_copies) + "\n", encoding="utf-8")
    print(f"Hashed {len(checksums)} source/reference files. Matched {len(host_copies)} host source/input files.")
    verify_m14(repo, out)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("repo", type=Path)
    parser.add_argument("handoff", type=Path, help="path relative to repository root")
    parser.add_argument("host_build", type=Path)
    args = parser.parse_args()
    capture(args.repo, args.repo / args.handoff / "verification", args.host_build, args.handoff)
