#!/usr/bin/env bash
# tg-poll.sh — poll Telegram getUpdates and write inbox files
# Usage: tg-poll.sh <run-dir>
#
# Reads token from ~/.autopilot/config.json.
# Tracks last update_id at ~/.autopilot/.tg-offset to avoid re-processing.
# Writes one file per new message into <run-dir>/inbox/.

set -euo pipefail

RUNDIR="${1:?run-dir required}"
CONFIG="$HOME/.autopilot/config.json"
OFFSET_FILE="$HOME/.autopilot/.tg-offset"

if [[ ! -f "$CONFIG" ]]; then
  echo "[]"  # No config = no messages
  exit 0
fi

if command -v jq >/dev/null 2>&1; then
  TG_TOKEN="$(jq -r '.telegram.token // empty' "$CONFIG")"
  TG_CHAT="$(jq -r '.telegram.chat_id // empty' "$CONFIG")"
else
  echo "ERROR: jq required for tg-poll.sh" >&2
  exit 1
fi

if [[ -z "$TG_TOKEN" ]]; then
  echo "[]"
  exit 0
fi

OFFSET=0
[[ -f "$OFFSET_FILE" ]] && OFFSET=$(cat "$OFFSET_FILE")

mkdir -p "$RUNDIR/inbox"

# Long-poll for up to 1s (we don't want to block long inside the orchestrator loop)
RESPONSE=$(curl -sS --max-time 5 \
  "https://api.telegram.org/bot${TG_TOKEN}/getUpdates?offset=${OFFSET}&timeout=1" \
  2>/dev/null || echo '{"ok":false}')

OK=$(echo "$RESPONSE" | jq -r '.ok')
if [[ "$OK" != "true" ]]; then
  echo "[]"
  exit 0
fi

# Process each update
NEW_MSG_PATHS=()
HIGHEST_ID=$OFFSET

while IFS= read -r upd; do
  [[ -z "$upd" ]] && continue
  UPD_ID=$(echo "$upd" | jq -r '.update_id')
  [[ -z "$UPD_ID" || "$UPD_ID" == "null" ]] && continue

  if [[ $UPD_ID -ge $HIGHEST_ID ]]; then
    HIGHEST_ID=$((UPD_ID + 1))
  fi

  # Filter to our chat only (security: ignore messages from random chats)
  MSG_CHAT=$(echo "$upd" | jq -r '.message.chat.id // .callback_query.message.chat.id // empty')
  if [[ -n "$TG_CHAT" && "$MSG_CHAT" != "$TG_CHAT" ]]; then
    continue
  fi

  # Plain message
  MSG_ID=$(echo "$upd" | jq -r '.message.message_id // empty')
  MSG_TEXT=$(echo "$upd" | jq -r '.message.text // empty')

  # Inline keyboard callback (approve/reject button tap)
  CB_DATA=$(echo "$upd" | jq -r '.callback_query.data // empty')
  CB_ID=$(echo "$upd" | jq -r '.callback_query.id // empty')

  if [[ -n "$CB_DATA" ]]; then
    # Approval tap: "approve <id>" or "reject <id>"
    SAFE_ID=$(echo "$CB_DATA" | tr -c 'a-zA-Z0-9_-' '_' | head -c 64)
    OUT="$RUNDIR/inbox/approve-${SAFE_ID}-${UPD_ID}.txt"
    echo "$CB_DATA" > "$OUT"
    NEW_MSG_PATHS+=("$OUT")
    # Acknowledge to Telegram so the loading spinner stops
    curl -sS --max-time 3 \
      "https://api.telegram.org/bot${TG_TOKEN}/answerCallbackQuery" \
      --data-urlencode "callback_query_id=${CB_ID}" \
      --data-urlencode "text=ack" \
      >/dev/null 2>&1 || true
  elif [[ -n "$MSG_TEXT" ]]; then
    # Plain text message
    if [[ "$MSG_TEXT" =~ ^/(status|abort|pause|resume|help) ]]; then
      OUT="$RUNDIR/inbox/cmd-${UPD_ID}.txt"
    else
      OUT="$RUNDIR/inbox/tg-${UPD_ID}.txt"
    fi
    printf '%s' "$MSG_TEXT" > "$OUT"
    NEW_MSG_PATHS+=("$OUT")
  fi
done < <(echo "$RESPONSE" | jq -c '.result[]?')

# Persist new offset
if [[ $HIGHEST_ID -ne $OFFSET ]]; then
  echo "$HIGHEST_ID" > "$OFFSET_FILE"
fi

# Return JSON array of new message paths
if [[ ${#NEW_MSG_PATHS[@]} -eq 0 ]]; then
  echo "[]"
else
  printf '%s\n' "${NEW_MSG_PATHS[@]}" | jq -R . | jq -s .
fi
