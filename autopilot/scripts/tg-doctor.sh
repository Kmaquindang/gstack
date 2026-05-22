#!/usr/bin/env bash
# tg-doctor.sh — verify Telegram wiring is healthy before /autopilot relies on it.
# Usage: tg-doctor.sh
#
# Checks (in order):
#   1. ~/.autopilot/config.json exists and parses
#   2. telegram.token + telegram.chat_id are present
#   3. /getMe returns ok=true (token is valid, not revoked)
#   4. sendMessage to chat_id returns ok=true (chat exists, bot has access)
#
# Exit codes:
#   0 — all checks pass
#   1 — config missing
#   2 — config malformed or fields missing
#   3 — token invalid
#   4 — sendMessage failed (kicked from chat? wrong chat_id?)

set -euo pipefail

CONFIG="$HOME/.autopilot/config.json"

bail() {
  echo "❌ $1" >&2
  [[ -n "${2:-}" ]] && echo "   → $2" >&2
  exit "${3:-1}"
}

ok() {
  echo "✅ $1"
}

# 1. Config exists
if [[ ! -f "$CONFIG" ]]; then
  bail "config not found: $CONFIG" "Run tg-setup.sh to create it" 1
fi
ok "config present: $CONFIG"

# 2. Fields parse
if ! command -v jq >/dev/null 2>&1; then
  bail "jq required for tg-doctor.sh" "brew install jq" 1
fi

TG_TOKEN="$(jq -r '.telegram.token // empty' "$CONFIG")"
TG_CHAT="$(jq -r '.telegram.chat_id // empty' "$CONFIG")"

[[ -z "$TG_TOKEN" ]] && bail "telegram.token missing from $CONFIG" "" 2
[[ -z "$TG_CHAT" ]] && bail "telegram.chat_id missing from $CONFIG" "" 2
ok "token + chat_id present in config"

# 3. /getMe verifies the token
ME_RESP=$(curl -sS --max-time 10 "https://api.telegram.org/bot${TG_TOKEN}/getMe" 2>&1)
ME_OK=$(echo "$ME_RESP" | jq -r '.ok // false' 2>/dev/null)
if [[ "$ME_OK" != "true" ]]; then
  ERR=$(echo "$ME_RESP" | jq -r '.description // .' 2>/dev/null | head -c 200)
  bail "/getMe failed — token likely invalid or revoked" "Telegram says: $ERR" 3
fi
BOT_USERNAME=$(echo "$ME_RESP" | jq -r '.result.username // "?"')
ok "/getMe OK — bot is @$BOT_USERNAME"

# 4. sendMessage to verify chat access
SEND_MSG="tg-doctor self-test at $(date -u +%Y-%m-%dT%H:%M:%SZ) — safe to ignore"
SEND_RESP=$(curl -sS --max-time 10 -X POST "https://api.telegram.org/bot${TG_TOKEN}/sendMessage" \
  --data-urlencode "chat_id=${TG_CHAT}" \
  --data-urlencode "text=${SEND_MSG}" \
  --data-urlencode "disable_notification=true" \
  2>&1)
SEND_OK=$(echo "$SEND_RESP" | jq -r '.ok // false' 2>/dev/null)
if [[ "$SEND_OK" != "true" ]]; then
  ERR=$(echo "$SEND_RESP" | jq -r '.description // .' 2>/dev/null | head -c 200)
  bail "sendMessage to chat_id=$TG_CHAT failed" "Telegram says: $ERR" 4
fi
ok "sendMessage OK — chat is reachable (silent test message delivered)"

echo
echo "🟢 Telegram wiring is healthy."
echo "   Bot: @$BOT_USERNAME"
echo "   Chat: $TG_CHAT"
