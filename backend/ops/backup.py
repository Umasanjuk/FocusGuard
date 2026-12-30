"""Dump Compose PostgreSQL using binary streams and verify in a new scratch DB."""

import argparse
import subprocess
from datetime import UTC, datetime
from pathlib import Path
from uuid import uuid4

ROOT = Path(__file__).resolve().parents[1]


def db(*args, **options):
    return subprocess.run(
        ["docker", "compose", "exec", "-T", "db", args[0], "-U", "focusguard", *args[1:]],
        cwd=ROOT,
        check=True,
        **options,
    )


def verify(archive):
    scratch = "restore_check_" + uuid4().hex
    db("createdb", "-T", "template0", scratch)
    try:
        with archive.open("rb") as stream:
            db(
                "pg_restore",
                "--exit-on-error",
                "--no-owner",
                "--no-acl",
                "-d",
                scratch,
                stdin=stream,
            )
        result = db(
            "psql",
            "-XAt",
            "-v",
            "ON_ERROR_STOP=1",
            "-d",
            scratch,
            "-c",
            "SELECT version_num, (SELECT count(*) FROM question_bank "
            "WHERE source_type='BUILTIN'), (SELECT count(*) FROM study_sessions) "
            "FROM alembic_version",
            stdout=subprocess.PIPE,
        )
        if result.stdout.strip().split(b"|")[:2] != [b"0008", b"600"]:
            raise RuntimeError("Unexpected schema or question count")
    finally:
        db("dropdb", scratch)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify", type=Path, help="Check an existing trusted 0008 archive")
    parser.add_argument(
        "--retain-days", type=int, help="Prune older generated dumps after successful verification"
    )
    args = parser.parse_args()
    if args.retain_days is not None and (args.retain_days < 1 or args.verify):
        parser.error("Retention requires a new backup and at least one day")
    archive = args.verify
    if archive is None:
        directory = ROOT / ".local" / "backups"
        directory.mkdir(parents=True, exist_ok=True)
        archive = directory / datetime.now(UTC).strftime("focusguard-%Y%m%dT%H%M%S%fZ.dump")
        temp = archive.with_suffix(".partial")
        with temp.open("xb") as stream:
            db("pg_dump", "-Fc", "-d", "focusguard", stdout=stream)
        temp.rename(archive)
    verify(archive)
    print("Restore verified", archive)
    if args.retain_days:
        cutoff = datetime.now(UTC).timestamp() - args.retain_days * 86400
        for old in archive.parent.glob("focusguard-????????T????????????Z.dump"):
            if (
                old != archive
                and not old.is_symlink()
                and old.is_file()
                and old.stat().st_mtime < cutoff
            ):
                old.unlink()


if __name__ == "__main__":
    main()
