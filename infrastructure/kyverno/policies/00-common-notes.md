# ATLAS admission policies (Kyverno v1.20, `policies.kyverno.io/v1`)

The policies use the CEL-based policy types. The legacy `kyverno.io/v1 ClusterPolicy` is deprecated in Kyverno 1.20.

All policies:

- run with `validationActions: [Deny]` and `failurePolicy: Fail`. If Kyverno cannot evaluate a policy (for example because the registry is unreachable), the request is **rejected**, not admitted.
- match Pods on CREATE/UPDATE. Kyverno **autogen** extends them to Deployments, StatefulSets, DaemonSets, Jobs and CronJobs, so a non-compliant Deployment is rejected at `kubectl apply` time instead of failing silently at the ReplicaSet level.
- exclude only the platform namespaces `kube-system`, `kube-public`, `kube-node-lease`, `kyverno` and `local-path-storage`. Every other namespace, including `default`, is enforced.

| File | Control |
|---|---|
| `10-require-signed-images.yaml` | signature by the ATLAS key, plus signed attestations: vulnerability-gate verdict `PASS` and SLSA provenance present |
| `20-restrict-image-registries.yaml` | images only from `atlas-registry:5000/` |
| `30-require-image-digest.yaml` | images referenced by `@sha256:` digest |
| `40-require-run-as-non-root.yaml` | `runAsNonRoot: true`, and no `runAsUser: 0` |
| `50-disallow-privileged.yaml` | no privileged containers, no privilege escalation, drop ALL capabilities, no added capabilities except `NET_BIND_SERVICE` |
| `60-disallow-host-access.yaml` | no hostNetwork/hostPID/hostIPC, no hostPath volumes, no hostPort |
| `70-require-resources.yaml` | CPU and memory requests and limits on every container |
