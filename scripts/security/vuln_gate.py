#!/usr/bin/env python3
"""ATLAS vulnerability gate: applies supply-chain/vulnerability-scanning/policy.toml to a
Grype JSON report and decides PASS or BLOCK. It changes no scan data: every finding appears
in the report, waived or not.

Usage: vuln_gate.py GRYPE_JSON --policy POLICY_TOML --scope IMAGE_REPO --out-dir DIR [--today YYYY-MM-DD]
Exit:  0 PASS, 1 BLOCK, 2 usage or input error
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import sys
import tomllib
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path

SEVERITY_ORDER = ["Critical", "High", "Medium", "Low", "Negligible", "Unknown"]
REQUIRED_FIELDS = ("id", "package", "scope", "justification", "owner", "created", "expires", "risk_decision")
RISK_DECISIONS = {"accept", "mitigate", "transfer"}


@dataclass
class Finding:
    vuln_id: str
    severity: str
    package: str
    version: str
    pkg_type: str
    fix_state: str
    fixed_in: list[str]
    decision: str = "report"  # report | block | waived
    note: str = ""

    @property
    def unfixed(self) -> bool:
        return self.fix_state != "fixed"


@dataclass
class ExceptionRule:
    raw: dict
    problems: list[str] = field(default_factory=list)
    used: bool = False

    @property
    def key(self) -> tuple[str, str]:
        return (str(self.raw.get("id")), str(self.raw.get("package")))


def load_findings(grype: dict) -> list[Finding]:
    seen: dict[tuple[str, str, str], Finding] = {}
    for m in grype.get("matches", []):
        v, a = m["vulnerability"], m["artifact"]
        sev = v.get("severity") or "Unknown"
        sev = sev if sev in SEVERITY_ORDER else "Unknown"
        f = Finding(
            vuln_id=v["id"], severity=sev, package=a["name"], version=a.get("version", ""),
            pkg_type=a.get("type", ""), fix_state=v.get("fix", {}).get("state", "unknown"),
            fixed_in=v.get("fix", {}).get("versions", []) or [],
        )
        seen.setdefault((f.vuln_id, f.package, f.version), f)  # one row per vuln x package x version
    return sorted(seen.values(), key=lambda f: (SEVERITY_ORDER.index(f.severity), f.vuln_id, f.package))


def validate_exceptions(raw: list[dict], scope: str, today: dt.date, max_days: int) -> list[ExceptionRule]:
    rules = []
    for item in raw:
        rule = ExceptionRule(item)
        missing = [k for k in REQUIRED_FIELDS if not item.get(k)]
        if missing:
            rule.problems.append(f"missing field(s): {', '.join(missing)}")
        created, expires = item.get("created"), item.get("expires")
        if isinstance(expires, dt.date):
            if expires < today:
                rule.problems.append(f"expired on {expires}")
            if isinstance(created, dt.date) and (expires - created).days > max_days:
                rule.problems.append(f"validity exceeds {max_days} days")
        elif expires:
            rule.problems.append("expires must be a TOML date (YYYY-MM-DD)")
        if item.get("risk_decision") and item["risk_decision"] not in RISK_DECISIONS:
            rule.problems.append(f"risk_decision must be one of {sorted(RISK_DECISIONS)}")
        # scope: one image repository, or a list (e.g. the local registry and GHCR names of
        # the same image).
        scopes = item.get("scope") or []
        scopes = [scopes] if isinstance(scopes, str) else list(scopes)
        if scopes and scope not in scopes:
            rule.problems.append(f"out of scope (covers {', '.join(scopes)}, image is {scope})")
        # versions (optional): the exception then covers only these exact package versions, so a
        # waiver written for a patched build cannot silently cover an older, vulnerable one.
        versions = item.get("versions")
        if versions is not None and (not isinstance(versions, list) or not versions
                                     or not all(isinstance(v, str) and v for v in versions)):
            rule.problems.append("versions must be a non-empty list of version strings")
        rules.append(rule)
    return rules


def evaluate(findings: list[Finding], policy: dict, rules: list[ExceptionRule]) -> None:
    block, waivable = set(policy["block_severities"]), set(policy["waivable_severities"])
    by_key: dict[tuple[str, str], list[ExceptionRule]] = {}
    for r in rules:
        by_key.setdefault(r.key, []).append(r)
    for f in findings:
        if f.severity not in block:
            continue
        candidates = by_key.get((f.vuln_id, f.package), [])
        # A valid rule that covers this version wins; otherwise report the first rule's problem.
        covering = [r for r in candidates if not r.problems and
                    (r.raw.get("versions") is None or f.version in r.raw["versions"])]
        rule = covering[0] if covering else (candidates[0] if candidates else None)
        if rule is not None and not rule.problems and rule not in covering:
            f.decision, f.note = "block", f"exception covers versions {rule.raw['versions']}, not {f.version}"
            continue
        if rule is None:
            f.decision = "block"
        elif f.severity not in waivable:
            f.decision, f.note = "block", f"{f.severity} findings cannot be waived"
        elif rule.problems:
            f.decision, f.note = "block", "exception invalid: " + "; ".join(rule.problems)
        else:
            f.decision, f.note = "waived", f"exception by {rule.raw['owner']} until {rule.raw['expires']}"
            rule.used = True


def write_reports(findings, rules, out: Path, meta: dict) -> dict:
    counts = Counter(f.severity for f in findings)
    blocked = [f for f in findings if f.decision == "block"]
    summary = {
        **meta,
        "verdict": "BLOCK" if blocked else "PASS",
        "counts": {s: counts.get(s, 0) for s in SEVERITY_ORDER},
        "unfixed_count": sum(f.unfixed for f in findings),
        "blocking": [vars(f) for f in blocked],
        "waived": [vars(f) for f in findings if f.decision == "waived"],
        "exceptions_ignored": [{"exception": r.raw, "problems": r.problems} for r in rules if r.problems],
        "exceptions_unused": [r.raw for r in rules if not r.problems and not r.used],
    }
    (out / "gate.json").write_text(json.dumps(summary, indent=2, default=str))

    def table(rows):
        lines = ["| Severity | Vulnerability | Package | Installed | Fix | Decision |", "|---|---|---|---|---|---|"]
        for f in rows:
            fix = ", ".join(f.fixed_in) if f.fixed_in else f.fix_state
            lines.append(f"| {f.severity} | {f.vuln_id} | {f.package} ({f.pkg_type}) | {f.version} | {fix} | "
                         f"{f.decision}{' — ' + f.note if f.note else ''} |")
        return "\n".join(lines) if rows else "_none_"

    md = [
        f"# Vulnerability gate — {summary['verdict']}",
        "",
        f"- Image: `{meta['image']}`",
        f"- Scanner: {meta['scanner']} — DB built {meta['db_built']}",
        f"- Evaluated: {meta['evaluated_at']}",
        "",
        "| " + " | ".join(SEVERITY_ORDER) + " | Unfixed |",
        "|" + "---|" * (len(SEVERITY_ORDER) + 1),
        "| " + " | ".join(str(summary["counts"][s]) for s in SEVERITY_ORDER) + f" | {summary['unfixed_count']} |",
        "",
        "## Blocking findings", table(blocked), "",
        "## Waived findings", table([f for f in findings if f.decision == "waived"]), "",
        "## Ignored exceptions",
        "\n".join(f"- `{r.raw.get('id')}` / `{r.raw.get('package')}`: {'; '.join(r.problems)}" for r in rules if r.problems) or "_none_",
        "",
        "## Unfixed findings (no upstream fix yet)", table([f for f in findings if f.unfixed]), "",
        "## All findings", table(findings), "",
    ]
    (out / "gate.md").write_text("\n".join(md))
    return summary


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("grype_json", type=Path)
    ap.add_argument("--policy", type=Path, required=True)
    ap.add_argument("--scope", required=True, help="image repository the scan belongs to")
    ap.add_argument("--image", default="", help="full image reference, for the report")
    ap.add_argument("--out-dir", type=Path, required=True)
    ap.add_argument("--today", type=dt.date.fromisoformat, default=dt.date.today())
    args = ap.parse_args()

    try:
        grype = json.loads(args.grype_json.read_text())
        cfg = tomllib.loads(args.policy.read_text())
        policy = cfg["policy"]
    except (OSError, ValueError, KeyError) as exc:
        print(f"[atlas-gate] ERROR: cannot read inputs: {exc}", file=sys.stderr)
        return 2

    findings = load_findings(grype)
    rules = validate_exceptions(cfg.get("exception", []), args.scope, args.today, policy["max_exception_days"])
    evaluate(findings, policy, rules)
    args.out_dir.mkdir(parents=True, exist_ok=True)
    desc = grype.get("descriptor", {})
    summary = write_reports(findings, rules, args.out_dir, {
        "image": args.image or args.scope,
        "scanner": f"{desc.get('name', 'grype')} {desc.get('version', '?')}",
        "db_built": desc.get("db", {}).get("status", {}).get("built", desc.get("db", {}).get("built", "?")),
        "evaluated_at": dt.datetime.now(dt.UTC).isoformat(timespec="seconds"),
        "today": str(args.today),
    })
    c = summary["counts"]
    print(f"[atlas-gate] {summary['verdict']}: critical={c['Critical']} high={c['High']} medium={c['Medium']} "
          f"low={c['Low']} unfixed={summary['unfixed_count']} blocking={len(summary['blocking'])} "
          f"waived={len(summary['waived'])} ignored_exceptions={len(summary['exceptions_ignored'])}")
    for f in summary["blocking"]:
        print(f"[atlas-gate]   BLOCK {f['severity']:8} {f['vuln_id']:20} {f['package']} {f['version']} {f['note']}")
    return 1 if summary["blocking"] else 0


if __name__ == "__main__":
    sys.exit(main())
