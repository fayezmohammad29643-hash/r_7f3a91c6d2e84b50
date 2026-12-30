#!/usr/bin/env python3
"""Read-only inventory and SQLite contract audit for Quran data assets.

This tool deliberately does not download external databases or alter repository
assets. It records source metadata and inspects only files already checked in.
"""

from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
import os
import sqlite3
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


ROOT = Path(__file__).resolve().parents[1]
DATABASE_CONTRACTS: dict[str, dict[str, set[str]]] = {
    "assets/data/quran.sqlite": {
        "ayat": {"surah", "ayah", "page", "juz", "text"},
    },
    "assets/data/ar.saddi.sqlite": {
        "ayah": {"surah", "ayah", "text_id"},
        "texts": {"id", "text"},
    },
}
RELATIONSHIP_CHECKS: dict[str, list[dict[str, str]]] = {
    "assets/data/ar.saddi.sqlite": [
        {
            "table": "ayah",
            "column": "text_id",
            "referenced_table": "texts",
            "referenced_column": "id",
        }
    ],
}
ASSET_SUFFIXES = {
    ".sqlite", ".sqlite3", ".json", ".ttf", ".otf", ".ttc", ".woff", ".woff2",
    ".txt", ".pdf", ".db", ".zip", ".gz", ".mp3", ".m4a", ".aac",
    ".wav", ".ogg", ".flac",
}


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def quote_identifier(identifier: str) -> str:
    return '"' + identifier.replace('"', '""') + '"'


def summarize_ayat(connection: sqlite3.Connection) -> dict[str, Any] | None:
    columns = {
        row[1]
        for row in connection.execute('PRAGMA table_info("ayat")').fetchall()
    }
    required = {"surah", "ayah", "page", "juz", "text"}
    if not required.issubset(columns):
        return None

    row = connection.execute(
        """
        SELECT COUNT(*) AS row_count,
               COUNT(DISTINCT surah) AS surah_count,
               MIN(surah) AS min_surah, MAX(surah) AS max_surah,
               MIN(ayah) AS min_ayah, MAX(ayah) AS max_ayah,
               MIN(page) AS min_page, MAX(page) AS max_page,
               MIN(juz) AS min_juz, MAX(juz) AS max_juz
        FROM ayat
        """
    ).fetchone()
    duplicate_groups = connection.execute(
        """
        SELECT COUNT(*) FROM (
          SELECT surah, ayah FROM ayat
          GROUP BY surah, ayah HAVING COUNT(*) > 1
        )
        """
    ).fetchone()[0]
    surah_rows = connection.execute(
        """
        SELECT surah, COUNT(*) AS row_count,
               COUNT(DISTINCT ayah) AS distinct_ayah_count,
               MIN(ayah) AS min_ayah, MAX(ayah) AS max_ayah
        FROM ayat GROUP BY surah ORDER BY surah
        """
    ).fetchall()

    present_surahs = {
        int(item["surah"]) for item in surah_rows if item["surah"] is not None
    }

    return {
        "row_count": row["row_count"],
        "surah_count": row["surah_count"],
        "surah_range": [row["min_surah"], row["max_surah"]],
        "ayah_value_range": [row["min_ayah"], row["max_ayah"]],
        "page_range": [row["min_page"], row["max_page"]],
        "juz_range": [row["min_juz"], row["max_juz"]],
        "duplicate_surah_ayah_groups": duplicate_groups,
        "missing_surah_numbers_1_to_114": sorted(set(range(1, 115)) - present_surahs),
        "surahs": [
            {
                "surah": item["surah"],
                "row_count": item["row_count"],
                "distinct_ayah_count": item["distinct_ayah_count"],
                "ayah_range": [item["min_ayah"], item["max_ayah"]],
                "has_internal_number_gaps": (
                    None
                    if item["min_ayah"] is None or item["max_ayah"] is None
                    else (
                        item["max_ayah"] - item["min_ayah"] + 1
                        != item["distinct_ayah_count"]
                    )
                ),
            }
            for item in surah_rows
        ],
    }


def inspect_sqlite(path: Path, relative_path: str) -> dict[str, Any]:
    uri = path.resolve().as_uri() + "?mode=ro"
    connection = sqlite3.connect(uri, uri=True)
    connection.row_factory = sqlite3.Row
    try:
        integrity = [row[0] for row in connection.execute("PRAGMA integrity_check")]
        foreign_key_violations = [
            dict(row) for row in connection.execute("PRAGMA foreign_key_check")
        ]
        objects = connection.execute(
            """
            SELECT type, name, tbl_name, sql
            FROM sqlite_master
            WHERE name NOT LIKE 'sqlite_%'
            ORDER BY type, name
            """
        ).fetchall()
        tables: dict[str, Any] = {}
        for obj in objects:
            if obj["type"] != "table":
                continue
            table_name = obj["name"]
            columns = connection.execute(
                f"PRAGMA table_info({quote_identifier(table_name)})"
            ).fetchall()
            row_count = connection.execute(
                f"SELECT COUNT(*) FROM {quote_identifier(table_name)}"
            ).fetchone()[0]
            indexes = connection.execute(
                f"PRAGMA index_list({quote_identifier(table_name)})"
            ).fetchall()
            null_counts = {
                column["name"]: connection.execute(
                    "SELECT COUNT(*) - COUNT(" + quote_identifier(column["name"]) + ") "
                    "FROM " + quote_identifier(table_name)
                ).fetchone()[0]
                for column in columns
            }
            tables[table_name] = {
                "row_count": row_count,
                "null_counts": null_counts,
                "columns": [
                    {
                        "name": column["name"],
                        "declared_type": column["type"],
                        "not_null": bool(column["notnull"]),
                        "default": column["dflt_value"],
                        "primary_key_order": column["pk"],
                    }
                    for column in columns
                ],
                "indexes": [
                    {
                        "name": index["name"],
                        "unique": bool(index["unique"]),
                        "origin": index["origin"],
                    }
                    for index in indexes
                ],
            }

        expected = DATABASE_CONTRACTS.get(relative_path, {})
        missing_contract_items: list[str] = []
        for table_name, required_columns in expected.items():
            if table_name not in tables:
                missing_contract_items.append(f"missing table: {table_name}")
                continue
            actual_columns = {
                column["name"] for column in tables[table_name]["columns"]
            }
            for column_name in sorted(required_columns - actual_columns):
                missing_contract_items.append(
                    f"missing column: {table_name}.{column_name}"
                )

        ayat_summary = summarize_ayat(connection) if "ayat" in tables else None
        relationships: list[dict[str, Any]] = []
        for relationship in RELATIONSHIP_CHECKS.get(relative_path, []):
            source_table = relationship["table"]
            source_column = relationship["column"]
            target_table = relationship["referenced_table"]
            target_column = relationship["referenced_column"]
            source_exists = source_table in tables and source_column in {
                column["name"] for column in tables[source_table]["columns"]
            }
            target_exists = target_table in tables and target_column in {
                column["name"] for column in tables[target_table]["columns"]
            }
            orphan_count: int | None = None
            if source_exists and target_exists:
                orphan_count = connection.execute(
                    "SELECT COUNT(*) FROM " + quote_identifier(source_table)
                    + " AS source LEFT JOIN " + quote_identifier(target_table)
                    + " AS target ON source." + quote_identifier(source_column)
                    + " = target." + quote_identifier(target_column)
                    + " WHERE source." + quote_identifier(source_column)
                    + " IS NOT NULL AND target." + quote_identifier(target_column)
                    + " IS NULL"
                ).fetchone()[0]
            relationships.append(
                {
                    "table": source_table,
                    "column": source_column,
                    "referenced_table": target_table,
                    "referenced_column": target_column,
                    "orphan_count": orphan_count,
                    "checked": source_exists and target_exists,
                }
            )

        errors: list[str] = []
        if integrity != ["ok"]:
            errors.append("PRAGMA integrity_check did not return exactly ['ok']")
        if foreign_key_violations:
            errors.append(
                f"PRAGMA foreign_key_check found {len(foreign_key_violations)} violation(s)"
            )
        errors.extend(missing_contract_items)
        for relationship in relationships:
            if relationship["checked"] and relationship["orphan_count"]:
                errors.append(
                    "orphan references found for "
                    f"{relationship['table']}.{relationship['column']}: "
                    f"{relationship['orphan_count']}"
                )
            elif not relationship["checked"]:
                errors.append(
                    "relationship columns unavailable for "
                    f"{relationship['table']}.{relationship['column']} -> "
                    f"{relationship['referenced_table']}.{relationship['referenced_column']}"
                )

        return {
            "path": relative_path,
            "integrity_check": integrity,
            "foreign_key_violation_count": len(foreign_key_violations),
            "foreign_key_violations": foreign_key_violations,
            "objects": [
                {
                    "type": obj["type"],
                    "name": obj["name"],
                    "table": obj["tbl_name"],
                    "sql": obj["sql"],
                }
                for obj in objects
            ],
            "tables": tables,
            "relationships": relationships,
            "ayat_summary": ayat_summary,
            "contract": {
                "required_tables_and_columns": {
                    table: sorted(columns) for table, columns in expected.items()
                },
                "satisfied": not missing_contract_items,
                "missing": missing_contract_items,
            },
            "errors": errors,
            "status": "pass" if not errors else "fail",
        }
    finally:
        connection.close()


def summarize_reciters_index(path: Path) -> dict[str, Any]:
    payload = json.loads(path.read_text(encoding="utf-8"))
    data = payload.get("data")
    if not isinstance(data, list):
        raise ValueError("reciters-index.json must contain a top-level data list")

    records: list[dict[str, Any]] = []
    for group in data:
        if isinstance(group, list):
            records.extend(item for item in group if isinstance(item, dict))
        elif isinstance(group, dict):
            records.append(group)

    ids = [record.get("id") for record in records if record.get("id") is not None]
    duplicate_ids = sorted(
        value for value, count in Counter(ids).items() if count > 1
    )
    rawi_counts: dict[str, int] = {}
    for record in records:
        rawi = record.get("rawi")
        rawi_name = rawi.get("name", "unknown") if isinstance(rawi, dict) else "unknown"
        rawi_counts[rawi_name] = rawi_counts.get(rawi_name, 0) + 1

    license_data = payload.get("license")
    if not isinstance(license_data, dict):
        license_data = {}
    return {
        "schema": payload.get("schema"),
        "group_count": len(data),
        "record_count": len(records),
        "unique_id_count": len(set(ids)),
        "duplicate_ids": duplicate_ids,
        "rawi_counts": dict(sorted(rawi_counts.items())),
        "license_metadata": {
            "source": license_data.get("source"),
            "version": license_data.get("version"),
            "usage_policy": license_data.get("usage_policy"),
            "resync": license_data.get("resync"),
            "third_party_sources": license_data.get("sources", []),
        },
    }


def collect_assets(root: Path) -> list[dict[str, Any]]:
    assets_root = root / "assets"
    assets: list[dict[str, Any]] = []
    if assets_root.exists():
        for path in sorted(assets_root.rglob("*")):
            if not path.is_file() or path.suffix.lower() not in ASSET_SUFFIXES:
                continue
            relative = path.relative_to(root).as_posix()
            asset: dict[str, Any] = {
                "path": relative,
                "size_bytes": path.stat().st_size,
                "sha256": sha256_file(path),
            }
            if path.suffix.lower() == ".json":
                try:
                    payload = json.loads(path.read_text(encoding="utf-8"))
                    asset["json"] = {
                        "top_level_type": type(payload).__name__,
                        "top_level_keys": (
                            sorted(payload.keys()) if isinstance(payload, dict) else None
                        ),
                    }
                    if path.name == "reciters-index.json":
                        asset["reciters_index"] = summarize_reciters_index(path)
                except (UnicodeDecodeError, json.JSONDecodeError, ValueError) as error:
                    asset["json_error"] = str(error)
            assets.append(asset)
    return assets


def run_audit(root: Path) -> dict[str, Any]:
    root = root.resolve()
    errors: list[str] = []
    assets = collect_assets(root)
    asset_paths = {asset["path"] for asset in assets}
    databases: list[dict[str, Any]] = []

    for relative_path in sorted(DATABASE_CONTRACTS):
        path = root / relative_path
        if not path.is_file():
            # Quran reading databases are downloaded from Supabase and intentionally
            # are not required in the application's asset bundle.
            if relative_path == "assets/data/quran.sqlite":
                continue
            errors.append(f"required checked-in database is missing: {relative_path}")
            continue
        try:
            result = inspect_sqlite(path, relative_path)
        except (sqlite3.Error, OSError, ValueError) as error:
            result = {
                "path": relative_path,
                "status": "fail",
                "errors": [f"database inspection failed: {error}"],
            }
        databases.append(result)
        errors.extend(f"{relative_path}: {error}" for error in result.get("errors", []))

    reciters_asset = root / "assets/data/reciters-index.json"
    if reciters_asset.is_file():
        try:
            reciters_summary = summarize_reciters_index(reciters_asset)
            if reciters_summary["duplicate_ids"]:
                errors.append("reciters-index.json contains duplicate record IDs")
        except (OSError, ValueError, json.JSONDecodeError) as error:
            errors.append(f"reciters-index.json could not be validated: {error}")

    return {
        "report_version": 1,
        "generated_at_utc": datetime.now(timezone.utc).isoformat(),
        "repository_commit": os.environ.get("GITHUB_SHA"),
        "scope": "checked-in Quran data assets only; no external downloads",
        "assets": assets,
        "databases": databases,
        "external_resource_presence": {
            "mapping_database_asset_present": "assets/data/ayah_mapping.sqlite" in asset_paths,
            "quran_database_asset_present": "assets/data/quran.sqlite" in asset_paths,
            "layout_assets_directory_present": (root / "assets/data/layouts").is_dir(),
        },
        "errors": errors,
        "status": "pass" if not errors else "fail",
        "limitations": [
            "External Supabase, Quranpedia, MP3Quran and layout-repository resources are not downloaded or validated by this audit.",
            "A structurally valid SQLite database does not establish textual authenticity, riwayah correctness, licensing or source provenance.",
            "Hafs and additional riwayah Quran databases are distributed from Supabase; this inventory inspects an explicitly supplied local copy but does not require bundled Quran text assets.",
        ],
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT, help="repository root")
    parser.add_argument("--output", type=Path, help="also write the JSON report to this path")
    args = parser.parse_args(argv)

    report = run_audit(args.root)
    output = json.dumps(report, ensure_ascii=False, indent=2) + "\n"
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(output, encoding="utf-8")
    print(output, end="")
    return 0 if report["status"] == "pass" else 1


if __name__ == "__main__":
    sys.exit(main())