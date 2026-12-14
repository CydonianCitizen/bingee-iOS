"""Verify a native AppDatabase reopen around a real child-process interruption."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import select
import sqlite3
import subprocess
import sys
import tempfile


TEST = "externalOrSimulatedInterruptedProcessRecoveryVerification"


def hold_transaction(path):
    with open(str(path) + ".restore.lock", "a+b") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        db = sqlite3.connect(path)
        db.execute("PRAGMA foreign_keys=ON")
        db.execute("UPDATE restore_state SET generation=1")
        db.commit()
        db.execute("BEGIN IMMEDIATE")
        db.execute("DELETE FROM media")
        print("transaction-open", flush=True)
        sys.stdin.buffer.read(1)


def snapshot(path):
    with sqlite3.connect(path) as db:
        names = db.execute("SELECT name FROM sqlite_master WHERE type='table' ORDER BY name")
        return {
            name: db.execute(f'SELECT * FROM "{name}" ORDER BY rowid').fetchall()
            for (name,) in names
            if name != "restore_state"
        }


def verify(package_path):
    with tempfile.TemporaryDirectory(prefix="bingee-interruption-") as directory:
        path = Path(directory) / "interrupted.sqlite"

        def run(mode):
            env = dict(os.environ, BINGEE_EXTERNAL_RECOVERY_DB_PATH=str(path),
                       BINGEE_EXTERNAL_RECOVERY_MODE=mode, TZ="UTC", LC_ALL="en_US.UTF-8")
            launcher = Path(__file__).with_name("run-compiled-macos.sh")
            command = ["bash", str(launcher), str(package_path), "--filter", TEST]
            print(f"{mode}: {' '.join(command)}", flush=True)
            result = subprocess.run(command, env=env, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, text=True, timeout=90)
            print(result.stdout, end="", flush=True)
            if result.returncode or "Test run with 1 test" not in result.stdout:
                raise RuntimeError(f"{mode} did not complete successfully")

        run("seed")
        baseline = snapshot(path)
        with subprocess.Popen([sys.executable, __file__, "--hold", str(path)],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            try:
                ready, _, _ = select.select([child.stdout], [], [], 30)
                if not ready or child.stdout.readline().strip() != b"transaction-open":
                    raise RuntimeError("Child failed to enter its write transaction")
                run("verify-active-owner")
                if snapshot(path) != baseline:
                    raise RuntimeError("Partial replacement visible while child held transaction")
            finally:
                child.kill()
                exit_code = child.wait(timeout=10)
        if exit_code != -9:
            raise RuntimeError(f"Expected SIGKILL, got {exit_code}")
        print(f"Child exit {exit_code} (SIGKILL)", flush=True)
        run("verify-after-sigkill")
        if snapshot(path) != baseline:
            raise RuntimeError("Reopened rows differ from pre-interruption rows")
        print(json.dumps({"childExit": exit_code, "allNonCoordinationTablesUnchanged": len(baseline),
                          "recoveredGeneration": 2, "integrity": "ok"}))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", type=Path)
    parser.add_argument("--hold", action="store_true")
    args = parser.parse_args()
    if args.hold:
        hold_transaction(args.path)
    else:
        verify(args.path)
