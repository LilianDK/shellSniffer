"""Copies an existing shellSniffer database into the Docker volume (start-docker --import-data).

/import is the data folder of the computer (~/.shellsniffer), mounted read-only; it stays untouched.
Python instead of a shell script: the hardened runtime image has no shell.
"""
import os
import shutil
import sqlite3
import sys
from pathlib import Path

SOURCE = Path("/import/shellsniffer.db")
TARGET = Path(os.environ.get("SHELLSNIFFER_DIR", "/data")) / "shellsniffer.db"


def count(path: Path) -> int:
    con = sqlite3.connect(path)
    try:
        return con.execute("SELECT count(*) FROM events").fetchone()[0]
    finally:
        con.close()


def main() -> int:
    if not SOURCE.exists():
        print("Nothing to import: no shellsniffer.db in the data folder.")
        return 1
    if TARGET.exists() and count(TARGET):
        print(f"Not imported: the Docker volume already contains {count(TARGET)} commands.")
        return 1
    # Copy first, then open the copy: SQLite cannot read a WAL database from a read-only folder.
    tmp = TARGET.with_name("import.db")
    for suffix in ("", "-wal", "-shm"):
        Path(f"{tmp}{suffix}").unlink(missing_ok=True)
    shutil.copyfile(SOURCE, tmp)
    if Path(f"{SOURCE}-wal").exists():
        shutil.copyfile(f"{SOURCE}-wal", f"{tmp}-wal")
    con = sqlite3.connect(tmp)
    if con.execute("PRAGMA integrity_check").fetchone()[0] != "ok":
        print("Not imported: the copy is damaged. Stop the running shellSniffer server and try again.")
        return 1
    # The container cannot read Atuin on the computer, so the hooks have to report the commands
    con.execute("CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT)")
    con.execute("INSERT OR REPLACE INTO meta(key,value) VALUES('setting_atuin','0')")
    con.commit()
    con.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    con.execute("PRAGMA journal_mode=DELETE")
    con.close()
    for suffix in ("-wal", "-shm"):
        Path(f"{TARGET}{suffix}").unlink(missing_ok=True)
    tmp.replace(TARGET)
    print(f"Imported {count(TARGET)} commands.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
