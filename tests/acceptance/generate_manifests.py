#!/usr/bin/env python3
"""Generate the admission test manifests from the compliant reference deployment.

Each rejected case changes exactly ONE thing in the reference Deployment, so an admission
denial can be attributed to a single control.

Without arguments: the committed reference run (tests/acceptance/manifests/*.yaml).
With --reference/--out/--signed/...: the manifests for another environment's own digests
(bin/atlas-test passes the values of the current run).

Requires PyYAML (python3-yaml on Ubuntu).
"""

from __future__ import annotations

import argparse
import copy
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]
REFERENCE = ROOT / "infrastructure/kubernetes/atlas-demo/atlas-demo.yaml"
OUT = Path(__file__).parent / "manifests"

UNSIGNED_VULNERABLE = "atlas-registry:5000/atlas-test-vulnerable@sha256:5173ec9e490ff78119fff8e87841c0976287dfa05399a1599f50ec00842ecf1b"
TAMPERED_ATTACKER_SIGNED = "atlas-registry:5000/atlas-demo-api@sha256:7e1882bfd2f9374f3483b47aade8401b988b8d8d458758f5bdce64da2e731a07"
OTHER_REGISTRY = "docker.io/library/nginx@sha256:7fc0fb4af7bf006aeb31aea88069976060f8f0a0a86b667126742cc17f4e31ae"
TAG_REFERENCE = "atlas-registry:5000/atlas-demo-api:0.1.0-6f8564b1f7ac"


def c(d):  # first container
    return d["spec"]["template"]["spec"]["containers"][0]


def pod(d):
    return d["spec"]["template"]["spec"]


def set_image(img):
    return lambda d: c(d).__setitem__("image", img)


def privileged(d):
    # allowPrivilegeEscalation=false together with privileged=true is rejected by the API
    # server's own validation before any webhook runs; drop it so Kyverno sees the request.
    sc = c(d)["securityContext"]
    sc.pop("allowPrivilegeEscalation")
    sc["privileged"] = True


def run_as_root(d):
    pod(d)["securityContext"].update(runAsNonRoot=False, runAsUser=0)


def host_access(d):
    pod(d)["hostNetwork"] = True


def host_path(d):
    pod(d)["volumes"] = [{"name": "host-root", "hostPath": {"path": "/", "type": "Directory"}}]
    c(d)["volumeMounts"] = [{"name": "host-root", "mountPath": "/host", "readOnly": True}]


def no_resources(d):
    c(d).pop("resources")


def add_sys_admin(d):
    c(d)["securityContext"]["capabilities"]["add"] = ["SYS_ADMIN"]


# name -> (scenario, expected, expected policy, description, mutation)
CASES = {
    "a-compliant":            ("A", "ALLOWED",  "",                                 "signed image, compliant spec", None),
    "b-unsigned-image":       ("B", "REJECTED", "atlas-require-signed-images",      "image with no ATLAS signature", set_image(UNSIGNED_VULNERABLE)),
    "c-privileged":           ("C", "REJECTED", "atlas-disallow-privileged",        "privileged: true", privileged),
    "e-tampered-image":       ("E", "REJECTED", "atlas-require-signed-images",      "modified image, signed by an attacker key", set_image(TAMPERED_ATTACKER_SIGNED)),
    "x-run-as-root":          ("X", "REJECTED", "atlas-require-run-as-non-root",    "runAsUser: 0", run_as_root),
    "x-add-capability":       ("X", "REJECTED", "atlas-disallow-privileged",        "capabilities.add: SYS_ADMIN", add_sys_admin),
    "x-host-network":         ("X", "REJECTED", "atlas-disallow-host-access",       "hostNetwork: true", host_access),
    "x-host-path":            ("X", "REJECTED", "atlas-disallow-host-access",       "hostPath volume mounting /", host_path),
    "x-no-resources":         ("X", "REJECTED", "atlas-require-resources",          "no requests/limits", no_resources),
    "x-other-registry":       ("X", "REJECTED", "atlas-restrict-image-registries",  "image from docker.io", set_image(OTHER_REGISTRY)),
    "x-tag-not-digest":       ("X", "REJECTED", "atlas-require-image-digest",       "image by mutable tag", set_image(TAG_REFERENCE)),
}


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--reference", type=Path, default=REFERENCE, help="compliant reference manifest")
    ap.add_argument("--out", type=Path, default=OUT, help="output directory (its *.yaml are replaced)")
    ap.add_argument("--unsigned", default=UNSIGNED_VULNERABLE, help="image with no ATLAS signature")
    ap.add_argument("--tampered", default=TAMPERED_ATTACKER_SIGNED, help="modified image signed by another key")
    ap.add_argument("--tag-ref", default=TAG_REFERENCE, help="the signed image referenced by tag")
    args = ap.parse_args()
    images = {"unsigned": args.unsigned, "tampered": args.tampered, "tag": args.tag_ref}
    for name, ref in images.items():
        if not ref.startswith("atlas-registry:5000/"):
            ap.error(f"--{name}: {ref} is not an in-cluster atlas-registry:5000 reference")

    docs = list(yaml.safe_load_all(args.reference.read_text()))
    deployment = next(d for d in docs if d["kind"] == "Deployment")
    cases = dict(CASES)
    cases["b-unsigned-image"] = (*CASES["b-unsigned-image"][:4], set_image(args.unsigned))
    cases["e-tampered-image"] = (*CASES["e-tampered-image"][:4], set_image(args.tampered))
    cases["x-tag-not-digest"] = (*CASES["x-tag-not-digest"][:4], set_image(args.tag_ref))
    out = args.out
    out.mkdir(parents=True, exist_ok=True)
    for old in out.glob("*.yaml"):
        old.unlink()
    for name, (scenario, expected, policy, desc, mutate) in cases.items():
        d = copy.deepcopy(deployment)
        d["metadata"]["name"] = f"atlas-test-{name}"
        d["metadata"].setdefault("annotations", {}).update({
            "atlas.test/scenario": scenario,
            "atlas.test/expected": expected,
            "atlas.test/expected-policy": policy,
            "atlas.test/description": desc,
        })
        sel = {"app.kubernetes.io/name": f"atlas-test-{name}"}
        d["spec"]["selector"]["matchLabels"] = sel
        d["spec"]["template"]["metadata"]["labels"] = dict(sel)
        d["spec"]["replicas"] = 1
        if mutate:
            mutate(d)
        header = (f"# Scenario {scenario} — expected {expected}"
                  f"{' by ' + policy if policy else ''}: {desc}\n# Generated by tests/acceptance/generate_manifests.py\n")
        (out / f"{name}.yaml").write_text(header + yaml.safe_dump(d, sort_keys=False))
    print(f"wrote {len(cases)} manifests to {out}")


if __name__ == "__main__":
    main()
