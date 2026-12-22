#!/usr/bin/env bash
# ATLAS — open an issue, or comment on the open one with the same title (no duplicates).
#   GH_TOKEN=... scripts/ci/upsert-issue.sh "<exact title>" <body-file>
# Used by .github/workflows/rescan.yml. Needs the gh CLI (preinstalled on GitHub runners) and a
# token with issues: write. The title is matched exactly among OPEN issues only, so a closed
# issue (problem fixed) is never reopened: a new occurrence opens a new issue.
set -euo pipefail
title=${1:?title required}; body=${2:?body file required}
[[ -f "$body" ]] || { echo "[atlas-issue] ERROR: no body file $body" >&2; exit 1; }
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"

number=$(gh issue list --repo "$GITHUB_REPOSITORY" --state open --limit 100 --json number,title \
          | jq -r --arg t "$title" '[.[] | select(.title == $t)][0].number // empty')
if [[ -n "$number" ]]; then
  gh issue comment "$number" --repo "$GITHUB_REPOSITORY" --body-file "$body" >/dev/null
  echo "[atlas-issue] commented on #$number: $title"
else
  url=$(gh issue create --repo "$GITHUB_REPOSITORY" --title "$title" --body-file "$body")
  echo "[atlas-issue] opened $url"
fi
