#!/usr/bin/env bash
# ATLAS — host firewall and Docker daemon defaults for atlas-node-01. Idempotent.
#   ssh atlasadmin@<vm-ip> 'bash -s' < scripts/setup/configure-firewall.sh
#
# Design (see docs/installation/ATLAS_ENGINEERING_ENVIRONMENT.md, section 3):
# - ufw filters INBOUND traffic to the VM itself: deny by default, SSH only from the
#   VMware NAT subnet (the Windows host), rate-limited.
# - Docker inserts its own FORWARD rules (DOCKER-USER, DOCKER-FORWARD) ahead of ufw's, so a
#   port published on 0.0.0.0 would bypass ufw. Instead of fighting that, the daemon's
#   default bind address is set to 127.0.0.1: published ports are local-only unless a
#   deployment explicitly asks for another address. kind binds its API server to 127.0.0.1.
set -euo pipefail

SSH_SOURCE_CIDR="${ATLAS_SSH_SOURCE_CIDR:-192.168.173.0/24}"
log()  { printf '[atlas-firewall] %s\n' "$*"; }
fail() { printf '[atlas-firewall] ERROR: %s\n' "$*" >&2; exit 1; }

sudo -n true 2>/dev/null || fail "non-interactive sudo is required."

# Lockout guard: the current SSH client must be inside the allowed source range.
client_ip=${SSH_CONNECTION%% *}
python3 - "$client_ip" "$SSH_SOURCE_CIDR" <<'PY' || fail "SSH client $client_ip is outside $SSH_SOURCE_CIDR; refusing to lock you out."
import ipaddress, sys
sys.exit(0 if ipaddress.ip_address(sys.argv[1]) in ipaddress.ip_network(sys.argv[2]) else 1)
PY

# --- Docker daemon defaults ---------------------------------------------------------------
desired_daemon=$(cat <<'EOF'
{
  "ip": "127.0.0.1",
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" },
  "live-restore": true
}
EOF
)
if [[ "$(sudo cat /etc/docker/daemon.json 2>/dev/null)" != "$desired_daemon" ]]; then
  printf '%s\n' "$desired_daemon" | sudo tee /etc/docker/daemon.json >/dev/null
  sudo dockerd --validate --config-file /etc/docker/daemon.json >/dev/null || fail "daemon.json is invalid"
  sudo systemctl restart docker
  log "Docker daemon defaults applied."
else
  log "Docker daemon defaults already applied."
fi

# --- ufw ----------------------------------------------------------------------------------
command -v ufw >/dev/null || { sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q ufw >/dev/null; log "ufw installed."; }
sudo ufw default deny incoming  >/dev/null
sudo ufw default allow outgoing >/dev/null
sudo ufw limit from "$SSH_SOURCE_CIDR" to any port 22 proto tcp comment 'ATLAS: SSH from host (NAT subnet)' >/dev/null
sudo ufw --force enable >/dev/null
sudo ufw status verbose
