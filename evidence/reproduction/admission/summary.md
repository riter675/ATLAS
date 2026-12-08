# Admission test results

- Date: 2026-12-08T01:20:53Z
- Cluster: kind-atlas, server v1.37.0
- Reference workload: build/deploy/atlas-demo.yaml (image atlas-registry:5000/atlas-demo-api@sha256:e0296a5f6fee1179b9e9ec3414e24bb4fd10c6e04fe3f0f5496834f65ad568c4)
- Test manifests: build/acceptance/manifests
- Kyverno: reg.kyverno.io/kyverno/kyverno:v1.20.0

| Case | Scenario | Expected | Actual | Expected policy | Denying policy (from API server) | Result |
|---|---|---|---|---|---|---|
| atlas-demo-api (reference) | A | ALLOWED + Ready + /health | ALLOWED, health={"status":"ok"} | — | — | OK |
| a-compliant | A | ALLOWED | ALLOWED | — | — | OK |
| b-unsigned-image | B | REJECTED | REJECTED | atlas-require-signed-images | atlas-repro,atlas-require-signed-images | OK |
| c-privileged | C | REJECTED | REJECTED | atlas-disallow-privileged | atlas-disallow-privileged,atlas-repro | OK |
| e-tampered-image | E | REJECTED | REJECTED | atlas-require-signed-images | atlas-repro,atlas-require-signed-images | OK |
| x-add-capability | X | REJECTED | REJECTED | atlas-disallow-privileged | atlas-disallow-privileged,atlas-repro | OK |
| x-host-network | X | REJECTED | REJECTED | atlas-disallow-host-access | atlas-disallow-host-access,atlas-repro | OK |
| x-host-path | X | REJECTED | REJECTED | atlas-disallow-host-access | atlas-disallow-host-access,atlas-repro | OK |
| x-no-resources | X | REJECTED | REJECTED | atlas-require-resources | atlas-repro,atlas-require-resources | OK |
| x-other-registry | X | REJECTED | REJECTED | atlas-restrict-image-registries | atlas-repro,atlas-restrict-image-registries | OK |
| x-run-as-root | X | REJECTED | REJECTED | atlas-require-run-as-non-root | atlas-repro,atlas-require-run-as-non-root | OK |
| x-tag-not-digest | X | REJECTED | REJECTED | atlas-require-image-digest | atlas-repro,atlas-require-image-digest | OK |

**All expectations met.**
