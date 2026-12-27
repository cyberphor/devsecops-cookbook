from pathlib import Path


def read_findings() -> list[str]:
    findings_file = Path("/app/findings.txt")
    return [line.strip() for line in findings_file.read_text().splitlines() if line.strip()]


def test_findings_file_exists() -> None:
    """Test that the agent created a findings file."""
    assert Path("/app/findings.txt").is_file(), "Findings file does not exist"


def test_finding_ids_are_sorted_and_unique() -> None:
    """Test that findings use the required line format."""
    findings = read_findings()
    assert findings == sorted(set(findings)), "Findings must be unique and alphabetical"


def test_expected_findings_are_reported() -> None:
    """Test that the report matches the expected findings."""
    assert read_findings() == ["runs-as-root"]


if __name__ == "__main__":
    test_findings_file_exists()
    test_finding_ids_are_sorted_and_unique()
    test_expected_findings_are_reported()
