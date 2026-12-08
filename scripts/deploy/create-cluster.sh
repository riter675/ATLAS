#!/usr/bin/env bash
# ATLAS — create the local kind cluster and connect it to the local registry. Idempotent.
#   scripts/deploy/create-cluster.sh
#
# Image naming: inside the cluster, images are referenced as atlas-registry:5000/<repo>@sha256:...
# The same registry is reachable from the VM as localhost:5001. A digest is a property of
# the content, not of the hostname, so signatures and attestations stored next to the image
# are found under both names.
set -euo pipefail
ATLAS_TOOL=atlas-cluster
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require kind kubectl docker

CLUSTER=atlas
REG_NAME=atlas-registry
REG_INTERNAL="${REG_NAME}:5000"

bash "$ATLAS_ROOT/scripts/setup/start-registry.sh"

if grep -qx "$CLUSTER" < <(kind get clusters 2>/dev/null); then
  log "cluster '$CLUSTER' already exists"
else
  log "creating cluster '$CLUSTER' (this pulls the node image the first time)"
  kind create cluster --config "$ATLAS_ROOT/infrastructure/kind/atlas-cluster.yaml" --wait 180s
fi

# Registry on the kind network (DNS name "atlas-registry" for nodes and pods).
if [[ "$(docker inspect -f '{{json .NetworkSettings.Networks.kind}}' "$REG_NAME")" == "null" ]]; then
  docker network connect kind "$REG_NAME"
  log "registry connected to the kind network"
fi

# containerd: HTTPS to the internal registry name, verified against the ATLAS CA only.
CA="$ATLAS_KEY_DIR/registry-tls/ca.crt"
[[ -f "$CA" ]] || fail "registry CA missing: run scripts/setup/init-registry-tls.sh"
for node in $(kind get nodes --name "$CLUSTER"); do
  d="/etc/containerd/certs.d/${REG_INTERNAL}"
  docker exec "$node" mkdir -p "$d"
  docker exec -i "$node" tee "$d/ca.crt" < "$CA" >/dev/null
  printf '[host."https://%s"]\n  capabilities = ["pull", "resolve"]\n  ca = "%s/ca.crt"\n' "$REG_INTERNAL" "$d" \
    | docker exec -i "$node" tee "$d/hosts.toml" >/dev/null
done
log "nodes configured to pull from https://${REG_INTERNAL} (pull/resolve only, ATLAS CA)"

# Advertise the registry to cluster tooling (KEP-1755 convention).
kubectl apply -f - >/dev/null <<EOF
apiVersion: v1
kind: ConfigMap
metadata:
  name: local-registry-hosting
  namespace: kube-public
data:
  localRegistryHosting.v1: |
    host: "localhost:5001"
    hostFromClusterNetwork: "${REG_INTERNAL}"
EOF

kubectl get nodes -o wide
log "API server: $(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')"
