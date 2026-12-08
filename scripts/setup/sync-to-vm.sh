#!/usr/bin/env bash
# ATLAS — copy the working tree (tracked + untracked, minus .gitignore'd files) to the VM.
# Runs on the Windows host in Git Bash. One-way: the host repository is the source of truth.
#   scripts/setup/sync-to-vm.sh [user@host] [remote_dir]
# Files deleted on the host disappear on the VM. Outputs generated ON the VM (build/,
# .atlas-last-*) are preserved across syncs. The copy has no .git, so the source commit is
# written to .atlas-source (commit SHA, commit date, dirty flag) for build-image.sh.
set -euo pipefail

TARGET="${1:-${ATLAS_VM:-atlasadmin@192.168.173.130}}"
REMOTE_DIR="${2:-atlas}"
KEY="${ATLAS_SSH_KEY:-$HOME/.ssh/atlas_ed25519}"

# Runs on the VM; reads the tar stream on stdin.
read -r -d '' REMOTE_SCRIPT <<'REMOTE' || true
set -euo pipefail
dir=$1; new="$dir.new"; source_info=$2
rm -rf "$new"; mkdir -p "$new"
tar -xf - -C "$new"
printf '%s
' "$source_info" > "$new/.atlas-source"
if [[ -d "$dir" ]]; then
  for keep in build .atlas-last-image .atlas-last-ref; do
    if [[ -e "$dir/$keep" ]]; then mv "$dir/$keep" "$new/$keep"; fi
  done
fi
rm -rf "$dir"; mv "$new" "$dir"
echo "synced $(find "$dir" -type f -not -path "$dir/build/*" | wc -l) files to ~/$dir (VM-generated outputs preserved)"
REMOTE

cd "$(git rev-parse --show-toplevel)"
dirty=false; [[ -z "$(git status --porcelain)" ]] || dirty=true
source_info="commit=$(git rev-parse HEAD)
commit_date=$(git show -s --format=%cI HEAD)
dirty=$dirty"
git ls-files -z --cached --others --exclude-standard \
  | tar --null -T - -cf - \
  | ssh -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes "$TARGET" \
      "bash -c $(printf '%q' "$REMOTE_SCRIPT") _ $(printf '%q' "$REMOTE_DIR") $(printf '%q' "$source_info")"
