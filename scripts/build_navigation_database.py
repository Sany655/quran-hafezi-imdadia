#!/usr/bin/env python3
"""Build or verify the small navigation-only SQLite asset for the Mushaf edition."""

import argparse
import sqlite3
import sys
import tempfile
from contextlib import closing
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "data" / "quran_imdadia.db"
OUTPUT = ROOT / "data" / "quran_navigation.db"
VERSION = 1
TABLES = {
    "surahs": (
        ("id", "name_ar", "name_en", "name_bn", "revelation_type", "total_ayahs", "start_page"),
        """CREATE TABLE surahs (
            id INTEGER PRIMARY KEY,
            name_ar TEXT NOT NULL,
            name_en TEXT NOT NULL,
            name_bn TEXT NOT NULL,
            revelation_type TEXT NOT NULL,
            total_ayahs INTEGER NOT NULL,
            start_page INTEGER NOT NULL
        )""",
    ),
    "juz": (
        ("id", "name_ar", "name_en", "name_bn", "start_page"),
        """CREATE TABLE juz (
            id INTEGER PRIMARY KEY,
            name_ar TEXT NOT NULL,
            name_en TEXT NOT NULL,
            name_bn TEXT NOT NULL,
            start_page INTEGER NOT NULL
        )""",
    ),
}


def connect_read_only(path: Path) -> sqlite3.Connection:
    return sqlite3.connect(f"{path.resolve().as_uri()}?mode=ro", uri=True)


def source_rows() -> dict[str, list[tuple]]:
    with closing(connect_read_only(SOURCE)) as connection:
        rows = {}
        for table, (columns, _) in TABLES.items():
            column_list = ", ".join(columns)
            rows[table] = connection.execute(
                f"SELECT {column_list} FROM {table} ORDER BY id"
            ).fetchall()
    return rows


def validate_rows(rows: dict[str, list[tuple]]) -> None:
    surahs = rows["surahs"]
    juz = rows["juz"]
    if len(surahs) != 114 or [row[0] for row in surahs] != list(range(1, 115)):
        raise ValueError("Source navigation metadata must contain Surahs 1 through 114.")
    if len(juz) != 30 or [row[0] for row in juz] != list(range(1, 31)):
        raise ValueError("Source navigation metadata must contain Juz 1 through 30.")

    for row in surahs:
        if not all(row[index] for index in (1, 2, 3, 4)):
            raise ValueError("A Surah navigation record has a missing name or type.")
        if row[5] < 1 or not 1 <= row[6] <= 612:
            raise ValueError("A Surah navigation record is outside expected bounds.")
    for row in juz:
        if not all(row[index] for index in (1, 2, 3)):
            raise ValueError("A Juz navigation record has a missing name.")
        if not 1 <= row[4] <= 612:
            raise ValueError("A Juz navigation record is outside expected bounds.")


def verify_database(path: Path, expected: dict[str, list[tuple]]) -> None:
    with closing(connect_read_only(path)) as connection:
        integrity = connection.execute("PRAGMA integrity_check").fetchone()
        if integrity != ("ok",):
            raise ValueError(f"{path.name} failed SQLite integrity_check.")
        version = connection.execute("PRAGMA user_version").fetchone()[0]
        if version != VERSION:
            raise ValueError(f"{path.name} has unexpected schema version {version}.")

        actual_tables = {
            row[0]
            for row in connection.execute(
                "SELECT name FROM sqlite_master "
                "WHERE type = 'table' AND name NOT LIKE 'sqlite_%'"
            )
        }
        if actual_tables != set(TABLES):
            raise ValueError(
                f"{path.name} must contain only the Surah and Juz navigation tables."
            )

        for table, (columns, _) in TABLES.items():
            actual_columns = tuple(
                row[1] for row in connection.execute(f"PRAGMA table_info({table})")
            )
            if actual_columns != columns:
                raise ValueError(f"{path.name} has unexpected columns in {table}.")
            column_list = ", ".join(columns)
            actual_rows = connection.execute(
                f"SELECT {column_list} FROM {table} ORDER BY id"
            ).fetchall()
            if actual_rows != expected[table]:
                raise ValueError(f"{path.name} does not match the source {table} metadata.")


def build_database(expected: dict[str, list[tuple]]) -> None:
    if OUTPUT.exists():
        raise FileExistsError(
            f"{OUTPUT} already exists; refusing to overwrite the navigation database."
        )

    temporary_path = None
    try:
        with tempfile.NamedTemporaryFile(
            prefix="quran_navigation_", suffix=".db", dir=OUTPUT.parent, delete=False
        ) as temporary_file:
            temporary_path = Path(temporary_file.name)

        with closing(sqlite3.connect(temporary_path)) as connection:
            with connection:
                for table, (_, create_sql) in TABLES.items():
                    connection.execute(create_sql)
                    placeholders = ", ".join("?" for _ in TABLES[table][0])
                    connection.executemany(
                        f"INSERT INTO {table} VALUES ({placeholders})", expected[table]
                    )
                connection.execute(f"PRAGMA user_version = {VERSION}")

        verify_database(temporary_path, expected)
        temporary_path.replace(OUTPUT)
    finally:
        if temporary_path is not None and temporary_path.exists():
            temporary_path.unlink()

    verify_database(OUTPUT, expected)
    print("Created and verified data/quran_navigation.db (114 Surahs, 30 Juz).")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("build", "verify"))
    command = parser.parse_args().command

    try:
        rows = source_rows()
        validate_rows(rows)
        if command == "build":
            build_database(rows)
        else:
            verify_database(OUTPUT, rows)
            print("Verified navigation-only database against the source metadata.")
    except (OSError, sqlite3.Error, ValueError) as error:
        print(f"Navigation database {command} failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
