from __future__ import annotations

import sqlite3
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ayah_mapping_audit import audit  # noqa: E402


class AyahMappingAuditTests(unittest.TestCase):
    def _fixture(self, root: Path) -> None:
        data = root / "assets" / "data"
        data.mkdir(parents=True)
        hafs = sqlite3.connect(data / "quran.sqlite")
        hafs.execute("CREATE TABLE ayat (surah INTEGER, ayah INTEGER, text TEXT, PRIMARY KEY(surah, ayah))")
        hafs.executemany("INSERT INTO ayat VALUES (?, ?, ?)", [(1, 1, "a"), (1, 2, "b")])
        hafs.commit()
        hafs.close()
        mapping = sqlite3.connect(data / "ayah_mapping.sqlite")
        mapping.execute(
            "CREATE TABLE ayah_hafs_map (edition_id INTEGER, surah INTEGER, ayah INTEGER, hafs_ayah INTEGER)"
        )
        mapping.executemany(
            "INSERT INTO ayah_hafs_map VALUES (?, ?, ?, ?)",
            [(2, 1, 1, 1), (2, 1, 2, 2), (3, 1, 1, 1)],
        )
        mapping.commit()
        mapping.close()

    def test_valid_mapping_and_hafs_targets_pass(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self._fixture(root)
            result = audit(root)
            self.assertEqual(result["status"], "pass")
            self.assertEqual(result["summary"]["row_count"], 3)
            self.assertEqual(result["summary"]["edition_ids"], [2, 3])
            self.assertEqual(result["summary"]["hafs_targets_missing_from_quran_database"], 0)

    def test_missing_hafs_target_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self._fixture(root)
            db = sqlite3.connect(root / "assets/data/ayah_mapping.sqlite")
            db.execute("INSERT INTO ayah_hafs_map VALUES (2, 1, 3, 99)")
            db.commit()
            db.close()
            result = audit(root)
            self.assertEqual(result["status"], "fail")
            self.assertEqual(result["summary"]["hafs_targets_missing_from_quran_database"], 1)

    def test_duplicate_mapping_fails_but_multiple_distinct_targets_are_reported(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self._fixture(root)
            db = sqlite3.connect(root / "assets/data/ayah_mapping.sqlite")
            db.execute("INSERT INTO ayah_hafs_map VALUES (2, 1, 1, 1)")
            db.execute("INSERT INTO ayah_hafs_map VALUES (2, 1, 1, 2)")
            db.commit()
            db.close()
            result = audit(root)
            self.assertEqual(result["status"], "fail")
            self.assertEqual(result["summary"]["duplicate_exact_mapping_groups"], 1)
            self.assertEqual(result["summary"]["source_ayahs_with_multiple_hafs_targets"], 1)

    def test_missing_required_table_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            data = root / "assets/data"
            data.mkdir(parents=True)
            sqlite3.connect(data / "quran.sqlite").execute(
                "CREATE TABLE ayat (surah INTEGER, ayah INTEGER, text TEXT)"
            ).connection.close()
            sqlite3.connect(data / "ayah_mapping.sqlite").close()
            result = audit(root)
            self.assertEqual(result["status"], "fail")
            self.assertIn("missing required table ayah_hafs_map", result["errors"])


if __name__ == "__main__":
    unittest.main()
