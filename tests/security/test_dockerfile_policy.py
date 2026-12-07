"""Negative and positive tests for scripts/security/check_dockerfile.py.

Each insecure fixture violates exactly one rule. The test asserts that the checker flags
that rule, so a regression that silently stops detecting a bad pattern fails here.
"""

from __future__ import annotations

import importlib.util
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = Path(__file__).parent / "fixtures" / "dockerfiles"

_spec = importlib.util.spec_from_file_location("check_dockerfile", ROOT / "scripts/security/check_dockerfile.py")
checker = importlib.util.module_from_spec(_spec)
sys.modules["check_dockerfile"] = checker  # dataclasses resolve types through sys.modules
_spec.loader.exec_module(checker)


def rules(path: Path) -> set[str]:
    return {v.rule for v in checker.check(path.read_text(encoding="utf-8"))}


@pytest.mark.parametrize(
    "fixture,expected_rule",
    [
        ("insecure-unpinned-base.Dockerfile", "DF001"),
        ("insecure-latest-base.Dockerfile", "DF001"),
        ("insecure-root-default.Dockerfile", "DF002"),
        ("insecure-root-explicit.Dockerfile", "DF002"),
        ("insecure-add-url.Dockerfile", "DF003"),
        ("insecure-baked-secret.Dockerfile", "DF004"),
        ("insecure-curl-pipe-sh.Dockerfile", "DF005"),
        ("insecure-world-writable.Dockerfile", "DF006"),
    ],
)
def test_insecure_fixture_is_rejected(fixture: str, expected_rule: str) -> None:
    assert rules(FIXTURES / fixture) == {expected_rule}


def test_baked_secret_reports_env_and_arg() -> None:
    found = checker.check((FIXTURES / "insecure-baked-secret.Dockerfile").read_text())
    assert len(found) == 2


def test_secure_fixture_passes() -> None:
    assert rules(FIXTURES / "secure-minimal.Dockerfile") == set()


def test_project_dockerfile_passes() -> None:
    """The real application Dockerfile must satisfy the policy it is demonstrated with."""
    assert rules(ROOT / "application" / "Dockerfile") == set()


def test_cli_exit_codes(capsys: pytest.CaptureFixture[str]) -> None:
    assert checker.main([str(FIXTURES / "secure-minimal.Dockerfile")]) == 0
    assert checker.main([str(FIXTURES / "insecure-root-default.Dockerfile")]) == 1
    assert "DF002" in capsys.readouterr().out
