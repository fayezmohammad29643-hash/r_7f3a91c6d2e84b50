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
        hafs.execute("CREATE TABLE ayat (surah INTEGER, ayah INTEGER, text TEXT, juz INTEGER, PRIMARY KEY(surah, ayah))")
        hafs.executemany("INSERT INTO ayat VALUES (?, ?, ?, ?)", [(1, 1, "a", 1), (1, 2, "b", 2)])
        hafs.commit()
        hafs.close()
        mapping = sqlite3.connect(data / "ayah_mapping.sqlite")
        mapping.execute(
            "CREATE TABLE editions (edition_id INTEGER PRIMARY KEY, edition_key TEXT, rawi TEXT, ayah_count INTEGER, reference TEXT)"
        )
        mapping.execute(
            "CREATE TABLE ayah_hafs_map (edition_id INTEGER, surah INTEGER, ayah INTEGER, hafs_ayah INTEGER, PRIMARY KEY (edition_id, surah, ayah, hafs_ayah))"
        )
        mapping.executemany(
            "INSERT INTO editions VALUES (?, ?, ?, ?, ?)",
            [(1, "hafs-6236", "hafs", 1, "hafs-kufi"),
             (2, "warsh-6214", "warsh", 1, "hafs-kufi"),
             (3, "qalun-6214", "qalun", 1, "hafs-kufi"),
             (4, "douri-6217", "douri", 1, "hafs-kufi")],
        )
        mapping.executemany(
            "INSERT INTO ayah_hafs_map VALUES (?, ?, ?, ?)",
            [(1, 1, 1, 1), (2, 1, 1, 1), (3, 1, 1, 1), (4, 1, 1, 1)],
        )
        mapping.commit()
        mapping.close()

    def _source_fixture(
        self,
        path: Path,
        coordinates: list[tuple[int, int]],
        zero_juz_coordinates: set[tuple[int, int]] | None = None,
    ) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        db = sqlite3.connect(path)
        db.execute(
            "CREATE TABLE ayat (surah INTEGER, ayah INTEGER, page INTEGER, juz INTEGER, text TEXT, PRIMARY KEY(surah, ayah))"
        )
        zero_juz_coordinates = zero_juz_coordinates or set()
        db.executemany(
            "INSERT INTO ayat VALUES (?, ?, 1, ?, 'text')",
            [
                (surah, ayah, 0 if (surah, ayah) in zero_juz_coordinates else 1)
                for surah, ayah in coordinates
            ],
        )
        db.commit()
        db.close()

    def test_source_databases_prove_full_edition_coordinate_coverage(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self._fixture(root)
            source_files = {}
            for edition_id in (2, 3, 4):
                path = root / f"source-{edition_id}.sqlite"
                self._source_fixture(path, [(1, 1)])
                source_files[edition_id] = path
            result = audit(root, source_files=source_files)
            self.assertEqual(result["status"], "pass")
            self.assertEqual(len(result["source_coverage"]), 3)
            self.assertTrue(
                all(item["source_ayahs_missing_mapping"] == 0 for item in result["source_coverage"])
            )
            self.assertTrue(
                all(item["mapping_ayahs_absent_from_source"] == 0 for item in result["source_coverage"])
            )

    def test_zero_juz_is_resolved_from_a_unique_hafs_crosswalk(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self._fixture(root)
            source_files = {}
            for edition_id in (2, 3, 4):
                path = root / f"source-{edition_id}.sqlite"
                self._source_fixture(path, [(1, 1)], zero_juz_coordinates={(1, 1)})
                source_files[edition_id] = path
            result = audit(root, source_files=source_files)
            self.assertEqual(result["status"], "pass")
            for item in result["source_coverage"]:
                self.assertEqual(item["juz_sentinel_rows"], 1)
                self.assertEqual(item["juz_sentinel_resolved"], 1)
                self.assertEqual(item["juz_sentinel_unresolved"], [])

    def test_zero_juz_with_ambiguous_hafs_juz_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self._fixture(root)
            db = sqlite3.connect(root / "assets/data/ayah_mapping.sqlite")
            db.execute("INSERT INTO ayah_hafs_map VALUES (2, 1, 1, 2)")
            db.commit()
            db.close()
            source_files = {}
            for edition_id in (2, 3, 4):
                path = root / f"source-{edition_id}.sqlite"
                self._source_fixture(path, [(1, 1)], zero_juz_coordinates={(1, 1)})
                source_files[edition_id] = path
            result = audit(root, source_files=source_files)
            self.assertEqual(result["status"], "fail")
            warsh = next(item for item in result["source_coverage"] if item["edition_id"] == 2)
            self.assertEqual(warsh["juz_sentinel_unresolved"][0]["mapped_juz_count"], 2)

    def test_source_coordinate_without_mapping_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self._fixture(root)
            source_files = {}
            for edition_id in (2, 3, 4):
                path = root / f"source-{edition_id}.sqlite"
                coordinates = [(1, 1), (1, 2)] if edition_id == 2 else [(1, 1)]
                self._source_fixture(path, coordinates)
                source_files[edition_id] = path
            result = audit(root, source_files=source_files)
            self.assertEqual(result["status"], "fail")
            warsh = next(item for item in result["source_coverage"] if item["edition_id"] == 2)
            self.assertEqual(warsh["source_ayahs_missing_mapping"], 1)

    def test_valid_mapping_and_hafs_targets_pass(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self._fixture(root)
            result = audit(root)
            self.assertEqual(result["status"], "pass")
            self.assertEqual(result["summary"]["row_count"], 4)
            self.assertEqual(result["summary"]["edition_ids"], [1, 2, 3, 4])
            self.assertEqual(result["summary"]["catalog_mismatches"], [])
            self.assertEqual(result["summary"]["catalog_count_mismatches"], [])
            self.assertEqual(result["summary"]["hafs_targets_missing_from_quran_database"], 0)

    def test_pinned_release_hashes_are_enforced_for_remote_inputs(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self._fixture(root)
            result = audit(root, require_pinned_hashes=True)
            self.assertEqual(result["status"], "fail")
            self.assertTrue(any("pinned release" in error for error in result["errors"]))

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

    def test_primary_key_blocks_exact_duplicates_and_multiple_targets_are_reported(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self._fixture(root)
            db = sqlite3.connect(root / "assets/data/ayah_mapping.sqlite")
            with self.assertRaises(sqlite3.IntegrityError):
                db.execute("INSERT INTO ayah_hafs_map VALUES (2, 1, 1, 1)")
            db.execute("INSERT INTO ayah_hafs_map VALUES (2, 1, 1, 2)")
            db.commit()
            db.close()
            result = audit(root)
            self.assertEqual(result["status"], "pass")
            self.assertEqual(result["summary"]["duplicate_exact_mapping_groups"], 0)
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
