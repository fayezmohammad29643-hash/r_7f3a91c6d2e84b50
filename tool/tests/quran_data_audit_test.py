from __future__ import annotations

import json
import sqlite3
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from quran_data_audit import inspect_sqlite, run_audit, summarize_reciters_index  # noqa: E402


class QuranDataAuditTests(unittest.TestCase):
    def test_inspects_ayat_schema_and_reports_index_ranges(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            database_path = Path(directory) / "quran.sqlite"
            connection = sqlite3.connect(database_path)
            connection.execute(
                """
                CREATE TABLE ayat (
                    surah INTEGER NOT NULL,
                    ayah INTEGER NOT NULL,
                    page INTEGER NOT NULL,
                    juz INTEGER NOT NULL,
                    text TEXT NOT NULL,
                    PRIMARY KEY (surah, ayah)
                )
                """
            )
            connection.executemany(
                "INSERT INTO ayat VALUES (?, ?, ?, ?, ?)",
                [(1, 1, 1, 1, "text-1"), (1, 2, 1, 1, "text-2"), (2, 1, 2, 1, "text-3")],
            )
            connection.commit()
            connection.close()

            report = inspect_sqlite(database_path, "assets/data/quran.sqlite")

            self.assertEqual(report["status"], "pass")
            self.assertEqual(report["integrity_check"], ["ok"])
            self.assertTrue(report["contract"]["satisfied"])
            self.assertEqual(report["ayat_summary"]["row_count"], 3)
            self.assertEqual(report["ayat_summary"]["surah_count"], 2)
            self.assertEqual(report["ayat_summary"]["duplicate_surah_ayah_groups"], 0)
            self.assertEqual(report["tables"]["ayat"]["null_counts"]["page"], 0)

    def test_reports_missing_columns_without_treating_them_as_valid(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            database_path = Path(directory) / "quran.sqlite"
            connection = sqlite3.connect(database_path)
            connection.execute(
                "CREATE TABLE ayat (surah INTEGER, ayah INTEGER, page INTEGER, text TEXT)"
            )
            connection.commit()
            connection.close()

            report = inspect_sqlite(database_path, "assets/data/quran.sqlite")

            self.assertEqual(report["status"], "fail")
            self.assertFalse(report["contract"]["satisfied"])
            self.assertIn("missing column: ayat.juz", report["contract"]["missing"])

    def test_summarizes_reciter_index_groups_and_duplicate_ids(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            json_path = Path(directory) / "reciters-index.json"
            payload = {
                "schema": "/v1/reciters",
                "license": {"source": "https://quranpedia.net", "version": "2026-08-25"},
                "data": [
                    [{"id": 1, "name": "one", "rawi": {"name": "حفص"}}],
                    [{"id": 2, "name": "two", "rawi": {"name": "ورش"}},
                     {"id": 1, "name": "duplicate", "rawi": {"name": "حفص"}}],
                ],
            }
            json_path.write_text(json.dumps(payload), encoding="utf-8")

            summary = summarize_reciters_index(json_path)

            self.assertEqual(summary["group_count"], 2)
            self.assertEqual(summary["record_count"], 3)
            self.assertEqual(summary["duplicate_ids"], [1])
            self.assertEqual(summary["license_metadata"]["version"], "2026-08-25")

    def test_run_audit_reports_assets_and_external_resource_gaps(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "assets/data").mkdir(parents=True)
            (root / "assets/fonts").mkdir(parents=True)

            quran_db = sqlite3.connect(root / "assets/data/quran.sqlite")
            quran_db.execute(
                "CREATE TABLE ayat (surah INTEGER, ayah INTEGER, page INTEGER, juz INTEGER, text TEXT)"
            )
            quran_db.executemany(
                "INSERT INTO ayat VALUES (?, ?, ?, ?, ?)",
                [(1, 1, 1, 1, "one"), (1, 2, 1, 1, "two")],
            )
            quran_db.commit()
            quran_db.close()

            tafsir_db = sqlite3.connect(root / "assets/data/ar.saddi.sqlite")
            tafsir_db.execute(
                "CREATE TABLE ayah (surah INTEGER, ayah INTEGER, text_id INTEGER)"
            )
            tafsir_db.execute("CREATE TABLE texts (id INTEGER PRIMARY KEY, text BLOB)")
            tafsir_db.execute("INSERT INTO ayah VALUES (1, 1, 1)")
            tafsir_db.execute("INSERT INTO texts VALUES (1, X'01')")
            tafsir_db.commit()
            tafsir_db.close()

            reciters = {
                "schema": "/v1/reciters",
                "license": {"source": "https://quranpedia.net", "version": "2026-08-25"},
                "data": [[{"id": 1, "rawi": {"name": "حفص"}}]],
            }
            (root / "assets/data/reciters-index.json").write_text(
                json.dumps(reciters), encoding="utf-8"
            )
            (root / "assets/fonts/example.ttf").write_bytes(b"font fixture")

            report = run_audit(root)

            self.assertEqual(report["status"], "pass")
            self.assertEqual(len(report["databases"]), 2)
            tafsir_report = next(
                database for database in report["databases"]
                if database["path"] == "assets/data/ar.saddi.sqlite"
            )
            self.assertEqual(tafsir_report["relationships"][0]["orphan_count"], 0)
            self.assertFalse(report["external_resource_presence"]["mapping_database_asset_present"])
            self.assertTrue(report["external_resource_presence"]["quran_database_asset_present"])
            self.assertFalse(report["external_resource_presence"]["layout_assets_directory_present"])
            assets_by_path = {asset["path"]: asset for asset in report["assets"]}
            self.assertEqual(assets_by_path["assets/fonts/example.ttf"]["size_bytes"], 12)
            self.assertEqual(len(assets_by_path["assets/fonts/example.ttf"]["sha256"]), 64)

    def test_run_audit_fails_when_a_required_bundled_database_is_missing(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "assets/data").mkdir(parents=True)

            report = run_audit(root)

            self.assertEqual(report["status"], "fail")
            self.assertFalse(
                any("assets/data/quran.sqlite" in error for error in report["errors"])
            )
            self.assertTrue(
                any("assets/data/ar.saddi.sqlite" in error for error in report["errors"])
            )

    def test_detects_orphan_tafsir_text_references_without_sqlite_foreign_keys(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            database_path = Path(directory) / "ar.saddi.sqlite"
            connection = sqlite3.connect(database_path)
            connection.execute(
                "CREATE TABLE ayah (surah INTEGER, ayah INTEGER, text_id INTEGER)"
            )
            connection.execute("CREATE TABLE texts (id INTEGER PRIMARY KEY, text BLOB)")
            connection.execute("INSERT INTO ayah VALUES (1, 1, 404)")
            connection.commit()
            connection.close()

            report = inspect_sqlite(database_path, "assets/data/ar.saddi.sqlite")

            self.assertEqual(report["relationships"][0]["orphan_count"], 1)
            self.assertEqual(report["status"], "fail")
            self.assertTrue(any("orphan references found" in error for error in report["errors"]))


if __name__ == "__main__":
    unittest.main()
