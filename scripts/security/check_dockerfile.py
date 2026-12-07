#!/usr/bin/env python3
"""ATLAS Dockerfile policy check: a small, dependency-free gate for the image recipe.

It enforces the container-hardening rules ATLAS relies on before an image is even built.
It is not a replacement for a full linter such as hadolint: it checks only the rules below.

  DF001  every external base image is pinned by digest (@sha256:...)
  DF002  the final stage runs as a non-root USER
  DF003  no ADD from a remote URL (unverified download into the image)
  DF004  no secret-looking value baked into ENV or ARG
  DF005  no "curl|wget ... | sh" remote-script execution
  DF006  no world-writable permissions (chmod 777 / a+w)

Usage: check_dockerfile.py DOCKERFILE [DOCKERFILE ...]   (exit 1 if any violation)
"""

from __future__ import annotations

import re
import sys
from dataclasses import dataclass
from pathlib import Path

SECRET_NAME = re.compile(r"(PASSWORD|PASSWD|SECRET|TOKEN|API_?KEY|PRIVATE_?KEY|ACCESS_?KEY)", re.I)
ROOT_USERS = {"root", "0", "0:0", "root:root"}


@dataclass(frozen=True)
class Violation:
    rule: str
    line: int
    message: str

    def __str__(self) -> str:
        return f"{self.rule} line {self.line}: {self.message}"


def logical_lines(text: str) -> list[tuple[int, str]]:
    """Join backslash continuations and drop comments; keep the starting line number."""
    out: list[tuple[int, str]] = []
    buf, start = "", 0
    for no, raw in enumerate(text.splitlines(), 1):
        line = raw.strip()
        if not buf and (not line or line.startswith("#")):
            continue
        if buf and line.startswith("#"):
            continue
        if not buf:
            start = no
        if line.endswith("\\"):
            buf += line[:-1] + " "
            continue
        out.append((start, buf + line))
        buf = ""
    if buf:
        out.append((start, buf))
    return out


def _expand(value: str, args: dict[str, str]) -> str:
    return re.sub(r"\$\{?(\w+)\}?", lambda m: args.get(m.group(1), m.group(0)), value)


def _kv_pairs(rest: str) -> list[tuple[str, str]]:
    if "=" not in rest.split()[0]:  # legacy "ENV KEY value" form
        key, _, value = rest.partition(" ")
        return [(key, value.strip())]
    return [(k, v.strip("\"'")) for k, v in re.findall(r"(\w+)=(\"[^\"]*\"|'[^']*'|\S*)", rest)]


def check(text: str) -> list[Violation]:
    violations: list[Violation] = []
    args: dict[str, str] = {}
    stages: set[str] = set()
    final_user: str | None = None
    final_from_line = 0

    for no, line in logical_lines(text):
        instr, _, rest = line.partition(" ")
        instr, rest = instr.upper(), rest.strip()

        if instr == "ARG":
            for key, value in _kv_pairs(rest) if "=" in rest else [(rest, "")]:
                args[key] = value
                if value and SECRET_NAME.search(key):
                    violations.append(Violation("DF004", no, f"secret-looking ARG {key} has a default value"))

        elif instr == "FROM":
            parts = rest.split()
            image = _expand(parts[0], args)
            if " AS " in f" {rest.upper()} ":
                stages.add(parts[-1].lower())
            final_user, final_from_line = None, no  # USER does not carry across stages
            if image.lower() in stages or image == "scratch":
                continue
            if "@sha256:" not in image:
                violations.append(Violation("DF001", no, f"base image {image!r} is not pinned by digest"))

        elif instr == "USER":
            final_user = _expand(rest.split()[0], args)

        elif instr == "ADD" and re.search(r"\bhttps?://", rest):
            violations.append(Violation("DF003", no, "ADD from a remote URL; download and verify a checksum instead"))

        elif instr == "ENV":
            for key, value in _kv_pairs(rest):
                if value and SECRET_NAME.search(key):
                    violations.append(Violation("DF004", no, f"secret-looking ENV {key} is baked into the image"))

        elif instr == "RUN":
            if re.search(r"\b(curl|wget)\b[^|;&]*\|\s*(ba|z|da)?sh\b", rest):
                violations.append(Violation("DF005", no, "pipes a remote script into a shell"))
            if re.search(r"\bchmod\s+(-\w+\s+)*(0?777|a\+w|o\+w)\b", rest):
                violations.append(Violation("DF006", no, "world-writable permissions"))

    if final_user is None or final_user.lower() in ROOT_USERS:
        violations.append(
            Violation("DF002", final_from_line, f"final stage runs as root (USER {final_user or 'not set'})")
        )
    return violations


def main(paths: list[str]) -> int:
    if not paths:
        print(__doc__)
        return 2
    failed = False
    for path in paths:
        found = check(Path(path).read_text(encoding="utf-8"))
        status = "FAIL" if found else "PASS"
        print(f"[{status}] {path}")
        for v in found:
            print(f"    {v}")
        failed |= bool(found)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
