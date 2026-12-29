"""Write RELEASE_AUDIT.csv from the audit findings (JSON list) with CSV/formula-injection protection.

Usage: python3 -I scripts/audit_csv.py <findings.json> <out.csv>

Every cell that a spreadsheet would evaluate (leading =, +, -, @, tab, CR, LF, or a full-width variant) is
prefixed with a single quote (OWASP "CSV Injection" recommendation); all cells are quoted and embedded
line breaks are kept inside the quotes.
"""

from __future__ import annotations

import csv
import json
import sys

COLUMNS = [
    "ID", "Category", "Severity", "Title", "Description", "AffectedFile", "CVE", "CWE",
    "Status", "Fix", "TestResult", "RemainingRisk",
]  # fmt: skip
_TRIGGERS = ("=", "+", "-", "@", "\t", "\r", "\n", "\uff1d", "\uff0b", "\uff0d", "\uff20")


def neutralize(value: object) -> str:
    text = "" if value is None else str(value)
    # Leading whitespace does not stop Excel/LibreOffice from evaluating "  =1+1".
    if text.lstrip(" ").startswith(_TRIGGERS) or text.startswith(_TRIGGERS):
        return "'" + text
    return text


def write(findings: list[dict], path: str) -> None:
    with open(path, "w", newline="", encoding="utf-8") as fh:
        writer = csv.writer(fh, quoting=csv.QUOTE_ALL, lineterminator="\r\n")
        writer.writerow(COLUMNS)
        for item in findings:
            writer.writerow([neutralize(item.get(col, "")) for col in COLUMNS])


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8") as fh:
        write(json.load(fh), sys.argv[2])
