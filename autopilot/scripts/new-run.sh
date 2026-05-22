#!/usr/bin/env bash
# new-run.sh — bootstrap a fresh /autopilot run directory
# Usage: new-run.sh "<goal>" "<runroot>" [scope]
# scope = "global" (default) or a repo path; affects state location only

set -euo pipefail

GOAL="${1:?goal required}"
RUNROOT="${2:?runroot required}"
SCOPE="${3:-global}"

# Generate a short, sortable run id (avoid tr|head SIGPIPE under pipefail)
RAND_SUFFIX=$(LC_ALL=C awk 'BEGIN{srand(); for(i=0;i<6;i++) printf "%c", 97+int(rand()*26)}')
RUNID="$(date +%Y%m%d-%H%M%S)-${RAND_SUFFIX}"
RUNDIR="$RUNROOT/$RUNID"

mkdir -p "$RUNDIR"/{inbox/processed,outbox,approvals,artifacts/{research,proposed,capability-gaps},skills-created}

# goal.md
printf '%s\n' "$GOAL" > "$RUNDIR/goal.md"

# plan.md (planner will fill it)
cat > "$RUNDIR/plan.md" <<'EOF'
# Plan

(empty — planner will populate on first iteration)
EOF

# status.json
cat > "$RUNDIR/status.json" <<EOF
{
  "runid": "$RUNID",
  "status": "planning",
  "scope": "$SCOPE",
  "started_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "last_iter_at": null,
  "iterations": 0
}
EOF

# journal.jsonl seed
printf '{"ts":"%s","event":"run_started","runid":"%s","goal_hash":"%s","scope":"%s"}\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  "$RUNID" \
  "$(printf '%s' "$GOAL" | shasum -a 256 | cut -c1-12)" \
  "$SCOPE" \
  > "$RUNDIR/journal.jsonl"

# active-run.txt at the runroot
echo "$RUNID" > "$RUNROOT/active-run.txt"

echo "$RUNDIR"
