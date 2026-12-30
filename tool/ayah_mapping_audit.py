#!/usr/bin/env python3
"""Read-only semantic audit for the Supabase-distributed ayah-to-Hafs database."""

from __future__ import annotations

import argparse
import hashlib
import json
import sqlite3
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
MAPPING = "assets/data/ayah_mapping.sqlite"
HAFS = "assets/data/quran.sqlite"
EXPECTED_MAPPING_SHA256 = "729f5aba7dfe7b13d8dce0df5eb3250983d2f0bd7596f1a527a91ef439a6f255"
EXPECTED_HAFS_SHA256 = "8ce28bda7f67e4cd0d3e8372ef15e3545a7dfc6d86188cd0394c9b056b5e6ffc"
REQUIRED = {"edition_id", "surah", "ayah", "hafs_ayah"}
EXPECTED_EDITION_IDS = {1, 2, 3, 4}
EXPECTED_EDITIONS = {
    1: ("hafs-6236", "hafs"),
    2: ("warsh-6214", "warsh"),
    3: ("qalun-6214", "qalun"),
    4: ("douri-6217", "douri"),
}


def digest(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def qi(value: str) -> str:
    return '"' + value.replace('"', '""') + '"'


def audit(
    root: Path = ROOT,
    mapping_file: Path | None = None,
    hafs_file: Path | None = None,
    source_files: dict[int, Path] | None = None,
    require_pinned_hashes: bool = False,
) -> dict[str, Any]:
    root = root.resolve()
    mapping_path = (mapping_file or (root / MAPPING)).resolve()
    hafs_path = (hafs_file or (root / HAFS)).resolve()
    errors: list[str] = []
    result: dict[str, Any] = {
        "mapping_path": str(mapping_path),
        "hafs_path": str(hafs_path),
        "expected_consumer_columns": sorted(REQUIRED),
        "expected_consumer_edition_ids": sorted(EXPECTED_EDITION_IDS),
    }
    if not mapping_path.is_file():
        return {"status": "fail", "errors": [f"missing mapping database: {mapping_path}"]}
    if not hafs_path.is_file():
        return {"status": "fail", "errors": [f"missing Hafs database: {hafs_path}"]}

    mapping_sha256 = digest(mapping_path)
    hafs_sha256 = digest(hafs_path)
    result["file"] = {
        "size_bytes": mapping_path.stat().st_size,
        "sha256": mapping_sha256,
    }
    result["hafs_file"] = {
        "size_bytes": hafs_path.stat().st_size,
        "sha256": hafs_sha256,
    }
    if require_pinned_hashes:
        if mapping_sha256 != EXPECTED_MAPPING_SHA256:
            errors.append("Supabase Ayah Mapping SHA-256 does not match the pinned release")
        if hafs_sha256 != EXPECTED_HAFS_SHA256:
            errors.append("Supabase Hafs database SHA-256 does not match the pinned layout release")
    uri = mapping_path.resolve().as_uri() + "?mode=ro"
    con = sqlite3.connect(uri, uri=True)
    con.row_factory = sqlite3.Row
    try:
        integrity = [r[0] for r in con.execute("PRAGMA integrity_check")]
        fk = [dict(r) for r in con.execute("PRAGMA foreign_key_check")]
        objects = con.execute(
            "SELECT type, name, sql FROM sqlite_master "
            "WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name"
        ).fetchall()
        tables = [r["name"] for r in objects if r["type"] == "table"]
        result["integrity_check"] = integrity
        result["foreign_key_violations"] = fk
        result["schema"] = [
            {"type": r["type"], "name": r["name"], "sql": r["sql"]}
            for r in objects
        ]
        if integrity != ["ok"]:
            errors.append("mapping PRAGMA integrity_check did not return ['ok']")
        if fk:
            errors.append(f"mapping foreign_key_check found {len(fk)} violation(s)")
        if "ayah_hafs_map" not in tables:
            errors.append("missing required table ayah_hafs_map")
            result["status"] = "fail"
            result["errors"] = errors
            return result

        columns = con.execute('PRAGMA table_info("ayah_hafs_map")').fetchall()
        column_names = {r["name"] for r in columns}
        result["mapping_columns"] = [
            {"name": r["name"], "type": r["type"], "not_null": bool(r["notnull"]),
             "primary_key_order": r["pk"]}
            for r in columns
        ]
        missing = sorted(REQUIRED - column_names)
        if missing:
            errors.append("missing consumer columns: " + ", ".join(missing))
            result["status"] = "fail"
            result["errors"] = errors
            return result

        con.execute("ATTACH DATABASE ? AS hafs", (hafs_path.resolve().as_uri() + "?mode=ro",))
        hafs_tables = {
            r[0] for r in con.execute(
                "SELECT name FROM hafs.sqlite_master WHERE type='table'"
            )
        }
        if "ayat" not in hafs_tables:
            errors.append("Hafs database is missing table ayat")
            result["status"] = "fail"
            result["errors"] = errors
            return result

        edition_catalog = []
        if "editions" in tables:
            edition_catalog = [
                dict(r) for r in con.execute(
                    "SELECT * FROM editions ORDER BY edition_id"
                )
            ]
        metadata = {}
        if "metadata" in tables:
            metadata = {
                str(r[0]): str(r[1])
                for r in con.execute("SELECT key, value FROM metadata ORDER BY key")
            }
        result["edition_catalog"] = edition_catalog
        result["metadata"] = metadata

        row_count = con.execute("SELECT COUNT(*) FROM ayah_hafs_map").fetchone()[0]
        nulls = {
            col: con.execute(
                "SELECT COUNT(*) FROM ayah_hafs_map WHERE " + qi(col) + " IS NULL"
            ).fetchone()[0]
            for col in sorted(REQUIRED)
        }
        duplicate_rows = con.execute(
            """
            SELECT COUNT(*) FROM (
              SELECT edition_id, surah, ayah, hafs_ayah
              FROM ayah_hafs_map
              GROUP BY edition_id, surah, ayah, hafs_ayah
              HAVING COUNT(*) > 1
            )
            """
        ).fetchone()[0]
        multiple_targets = con.execute(
            """
            SELECT COUNT(*) FROM (
              SELECT edition_id, surah, ayah
              FROM ayah_hafs_map
              GROUP BY edition_id, surah, ayah
              HAVING COUNT(DISTINCT hafs_ayah) > 1
            )
            """
        ).fetchone()[0]
        invalid_coordinates = con.execute(
            """
            SELECT COUNT(*) FROM ayah_hafs_map
            WHERE edition_id NOT BETWEEN 1 AND 4
               OR surah NOT BETWEEN 1 AND 114
               OR ayah < 1 OR hafs_ayah < 1
            """
        ).fetchone()[0]
        missing_hafs_targets = con.execute(
            """
            SELECT COUNT(*) FROM ayah_hafs_map AS m
            LEFT JOIN hafs.ayat AS h
              ON h.surah = m.surah AND h.ayah = m.hafs_ayah
            WHERE h.surah IS NULL
            """
        ).fetchone()[0]
        edition_rows = [
            dict(r) for r in con.execute(
                """
                SELECT edition_id, COUNT(*) AS mapping_rows,
                       COUNT(DISTINCT surah || ':' || ayah) AS source_ayahs,
                       COUNT(DISTINCT surah) AS surahs,
                       MIN(surah) AS min_surah, MAX(surah) AS max_surah,
                       MIN(ayah) AS min_source_ayah, MAX(ayah) AS max_source_ayah,
                       MIN(hafs_ayah) AS min_hafs_ayah, MAX(hafs_ayah) AS max_hafs_ayah
                FROM ayah_hafs_map
                GROUP BY edition_id ORDER BY edition_id
                """
            )
        ]
        actual_ids = {int(r["edition_id"]) for r in edition_rows}
        catalog_ids = {
            int(row["edition_id"]) for row in edition_catalog
            if row.get("edition_id") is not None
        }
        catalog_count_mismatches = []
        for edition in edition_rows:
            catalog = next(
                (row for row in edition_catalog
                 if int(row.get("edition_id", -1)) == int(edition["edition_id"])),
                None,
            )
            if catalog is None:
                catalog_count_mismatches.append({
                    "edition_id": edition["edition_id"],
                    "reason": "mapping edition has no editions catalog row",
                })
            elif int(catalog.get("ayah_count", -1)) != int(edition["source_ayahs"]):
                catalog_count_mismatches.append({
                    "edition_id": edition["edition_id"],
                    "catalog_ayah_count": catalog.get("ayah_count"),
                    "distinct_source_ayahs": edition["source_ayahs"],
                })
        catalog_mismatches = []
        catalog_by_id = {
            int(row["edition_id"]): row for row in edition_catalog
            if row.get("edition_id") is not None
        }
        for edition_id, (expected_key, expected_rawi) in EXPECTED_EDITIONS.items():
            row = catalog_by_id.get(edition_id)
            if row is None:
                catalog_mismatches.append({"edition_id": edition_id, "reason": "missing catalog row"})
                continue
            if row.get("edition_key") != expected_key or row.get("rawi") != expected_rawi:
                catalog_mismatches.append({
                    "edition_id": edition_id,
                    "expected_key": expected_key,
                    "actual_key": row.get("edition_key"),
                    "expected_rawi": expected_rawi,
                    "actual_rawi": row.get("rawi"),
                })
            if row.get("reference") != "hafs-kufi":
                catalog_mismatches.append({
                    "edition_id": edition_id,
                    "expected_reference": "hafs-kufi",
                    "actual_reference": row.get("reference"),
                })
        source_coverage = []
        supplied_sources = source_files or {}
        source_specs = {2: "warsh", 3: "qalun", 4: "douri"}
        for edition_id, rawi in source_specs.items():
            source_file = supplied_sources.get(edition_id)
            if source_file is None:
                continue
            source_file = source_file.resolve()
            if not source_file.is_file():
                errors.append(f"missing {rawi} source SQLite database: {source_file}")
                continue
            source_uri = source_file.as_uri() + "?mode=ro"
            source_db = sqlite3.connect(source_uri, uri=True)
            try:
                source_integrity = [row[0] for row in source_db.execute("PRAGMA integrity_check")]
                source_fk = list(source_db.execute("PRAGMA foreign_key_check"))
                source_tables = {
                    row[0] for row in source_db.execute(
                        "SELECT name FROM sqlite_master WHERE type='table'"
                    )
                }
                if source_integrity != ["ok"] or source_fk:
                    errors.append(f"{rawi} source SQLite integrity/FK validation failed")
                if "ayat" not in source_tables:
                    errors.append(f"{rawi} source database is missing table ayat")
                    continue
                source_columns = {
                    row[1] for row in source_db.execute('PRAGMA table_info("ayat")')
                }
                required_source_columns = {"surah", "ayah", "page", "juz", "text"}
                if not required_source_columns.issubset(source_columns):
                    errors.append(
                        f"{rawi} source ayat schema is missing columns: "
                        + ", ".join(sorted(required_source_columns - source_columns))
                    )
                    continue
                invalid_source_rows = source_db.execute(
                    """
                    SELECT COUNT(*) FROM ayat
                    WHERE typeof(surah) != 'integer' OR surah NOT BETWEEN 1 AND 114
                       OR typeof(ayah) != 'integer' OR ayah < 1
                       OR typeof(page) != 'integer' OR page < 1
                       OR typeof(juz) != 'integer' OR juz NOT BETWEEN 1 AND 30
                       OR typeof(text) != 'text' OR length(trim(text)) = 0
                    """
                ).fetchone()[0]
                invalid_juz_values = [
                    {"sqlite_type": row[0], "value": row[1], "rows": row[2]}
                    for row in source_db.execute(
                        """
                        SELECT typeof(juz), quote(juz), COUNT(*)
                        FROM ayat
                        WHERE typeof(juz) != 'integer' OR juz NOT BETWEEN 1 AND 30
                        GROUP BY typeof(juz), quote(juz)
                        ORDER BY COUNT(*) DESC
                        """
                    )
                ]
                invalid_juz_samples = [
                    {
                        "surah": row[0],
                        "ayah": row[1],
                        "page": row[2],
                        "juz": row[3],
                        "juz_type": row[4],
                    }
                    for row in source_db.execute(
                        """
                        SELECT surah, ayah, page, juz, typeof(juz) AS juz_type
                        FROM ayat
                        WHERE typeof(juz) != 'integer' OR juz NOT BETWEEN 1 AND 30
                        ORDER BY surah, ayah LIMIT 20
                        """
                    )
                ]
                invalid_juz_mapped_samples = []
                for bad_row in source_db.execute(
                    """
                    SELECT surah, ayah, page, juz
                    FROM ayat
                    WHERE typeof(juz) != 'integer' OR juz NOT BETWEEN 1 AND 30
                    ORDER BY surah, ayah
                    LIMIT 100
                    """
                ):
                    source_surah, source_ayah, source_page, source_juz = bad_row
                    mapped_targets = [
                        {
                            "hafs_ayah": row[0],
                            "hafs_juz": row[1],
                        }
                        for row in con.execute(
                            """
                            SELECT DISTINCT m.hafs_ayah, h.juz
                            FROM ayah_hafs_map AS m
                            LEFT JOIN hafs.ayat AS h
                              ON h.surah = m.surah AND h.ayah = m.hafs_ayah
                            WHERE m.edition_id = ? AND m.surah = ? AND m.ayah = ?
                            ORDER BY m.hafs_ayah
                            """,
                            (edition_id, source_surah, source_ayah),
                        )
                    ]
                    derived_juz = sorted({
                        int(row["hafs_juz"])
                        for row in mapped_targets
                        if row["hafs_juz"] is not None
                    })
                    invalid_juz_mapped_samples.append({
                        "surah": source_surah,
                        "ayah": source_ayah,
                        "page": source_page,
                        "stored_juz": source_juz,
                        "mapped_hafs_targets": mapped_targets,
                        "derived_hafs_juz": derived_juz,
                        "mapped_juz_count": len(derived_juz),
                    })
                invalid_source_fields = {
                    "surah": source_db.execute(
                        "SELECT COUNT(*) FROM ayat WHERE typeof(surah) != 'integer' OR surah NOT BETWEEN 1 AND 114"
                    ).fetchone()[0],
                    "ayah": source_db.execute(
                        "SELECT COUNT(*) FROM ayat WHERE typeof(ayah) != 'integer' OR ayah < 1"
                    ).fetchone()[0],
                    "page": source_db.execute(
                        "SELECT COUNT(*) FROM ayat WHERE typeof(page) != 'integer' OR page < 1"
                    ).fetchone()[0],
                    "juz": source_db.execute(
                        "SELECT COUNT(*) FROM ayat WHERE typeof(juz) != 'integer' OR juz NOT BETWEEN 1 AND 30"
                    ).fetchone()[0],
                    "text": source_db.execute(
                        "SELECT COUNT(*) FROM ayat WHERE typeof(text) != 'text' OR length(trim(text)) = 0"
                    ).fetchone()[0],
                }
                duplicate_source_coordinates = source_db.execute(
                    """
                    SELECT COUNT(*) FROM (
                      SELECT surah, ayah FROM ayat
                      GROUP BY surah, ayah HAVING COUNT(*) > 1
                    )
                    """
                ).fetchone()[0]
                source_coords = {
                    (int(row[0]), int(row[1]))
                    for row in source_db.execute("SELECT surah, ayah FROM ayat")
                }
                mapping_coords = {
                    (int(row[0]), int(row[1]))
                    for row in con.execute(
                        "SELECT DISTINCT surah, ayah FROM ayah_hafs_map WHERE edition_id = ?",
                        (edition_id,),
                    )
                }
                missing_mapping = sorted(source_coords - mapping_coords)
                unexpected_mapping = sorted(mapping_coords - source_coords)
                catalog = catalog_by_id.get(edition_id)
                catalog_ayah_count = (
                    int(catalog.get("ayah_count", -1)) if catalog is not None else None
                )
                expected_ayah_count = catalog_ayah_count
                item = {
                    "edition_id": edition_id,
                    "rawi": rawi,
                    "source_path": str(source_file),
                    "source_rows": source_db.execute("SELECT COUNT(*) FROM ayat").fetchone()[0],
                    "distinct_source_ayahs": len(source_coords),
                    "expected_catalog_ayah_count": catalog_ayah_count,
                    "expected_release_ayah_count": expected_ayah_count,
                    "mapping_source_ayahs": len(mapping_coords),
                    "source_ayahs_missing_mapping": len(missing_mapping),
                    "mapping_ayahs_absent_from_source": len(unexpected_mapping),
                    "sample_missing_source_coordinates": missing_mapping[:20],
                    "sample_unexpected_mapping_coordinates": unexpected_mapping[:20],
                    "invalid_source_rows": invalid_source_rows,
                    "invalid_source_fields": invalid_source_fields,
                    "invalid_juz_values": invalid_juz_values,
                    "invalid_juz_samples": invalid_juz_samples,
                    "invalid_juz_mapped_samples": invalid_juz_mapped_samples,
                    "duplicate_source_coordinates": duplicate_source_coordinates,
                    "integrity_check": source_integrity,
                    "foreign_key_violations": len(source_fk),
                }
                source_coverage.append(item)
                if expected_ayah_count is None or len(source_coords) != expected_ayah_count:
                    errors.append(
                        f"{rawi} source has {len(source_coords)} distinct ayahs; "
                        f"edition catalog expects {expected_ayah_count}"
                    )
                if catalog_ayah_count != len(source_coords):
                    errors.append(
                        f"{rawi} edition catalog ayah_count does not match source SQLite"
                    )
                if missing_mapping:
                    errors.append(
                        f"{rawi} mapping is missing {len(missing_mapping)} source ayah coordinate(s)"
                    )
                if unexpected_mapping:
                    errors.append(
                        f"{rawi} mapping contains {len(unexpected_mapping)} coordinate(s) "
                        "absent from source SQLite"
                    )
                if invalid_source_rows or duplicate_source_coordinates:
                    errors.append(f"{rawi} source ayat rows contain invalid/duplicate data")
            finally:
                source_db.close()

        result["source_coverage"] = source_coverage
        identity_mismatches = con.execute(
            "SELECT COUNT(*) FROM ayah_hafs_map "
            "WHERE edition_id = 1 AND (surah < 1 OR ayah <> hafs_ayah)"
        ).fetchone()[0]
        result["summary"] = {
            "row_count": row_count,
            "catalog_mismatches": catalog_mismatches,
            "hafs_identity_mismatches": identity_mismatches,
            "edition_catalog_ids": sorted(catalog_ids),
            "catalog_missing_mapping_ids": sorted(catalog_ids - actual_ids),
            "catalog_count_mismatches": catalog_count_mismatches,
            "null_counts": nulls,
            "duplicate_exact_mapping_groups": duplicate_rows,
            "source_ayahs_with_multiple_hafs_targets": multiple_targets,
            "invalid_coordinates_or_edition_ids": invalid_coordinates,
            "hafs_targets_missing_from_quran_database": missing_hafs_targets,
            "edition_ids": sorted(actual_ids),
            "missing_expected_edition_ids": sorted(EXPECTED_EDITION_IDS - actual_ids),
            "unexpected_edition_ids": sorted(actual_ids - EXPECTED_EDITION_IDS),
            "per_edition": edition_rows,
        }
        if row_count == 0:
            errors.append("ayah_hafs_map is empty")
        if any(nulls.values()):
            errors.append("ayah_hafs_map contains NULL values in consumer columns")
        if duplicate_rows:
            errors.append(f"found {duplicate_rows} duplicate exact mapping groups")
        if invalid_coordinates:
            errors.append(f"found {invalid_coordinates} invalid mapping coordinates or edition IDs")
        if missing_hafs_targets:
            errors.append(f"found {missing_hafs_targets} mappings to absent Hafs ayat")
        if actual_ids != EXPECTED_EDITION_IDS:
            errors.append(
                "mapping edition IDs do not exactly match the four application editions"
            )
        if catalog_ids != EXPECTED_EDITION_IDS:
            errors.append("editions catalog does not contain exactly IDs 1–4")
        if catalog_mismatches or catalog_count_mismatches:
            errors.append("edition catalog identity/reference/count does not match mapping rows")
        if identity_mismatches:
            errors.append(f"found {identity_mismatches} non-identity Hafs mappings")
        result["coverage_limitations"] = [
            "Source-side coordinate coverage is cross-checked only for source databases supplied through --warsh/--qalun/--douri.",
            "Multiple Hafs targets per source ayah are reported, not rejected, because the consumer explicitly supports multi-target mappings.",
            "Edition IDs 1–4 are compared with the current Dart consumer constants; this does not independently establish the identity or provenance of each edition.",
        ] if len(source_coverage) != 3 else [
            "Multiple Hafs targets per source ayah are reported, not rejected, because the consumer explicitly supports multi-target mappings.",
            "Edition IDs 1–4 are compared with the current Dart consumer constants; this does not independently establish the identity or provenance of each edition.",
        ]
    except sqlite3.Error as error:
        errors.append(f"SQLite inspection failed: {error}")
    finally:
        con.close()

    result["errors"] = errors
    result["status"] = "pass" if not errors else "fail"
    return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--mapping", type=Path, help="downloaded Ayah Mapping SQLite file")
    parser.add_argument("--hafs", type=Path, help="downloaded Hafs Quran SQLite file")
    parser.add_argument("--warsh", type=Path, help="downloaded Warsh source Quran SQLite file")
    parser.add_argument("--qalun", type=Path, help="downloaded Qalun source Quran SQLite file")
    parser.add_argument("--douri", type=Path, help="downloaded Douri source Quran SQLite file")
    parser.add_argument("--require-pinned-hashes", action="store_true")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    report = audit(
        args.root,
        mapping_file=args.mapping,
        hafs_file=args.hafs,
        source_files={
            edition_id: path
            for edition_id, path in {
                2: args.warsh,
                3: args.qalun,
                4: args.douri,
            }.items()
            if path is not None
        },
        require_pinned_hashes=args.require_pinned_hashes,
    )
    rendered = json.dumps(report, ensure_ascii=False, indent=2) + "\n"
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(rendered, encoding="utf-8")
    print(rendered, end="")
    return 0 if report["status"] == "pass" else 1


if __name__ == "__main__":
    sys.exit(main())
