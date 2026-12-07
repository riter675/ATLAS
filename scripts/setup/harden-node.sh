#!/usr/bin/env bash
# ATLAS — baseline hardening of atlas-node-01 (Ubuntu Server 24.04 LTS).
# Idempotent: every step checks the current state before changing it.
# Run as the admin user, which must have sudo rights:
#   ssh atlasadmin@<vm-ip> 'bash -s' < scripts/setup/harden-node.sh
set -euo pipefail

TIMEZONE="${ATLAS_TIMEZONE:-Europe/Paris}"
ADMIN_USER="${ATLAS_ADMIN_USER:-$(id -un)}"
SSHD_DROPIN=/etc/ssh/sshd_config.d/10-atlas-hardening.conf

log()  { printf '[atlas-harden] %s\n' "$*"; }
fail() { printf '[atlas-harden] ERROR: %s\n' "$*" >&2; exit 1; }

sudo -n true 2>/dev/null || fail "sudo requires a password; this script needs non-interactive sudo."

# 1. Refuse to lock ourselves out: an authorized key must exist before password login is disabled.
[[ -s "$HOME/.ssh/authorized_keys" ]] || fail "$HOME/.ssh/authorized_keys is empty; install a key before hardening SSH."

# 2. SSH: key-only, no root, only the admin user.
# sshd keeps the FIRST value it reads for each keyword, and drop-ins are read in lexical
# order, so 10-* takes precedence over the installer's 50-cloud-init.conf.
desired_sshd=$(cat <<EOF
# Managed by ATLAS scripts/setup/harden-node.sh
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
PubkeyAuthentication yes
AuthenticationMethods publickey
AllowUsers ${ADMIN_USER}
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
AllowAgentForwarding no
EOF
)
if [[ "$(sudo cat "$SSHD_DROPIN" 2>/dev/null)" != "$desired_sshd" ]]; then
  printf '%s\n' "$desired_sshd" | sudo tee "$SSHD_DROPIN" >/dev/null
  sudo chmod 600 "$SSHD_DROPIN"
  sudo sshd -t || { sudo rm -f "$SSHD_DROPIN"; fail "sshd config test failed; drop-in removed."; }
  sudo systemctl reload ssh
  log "SSH hardened and reloaded (existing sessions are kept)."
else
  log "SSH already hardened."
fi
sudo sshd -T | grep -Ei '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin|pubkeyauthentication|authenticationmethods|allowusers|maxauthtries) '

# 3. Disk: give the root LV all free space in the volume group (online, ext4).
root_lv=$(findmnt -no SOURCE /)
vg=$(sudo lvs --noheadings -o vg_name "$root_lv" | tr -d ' ')
free_pe=$(sudo vgs --noheadings -o vg_free_count "$vg" | tr -d ' ')
if (( free_pe > 0 )); then
  sudo lvextend -r -l +100%FREE "$root_lv"
  log "Root LV extended."
else
  log "Root LV already uses the whole VG."
fi
df -h /

# 4. Timezone.
if [[ "$(timedatectl show -p Timezone --value)" != "$TIMEZONE" ]]; then
  sudo timedatectl set-timezone "$TIMEZONE"
fi
timedatectl | grep -E 'Time zone|synchronized'

# 5. Updates (unattended-upgrades stays enabled for security updates).
export DEBIAN_FRONTEND=noninteractive
sudo -E apt-get update -q
sudo -E apt-get -y -q -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade
sudo -E apt-get -y -q autoremove --purge
systemctl is-enabled unattended-upgrades
if [[ -f /var/run/reboot-required ]]; then
  log "REBOOT REQUIRED: $(tr '\n' ' ' < /var/run/reboot-required.pkgs 2>/dev/null)"
else
  log "No reboot required."
fi
