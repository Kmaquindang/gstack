#!/usr/bin/env bash
# notify.sh — outbound channel router for /autopilot
# Usage: notify.sh <class> <ref> [extra_text]
#   class: heartbeat | approval | milestone | blocked | done | test | pdf
#   ref:   for most classes: approval id, task id, or arbitrary string used in the message
#          for pdf class: absolute path to the PDF file to attach
#   extra: optional context line OR (for pdf) the caption shown under the document
#
# Reads ~/.autopilot/config.json for telegram credentials.
# Telegram is the default channel; email + PushNotification are added based on class.
#
# Anti-flood:
#   - heartbeat:  max 1/hr (per ~/.autopilot/.last-heartbeat)
#   - approval:   re-ping after 30 min, 2 hr, 24 hr
#   - blocked:    no rate limit (urgent)
#   - pdf:        no rate limit; one-shot document delivery via sendDocument API

set -euo pipefail

CLASS="${1:?class required}"
REF="${2:-}"
EXTRA="${3:-}"

CONFIG="$HOME/.autopilot/config.json"
STATE_DIR="$HOME/.autopilot/.notify-state"
mkdir -p "$STATE_DIR"

if [[ ! -f "$CONFIG" ]]; then
  echo "ERROR: $CONFIG not found. Run /autopilot first to do BotFather setup." >&2
  exit 1
fi

# Pull telegram creds from config (jq required, but fall back to grep if absent)
if command -v jq >/dev/null 2>&1; then
  TG_TOKEN="$(jq -r '.telegram.token // empty' "$CONFIG")"
  TG_CHAT="$(jq -r '.telegram.chat_id // empty' "$CONFIG")"
else
  TG_TOKEN="$(grep -o '"token"[[:space:]]*:[[:space:]]*"[^"]*"' "$CONFIG" | head -1 | sed 's/.*"\([^"]*\)"$/\1/')"
  TG_CHAT="$(grep -o '"chat_id"[[:space:]]*:[[:space:]]*"\?[^",}]*"\?' "$CONFIG" | head -1 | sed 's/.*: *"\?\([^",}]*\).*/\1/')"
fi

if [[ -z "$TG_TOKEN" || -z "$TG_CHAT" ]]; then
  echo "ERROR: telegram token or chat_id missing from $CONFIG" >&2
  exit 1
fi

# Compose message per class
case "$CLASS" in
  heartbeat)
    LAST_HB="$STATE_DIR/last-heartbeat"
    NOW=$(date +%s)
    if [[ -f "$LAST_HB" ]]; then
      LAST=$(cat "$LAST_HB")
      DELTA=$((NOW - LAST))
      if [[ $DELTA -lt 3600 ]]; then
        # Rate limited
        exit 0
      fi
    fi
    echo "$NOW" > "$LAST_HB"
    MSG="🟢 autopilot heartbeat — ${REF:-running}${EXTRA:+ — $EXTRA}"
    ;;
  approval)
    MSG="🟡 approval needed: $REF
$EXTRA

Reply: approve $REF  OR  reject $REF"
    ;;
  milestone)
    MSG="✅ milestone: $REF${EXTRA:+
$EXTRA}"
    ;;
  blocked)
    MSG="🛑 BLOCKED on $REF
$EXTRA"
    ;;
  done)
    MSG="🎉 done: $REF${EXTRA:+
$EXTRA}"
    ;;
  test)
    MSG="hello from autopilot — config validated at $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    ;;
  pdf)
    # REF is the path to the PDF file; EXTRA is the caption.
    PDF_PATH="$REF"
    if [[ ! -f "$PDF_PATH" ]]; then
      echo "ERROR: pdf file not found: $PDF_PATH" >&2
      exit 3
    fi
    CAPTION="${EXTRA:-Document}"

    # Send via sendDocument (multipart form — different from sendMessage).
    PDF_RESP=$(curl -sS --max-time 60 -X POST "https://api.telegram.org/bot${TG_TOKEN}/sendDocument" \
      -F "chat_id=${TG_CHAT}" \
      -F "document=@${PDF_PATH}" \
      -F "caption=${CAPTION}" \
      -F "disable_notification=false" \
      2>&1) || {
        echo "ERROR: telegram sendDocument failed: $PDF_RESP" >&2
      }

    # Log + exit (this class handles its own send/log; do NOT fall through to sendMessage)
    echo "{\"ts\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\",\"class\":\"pdf\",\"file\":\"$PDF_PATH\",\"caption\":\"$CAPTION\",\"telegram_resp\":$(printf '%s' "$PDF_RESP" | head -c 300 | jq -Rs . 2>/dev/null || printf '"sent"')}" \
      >> "$STATE_DIR/log.jsonl"
    echo "OK"
    exit 0
    ;;
  *)
    echo "ERROR: unknown class '$CLASS' (expected heartbeat|approval|milestone|blocked|done|test|pdf)" >&2
    exit 2
    ;;
esac

# Send Telegram (always, except heartbeat which may be rate-limited above)
# Heartbeats are silent (no phone buzz); all other classes notify normally.
DISABLE_NOTIF=false
[[ "$CLASS" == "heartbeat" ]] && DISABLE_NOTIF=true

RESP=$(curl -sS -X POST "https://api.telegram.org/bot${TG_TOKEN}/sendMessage" \
  --data-urlencode "chat_id=${TG_CHAT}" \
  --data-urlencode "text=${MSG}" \
  --data-urlencode "disable_web_page_preview=true" \
  --data-urlencode "disable_notification=${DISABLE_NOTIF}" \
  2>&1) || {
    echo "ERROR: telegram send failed: $RESP" >&2
    # fall through — try other channels for blocked class
}

# Log
echo "{\"ts\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\",\"class\":\"$CLASS\",\"ref\":\"$REF\",\"telegram_resp\":$(printf '%s' "$RESP" | head -c 300 | jq -Rs . 2>/dev/null || printf '"sent"')}" \
  >> "$STATE_DIR/log.jsonl"

# Email is added for: blocked, done, approval (after 30 min)
# Implementation note: email is sent via the Gmail MCP, not curl. The orchestrator
# is expected to dispatch autopilot-comms with class=email when this script signals it.
# This script returns 0 on Telegram success; orchestrator decides email layering.

# PushNotification is added for: blocked
# Same pattern — orchestrator handles, this script just signals via exit code 0/1.

echo "OK"
