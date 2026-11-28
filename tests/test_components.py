import json
import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile, ZipInfo


class ComponentTests(unittest.TestCase):
    def test_import_keeps_positions_and_column_types(self):
        from minitab_compatible.worksheet import load_workbook

        with tempfile.TemporaryDirectory() as directory:
            source = write_sample(Path(directory) / "small.mwx")
            original = source.read_bytes()
            sheet, = load_workbook(source).sheets
            self.assertEqual(sheet.name, "Example")
            self.assertEqual(sheet.row_count, 3)
            self.assertEqual(sheet.numeric("Height"), (1.0, None, 3.0))
            self.assertEqual(sheet.column("C2").values, (45000.0, 45001.0, None))
            self.assertEqual(sheet.column("C2").kind, "datetime_serial")
            self.assertEqual(sheet.column("Label").values, ("first", "", None))
            with self.assertRaisesRegex(ValueError, "numeric"):
                sheet.numeric("C2")
            self.assertEqual(source.read_bytes(), original)

    def test_rejects_unsafe_archive_members(self):
        from minitab_compatible.worksheet import load_workbook

        symlink = ZipInfo("alias")
        symlink.create_system = 3
        symlink.external_attr = (stat.S_IFLNK | 0o777) << 16
        for member in ("../escape", "//absolute", "C:/drive", "name\\part",
                       "sheets/0/sheet.json", symlink):
            with self.subTest(member=member), tempfile.TemporaryDirectory() as directory:
                source = write_sample(Path(directory) / "unsafe.mwx")
                with ZipFile(source, "a") as archive:
                    archive.writestr(member, b"extra")
                with self.assertRaises(ValueError):
                    load_workbook(source)

    def test_imports_sparse_native_column_ids(self):
        from minitab_compatible.worksheet import load_workbook

        with tempfile.TemporaryDirectory() as directory:
            source = write_sample(Path(directory) / "sparse.mwx", native_numbers=(1, 3, 7))
            sheet, = load_workbook(source).sheets
            self.assertEqual(tuple(column.id for column in sheet.columns), ("C1", "C3", "C7"))
            self.assertEqual(sheet.column("C3").kind, "datetime_serial")
            malformed = write_sample(Path(directory) / "duplicate.mwx", native_numbers=(1, 3, 3))
            fallback, = load_workbook(malformed).sheets
            self.assertEqual(tuple(column.id for column in fallback.columns), ("C1", "C2", "C3"))

    def test_reports_corrupt_archive(self):
        from minitab_compatible.worksheet import load_workbook

        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "broken.mwx"
            source.write_bytes(b"corrupt")
            with self.assertRaisesRegex(ValueError, "archive"):
                load_workbook(source)

    def test_cli_reads_sheet_and_runs_one_sample_test(self):
        with tempfile.TemporaryDirectory() as directory:
            source = write_sample(Path(directory) / "small.mwx")
            process = subprocess.run(
                [sys.executable, "-m", "minitab_compatible", "one", str(source),
                 "Height", "--null", "1"],
                capture_output=True, text=True, check=True,
            )
            result = json.loads(process.stdout)["result"]
            self.assertEqual(result["estimate"], 2)
            self.assertEqual(result["samples"][0]["n_missing"], 1)
            self.assertAlmostEqual(result["p_value"], 0.5)

    def test_paired_drops_incomplete_rows(self):
        from minitab_compatible.analysis import paired_t

        result = paired_t([10, None, 7, 8], [6, 2, None, 7])
        self.assertEqual(result["estimate"], 2.5)
        self.assertEqual(result["samples"][0]["n"], 2)
        self.assertEqual(result["samples"][0]["n_missing"], 2)
        with self.assertRaisesRegex(ValueError, "same length"):
            paired_t([1, 2], [1])

    def test_t_inference_edges(self):
        from minitab_compatible.analysis import one_sample_t, two_sample_t

        result = one_sample_t([4, 5, 6], 4, alternative="greater", confidence=0.9)
        self.assertLess(result["p_value"], 0.15)
        self.assertIsNone(result["confidence_interval"][1])
        with self.assertRaisesRegex(ValueError, "variation"):
            one_sample_t([3, 3], 0)
        with self.assertRaisesRegex(ValueError, "observations"):
            one_sample_t([3, None], 0)
        with self.assertRaisesRegex(ValueError, "finite"):
            one_sample_t([1, 2, float("inf")], 0)
        with self.assertRaisesRegex(ValueError, "confidence"):
            one_sample_t([1, 2], 0, confidence=1)
        self.assertEqual(two_sample_t([1, 2, 3], [4, 7], equal_variance=True)["df"], 3)

    def test_capability_preserves_subgroup_boundaries(self):
        from minitab_compatible.analysis import normal_capability

        result = normal_capability([1, 3, None, 8, 10, 12], 3, 0, 14)
        self.assertEqual(result["subgroups"], 2)
        self.assertEqual(result["n"], 5)
        self.assertAlmostEqual(result["sigma_within"], (10 / 3) ** 0.5 / 0.9213177319235613)
        with self.assertRaisesRegex(ValueError, "complete"):
            normal_capability([1, 2, 3], 2, 0, 10)

    def test_nist_numacc4(self):
        from minitab_compatible.analysis import describe

        result = describe([10000000.2] + [10000000.1, 10000000.3] * 500)
        self.assertEqual(result["n"], 1001)
        self.assertAlmostEqual(result["mean"], 10000000.2, delta=1e-8)
        self.assertAlmostEqual(result["stdev"], 0.1, delta=1e-8)


class PublishedSamples(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        root = os.environ.get("MINITAB_SAMPLES")
        if not root:
            raise unittest.SkipTest("set MINITAB_SAMPLES to the official examples directory")
        cls.root = Path(root)

    def sheet(self, filename):
        from minitab_compatible.worksheet import load_workbook
        return load_workbook(self.root / filename).sheets[0]

    def test_family_energy(self):
        from minitab_compatible.analysis import one_sample_t

        result = one_sample_t(self.sheet("FamilyEnergyCost.MWX").numeric("Energy Cost"), 200)
        self.assertEqual(result["samples"][0]["n"], 25)
        self.assertAlmostEqual(result["t"], 4.234075935744192, places=10)
        self.assertAlmostEqual(result["p_value"], 0.00029119707927528613, delta=1e-12)
        self.assertEqual(tuple(round(x, 1) for x in result["confidence_interval"]), (266.9, 394.2))

    def test_hospital_welch(self):
        from minitab_compatible.analysis import two_sample_t

        sheet = self.sheet("HospitalComparison.MWX")
        ratings = sheet.numeric("Rating")
        labels = sheet.column("Hospital").values
        samples = [[value for value, label in zip(ratings, labels, strict=True) if label == name]
                   for name in ("A", "B")]
        result = two_sample_t(*samples)
        self.assertEqual(result["estimate"], 21)
        self.assertAlmostEqual(result["df"], 32.862281230391886, places=9)
        self.assertAlmostEqual(result["t"], 6.310337493465553, places=10)
        self.assertAlmostEqual(result["p_value"], 3.952126263403991e-7, delta=1e-15)
        self.assertEqual(tuple(round(x, 2) for x in result["confidence_interval"]), (14.23, 27.77))

    def test_heart_rate(self):
        from minitab_compatible.analysis import paired_t

        sheet = self.sheet("RestingHeartRate.MWX")
        result = paired_t(sheet.numeric("Before"), sheet.numeric("After"))
        self.assertEqual(result["samples"][0]["n"], 20)
        self.assertAlmostEqual(result["estimate"], 2.2)
        self.assertAlmostEqual(result["t"], 3.023433988284007, places=10)
        self.assertAlmostEqual(result["p_value"], 0.006989193823492983, delta=1e-12)
        self.assertEqual(tuple(round(x, 3) for x in result["confidence_interval"]), (0.677, 3.723))

    def test_piston_capability(self):
        from minitab_compatible.analysis import normal_capability

        result = normal_capability(self.sheet("PistonRingDiameter.MWX").numeric("Diameter"),
                                   5, 73.95, 74.05)
        self.assertEqual((result["n"], result["subgroups"]), (125, 25))
        self.assertAlmostEqual(result["sigma_within"], 0.010050862158511233, delta=1e-12)
        self.assertEqual(tuple(round(result[k], 2) for k in ("cp", "cpk", "pp", "ppk")),
                         (1.66, 1.62, 1.63, 1.60))

    def test_shipping_preserves_column_types_and_flags_saved_output(self):
        from minitab_compatible.worksheet import load_workbook

        workbook = load_workbook(self.root / "Reports.MPX")
        sheet, = workbook.sheets
        self.assertEqual((sheet.name, sheet.row_count, len(sheet.columns)), ("ShippingData", 319, 6))
        self.assertEqual(sheet.column("Arrival").kind, "datetime_serial")
        self.assertEqual(workbook.saved_commands, 2)
        self.assertEqual(workbook.history_entries, 20)
        self.assertTrue(any("graph" in entry for entry in workbook.unsupported))


def write_sample(path, native_numbers=None):
    data = []
    for name, key, values in (("Height", 1, [1, 1.23456e30, 3]),
                              ("Date", 2, [45000, 45001]),
                              ("Label", 3, ["first", ""])):
        key_name = "TextData" if key == 3 else "NumericData"
        body = {key_name: values, "CellCt": len(values), "ColCt": 1,
                "HasTextData": key == 3, "HasNumericData": key != 3}
        data.append({"WorksheetVarBody": {
            "Name": name, "Format": {"Key": key, "Value": {}},
            "VarData": {"Data": 2 if key == 3 else 1, "VarDataBody": body},
        }})
    if native_numbers is not None:
        for column, number in zip(data, native_numbers, strict=True):
            column["VarId"] = {"Variable": 3, "VarId": number}
    with ZipFile(path, "w") as archive:
        archive.writestr("/", "")
        archive.writestr("/sheet_metadata_20.json", json.dumps({
            "Worksheet": {"Name": "Example", "Uri": "/sheets/0/sheet"},
        }))
        archive.writestr("/sheets/0/sheet.json", json.dumps({
            "MaxRows_DEP": 3, "Data": {"Columns": data, "HasDOE": False},
        }))
    return path
