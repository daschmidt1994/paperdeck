"""Tests for scripts/audit_csv.py: python3 -I -m unittest discover -s scripts -p 'test_audit_csv.py'"""

import csv
import importlib.util
import tempfile
import unittest
from pathlib import Path

_spec = importlib.util.spec_from_file_location("audit_csv", Path(__file__).with_name("audit_csv.py"))
audit_csv = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(audit_csv)


class NeutralizeTests(unittest.TestCase):
    def test_formula_triggers_are_prefixed(self):
        for raw in ["=HYPERLINK(\"http://x\")", "+1", "-2+3", "@SUM(A1)", "\tx", "\r=1", "  =1+1", "\uff1d1"]:
            self.assertTrue(audit_csv.neutralize(raw).startswith("'"), raw)

    def test_plain_values_are_unchanged(self):
        for raw in ["P1", "CWE-79", "app/lib/x.dart:12", "", "Fixed – a=b"]:
            self.assertEqual(audit_csv.neutralize(raw), raw)

    def test_round_trip_keeps_columns_and_newlines(self):
        rows = [{"ID": "A-1", "Title": "=cmd|' /C calc'!A0", "Description": "line 1\nline 2, with comma"}]
        with tempfile.TemporaryDirectory() as d:
            out = Path(d) / "x.csv"
            audit_csv.write(rows, str(out))
            with out.open(newline="", encoding="utf-8") as fh:
                read = list(csv.reader(fh))
        self.assertEqual(read[0], audit_csv.COLUMNS)
        self.assertEqual(len(read[1]), len(audit_csv.COLUMNS))
        self.assertEqual(read[1][3], "'=cmd|' /C calc'!A0")
        self.assertEqual(read[1][4], "line 1\nline 2, with comma")


if __name__ == "__main__":
    unittest.main()
