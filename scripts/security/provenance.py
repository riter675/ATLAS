#!/usr/bin/env python3
"""Generate a SLSA v1.0 provenance predicate for a locally built ATLAS image.

HONESTY NOTE: this provenance is written by the same machine that built the image. It
records WHAT was built, from WHICH source and base images, and HOW. But nothing stops the
builder from lying, so on its own it meets at most SLSA Build L1 ("provenance exists").
Build L2/L3 require provenance generated and signed by a hosted, hardened build platform
(GitHub Actions in Phase 6).

Usage: provenance.py --image REPO@sha256:... --commit SHA --dockerfile PATH
                     --started ISO --finished ISO [--source-uri URI] > predicate.json
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import socket
import uuid
from pathlib import Path


def base_images(dockerfile: Path) -> list[dict]:
    deps = []
    for name, ref in re.findall(r"^ARG (\w+_IMAGE)=(\S+)$", dockerfile.read_text(), re.M):
        repo, _, digest = ref.partition("@")
        algo, _, value = digest.partition(":")
        deps.append({"uri": f"pkg:docker/{repo}", "digest": {algo: value}, "name": name})
    return deps


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--image", required=True)
    ap.add_argument("--commit", required=True)
    ap.add_argument("--dockerfile", type=Path, required=True)
    ap.add_argument("--lockfile", type=Path, required=True)
    ap.add_argument("--started", required=True)
    ap.add_argument("--finished", required=True)
    ap.add_argument("--source-uri", default="git+https://github.com/<owner>/ATLAS")
    a = ap.parse_args()

    predicate = {
        "buildDefinition": {
            "buildType": "https://atlas.local/buildtypes/local-docker-build@v1",
            "externalParameters": {
                "source": {"uri": a.source_uri, "digest": {"gitCommit": a.commit}},
                "dockerfile": str(a.dockerfile),
            },
            "internalParameters": {"builder_host": socket.gethostname(), "frontend": "docker buildx (BuildKit)"},
            "resolvedDependencies": [
                {"uri": a.source_uri, "digest": {"gitCommit": a.commit}},
                *base_images(a.dockerfile),
                {
                    "uri": f"file:{a.lockfile}",
                    "digest": {"sha256": hashlib.sha256(a.lockfile.read_bytes()).hexdigest()},
                    "name": "python-dependency-lock",
                },
            ],
        },
        "runDetails": {
            "builder": {"id": f"https://atlas.local/builders/{socket.gethostname()}"},
            "metadata": {
                "invocationId": str(uuid.uuid4()),
                "startedOn": a.started,
                "finishedOn": a.finished,
            },
        },
    }
    print(json.dumps(predicate, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
