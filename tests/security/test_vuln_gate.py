"""Unit tests for the vulnerability gate policy (scripts/security/vuln_gate.py)."""

from __future__ import annotations

import datetime as dt
import importlib.util
import json
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
GATE = ROOT / "scripts/security/vuln_gate.py"
_spec = importlib.util.spec_from_file_location("vuln_gate", GATE)
gate = importlib.util.module_from_spec(_spec)
sys.modules["vuln_gate"] = gate
_spec.loader.exec_module(gate)

SCOPE = "localhost:5001/atlas-demo-api"
TODAY = dt.date(2026, 12, 8)
POLICY = {"block_severities": ["Critical", "High"], "waivable_severities": ["High"], "max_exception_days": 90}


def match(vid: str, sev: str, pkg: str = "libfoo", fix: str = "fixed", version: str = "1.0") -> dict:
    return {
        "vulnerability": {"id": vid, "severity": sev, "fix": {"state": fix, "versions": ["2.0"] if fix == "fixed" else []}},
        "artifact": {"name": pkg, "version": version, "type": "deb"},
    }


def exception(**over) -> dict:
    base = {
        "id": "CVE-2026-0002", "package": "libfoo", "scope": SCOPE, "justification": "not reachable",
        "owner": "security-team", "created": dt.date(2026, 12, 1), "expires": dt.date(2027, 1, 31),
        "risk_decision": "accept",
    }
    base.update(over)
    return base


def run(matches: list[dict], exceptions: list[dict] | None = None) -> dict[str, str]:
    findings = gate.load_findings({"matches": matches})
    rules = gate.validate_exceptions(exceptions or [], SCOPE, TODAY, POLICY["max_exception_days"])
    gate.evaluate(findings, POLICY, rules)
    return {f.vuln_id: f.decision for f in findings}


def test_critical_blocks() -> None:
    assert run([match("CVE-2026-0001", "Critical")]) == {"CVE-2026-0001": "block"}


def test_high_without_exception_blocks() -> None:
    assert run([match("CVE-2026-0002", "High")]) == {"CVE-2026-0002": "block"}


def test_medium_and_low_only_report() -> None:
    decisions = run([match("CVE-2026-0003", "Medium"), match("CVE-2026-0004", "Low"), match("X", "Negligible")])
    assert set(decisions.values()) == {"report"}


def test_valid_exception_waives_high() -> None:
    assert run([match("CVE-2026-0002", "High")], [exception()]) == {"CVE-2026-0002": "waived"}


def test_critical_cannot_be_waived() -> None:
    assert run([match("CVE-2026-0002", "Critical")], [exception()]) == {"CVE-2026-0002": "block"}


@pytest.mark.parametrize(
    "override",
    [
        {"expires": dt.date(2026, 12, 7)},          # expired yesterday
        {"scope": "localhost:5001/other-image"},    # wrong image
        {"owner": ""},                              # missing owner
        {"justification": ""},                      # missing justification
        {"risk_decision": "ignore"},                # not an allowed decision
        {"expires": dt.date(2027, 6, 1)},           # longer than 90 days
        {"versions": []},                           # empty version list
        {"versions": "1.0"},                        # not a list
        {"scope": ["ghcr.io/x/atlas-demo-api"]},    # list that does not name this image
    ],
)
def test_invalid_exception_does_not_waive(override: dict) -> None:
    assert run([match("CVE-2026-0002", "High")], [exception(**override)]) == {"CVE-2026-0002": "block"}


def test_exception_only_covers_its_own_package() -> None:
    assert run([match("CVE-2026-0002", "High", pkg="libbar")], [exception()]) == {"CVE-2026-0002": "block"}


def test_unfixed_findings_are_identified() -> None:
    findings = gate.load_findings({"matches": [match("A", "Low", fix="not-fixed"), match("B", "Low")]})
    assert [f.vuln_id for f in findings if f.unfixed] == ["A"]


def test_duplicate_matches_are_counted_once() -> None:
    assert len(gate.load_findings({"matches": [match("A", "High"), match("A", "High")]})) == 1


def test_cli_exit_codes_and_reports(tmp_path: Path) -> None:
    report = tmp_path / "grype.json"
    policy = tmp_path / "policy.toml"
    policy.write_text('[policy]\nblock_severities=["Critical","High"]\nwaivable_severities=["High"]\nmax_exception_days=90\n')

    def cli(matches: list[dict]) -> int:
        report.write_text(json.dumps({"matches": matches, "descriptor": {"name": "grype", "version": "test"}}))
        return subprocess.run(
            [sys.executable, str(GATE), str(report), "--policy", str(policy), "--scope", SCOPE,
             "--out-dir", str(tmp_path / "out"), "--today", "2026-12-08"],
            capture_output=True, text=True,
        ).returncode

    assert cli([match("CVE-1", "Medium")]) == 0
    assert json.loads((tmp_path / "out/gate.json").read_text())["verdict"] == "PASS"
    assert cli([match("CVE-2", "Critical")]) == 1
    assert "BLOCK" in (tmp_path / "out/gate.md").read_text()


def test_exception_scope_may_list_several_repositories() -> None:
    rule = exception(scope=["ghcr.io/x/atlas-demo-api", SCOPE])
    assert run([match("CVE-2026-0002", "High")], [rule]) == {"CVE-2026-0002": "waived"}


def test_versioned_exception_covers_only_listed_versions() -> None:
    rule = exception(versions=["2.44-r39"])
    assert run([match("CVE-2026-0002", "High", version="2.44-r39")], [rule]) == {"CVE-2026-0002": "waived"}
    findings = gate.load_findings({"matches": [match("CVE-2026-0002", "High", version="2.44-r32")]})
    gate.evaluate(findings, POLICY, gate.validate_exceptions([rule], SCOPE, TODAY, 90))
    assert findings[0].decision == "block" and "not 2.44-r32" in findings[0].note


def test_a_valid_rule_wins_over_an_invalid_duplicate() -> None:
    rules = [exception(scope="localhost:5001/other-image"), exception()]
    assert run([match("CVE-2026-0002", "High")], rules) == {"CVE-2026-0002": "waived"}
