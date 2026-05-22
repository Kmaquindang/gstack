#!/usr/bin/env bash
# poll-inbox.sh — drain the inbox and return JSON of unprocessed messages
# Usage: poll-inbox.sh <run-dir>
#
# Triggers tg-poll.sh first to pull any new Telegram messages, then enumerates
# all *.txt files in <run-dir>/inbox/ (excluding processed/) and returns JSON.
# Does NOT move files to processed/ — orchestrator does that after handling.

set -euo pipefail

RUNDIR="${1:?run-dir required}"
INBOX="$RUNDIR/inbox"

if [[ ! -d "$INBOX" ]]; then
  echo "[]"
  exit 0
fi

# Pull Telegram (best effort)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$SCRIPT_DIR/tg-poll.sh" "$RUNDIR" >/dev/null 2>&1 || true

# Enumerate inbox files (excluding processed/) — portable to bash 3.2 (macOS)
FILES=()
while IFS= read -r f; do
  [[ -n "$f" ]] && FILES+=("$f")
done < <(find "$INBOX" -maxdepth 1 -type f -name '*.txt' 2>/dev/null | sort)

if [[ ${#FILES[@]} -eq 0 ]]; then
  echo "[]"
  exit 0
fi

# Build JSON: [{ "path": ..., "name": ..., "kind": ..., "body": ... }]
RESULT="["
FIRST=1
for f in "${FILES[@]}"; do
  NAME=$(basename "$f")
  # Classify by filename prefix
  case "$NAME" in
    approve-*) KIND="approval" ;;
    tg-*)      KIND="telegram_text" ;;
    cmd-*)     KIND="command" ;;
    email-*)   KIND="email" ;;
    cc-*)      KIND="cc_chat" ;;
    *)         KIND="other" ;;
  esac
  BODY=$(cat "$f" 2>/dev/null | head -c 4000)

  if [[ $FIRST -eq 0 ]]; then
    RESULT+=","
  fi
  FIRST=0
  RESULT+=$(jq -n --arg p "$f" --arg n "$NAME" --arg k "$KIND" --arg b "$BODY" \
    '{path:$p, name:$n, kind:$k, body:$b}')
done
RESULT+="]"

echo "$RESULT"
