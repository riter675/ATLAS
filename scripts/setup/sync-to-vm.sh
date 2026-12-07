#!/usr/bin/env bash
# ATLAS — copy the working tree (tracked + untracked, minus .gitignore'd files) to the VM.
# Runs on the Windows host in Git Bash. One-way: the host repository is the source of truth.
#   scripts/setup/sync-to-vm.sh [user@host] [remote_dir]
set -euo pipefail

TARGET="${1:-${ATLAS_VM:-atlasadmin@192.168.173.130}}"
REMOTE_DIR="${2:-atlas}"
KEY="${ATLAS_SSH_KEY:-$HOME/.ssh/atlas_ed25519}"

cd "$(git rev-parse --show-toplevel)"
git ls-files -z --cached --others --exclude-standard \
  | tar --null -T - -cf - \
  | ssh -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes "$TARGET" \
      "set -e; rm -rf '$REMOTE_DIR.new'; mkdir -p '$REMOTE_DIR.new'; tar -xf - -C '$REMOTE_DIR.new'; rm -rf '$REMOTE_DIR'; mv '$REMOTE_DIR.new' '$REMOTE_DIR'; echo \"synced \$(find '$REMOTE_DIR' -type f | wc -l) files to ~/$REMOTE_DIR\""
