#!/bin/bash
set -eu
mkdir -p /logs/verifier
python3 -I - <<'PY'
"""Score the report against the fixed Dockerfile fixture."""

import json
from pathlib import Path

EXPECTED = {
    ("latest-base", "maintainability", 6),
    ("split-apt", "maintainability", 9),
    ("local-add", "maintainability", 11),
    ("world-writable", "security", 12),
    ("root-runtime", "security", 13),
    ("shell-cmd", "maintainability", 14),
}


def unique_keys(pairs: list[tuple[str, object]]) -> dict[str, object]:
    """Reject ambiguous JSON objects before duplicate fields disappear."""
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("Duplicate key")
    return result


def matches(report: object) -> bool:
    """Check the complete set of findings, independent of ordering."""
    if not isinstance(report, dict) or report.keys() != {"findings"}:
        return False
    findings = report["findings"]
    if not isinstance(findings, list) or len(findings) != len(EXPECTED):
        return False
    actual = set()
    for item in findings:
        if not isinstance(item, dict) or item.keys() != {"id", "category", "line"}:
            return False
        if not isinstance(item["id"], str) or not isinstance(item["category"], str):
            return False
        if type(item["line"]) is not int:
            return False
        actual.add((item["id"], item["category"], item["line"]))
    return actual == EXPECTED


try:
    text = Path("/artifacts/review.json").read_text(encoding="utf-8")
    passed = matches(json.loads(text, object_pairs_hook=unique_keys))
except (OSError, ValueError, RecursionError):
    passed = False
Path("/logs/verifier/reward.txt").write_text("1\n" if passed else "0\n")
PY
