# Admission test results

- Date: 2026-12-08T01:23:04Z
- Cluster: kind-atlas, server v1.37.0
- Reference workload: build/deploy/atlas-demo.yaml (image atlas-registry:5000/atlas-demo-api@sha256:c6883dda8bdd9d688fc07c8e614f6bcd2d49a3c7f1d166b442d572e69bf7b47c)
- Test manifests: build/acceptance/manifests
- Kyverno: reg.kyverno.io/kyverno/kyverno:v1.20.0

| Case | Scenario | Expected | Actual | Expected policy | Denying policy (from API server) | Result |
|---|---|---|---|---|---|---|
| atlas-demo-api (reference) | A | ALLOWED + Ready + /health | ALLOWED, health={"status":"ok"} | — | — | OK |
| a-compliant | A | ALLOWED | ALLOWED | — | — | OK |
| b-unsigned-image | B | REJECTED | REJECTED | atlas-require-signed-images | atlas-require-signed-images | OK |
| c-privileged | C | REJECTED | REJECTED | atlas-disallow-privileged | atlas-disallow-privileged | OK |
| e-tampered-image | E | REJECTED | REJECTED | atlas-require-signed-images | atlas-require-signed-images | OK |
| x-add-capability | X | REJECTED | REJECTED | atlas-disallow-privileged | atlas-disallow-privileged | OK |
| x-host-network | X | REJECTED | REJECTED | atlas-disallow-host-access | atlas-disallow-host-access | OK |
| x-host-path | X | REJECTED | REJECTED | atlas-disallow-host-access | atlas-disallow-host-access | OK |
| x-no-resources | X | REJECTED | REJECTED | atlas-require-resources | atlas-require-resources | OK |
| x-other-registry | X | REJECTED | REJECTED | atlas-restrict-image-registries | atlas-restrict-image-registries | OK |
| x-run-as-root | X | REJECTED | REJECTED | atlas-require-run-as-non-root | atlas-require-run-as-non-root | OK |
| x-tag-not-digest | X | REJECTED | REJECTED | atlas-require-image-digest | atlas-require-image-digest | OK |

**All expectations met.**
