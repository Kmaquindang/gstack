#!/usr/bin/env bash
# tg-setup.sh — interactive helper to wire ~/.autopilot/config.json for Telegram.
# Run once, then tg-doctor.sh verifies.
#
# What this asks for:
#   1. Bot token (from @BotFather)
#   2. Your chat_id (auto-discovered via getUpdates)
#
# What this writes:
#   ~/.autopilot/config.json with .telegram.{token, chat_id}

set -euo pipefail

CONFIG_DIR="$HOME/.autopilot"
CONFIG="$CONFIG_DIR/config.json"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "$CONFIG_DIR"

# Require jq
if ! command -v jq >/dev/null 2>&1; then
  echo "❌ jq is required. Install with: brew install jq" >&2
  exit 1
fi

# Overwrite check
if [[ -f "$CONFIG" ]]; then
  EXISTING_TOKEN="$(jq -r '.telegram.token // empty' "$CONFIG")"
  if [[ -n "$EXISTING_TOKEN" ]]; then
    echo "⚠️  $CONFIG already has a telegram.token configured."
    read -rp "Overwrite? (y/N) " ans
    [[ "$ans" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }
  fi
fi

cat <<'EOF'

╔══════════════════════════════════════════════════════════════╗
║  Step 1 — Create the bot (skip if you already have a token)  ║
╚══════════════════════════════════════════════════════════════╝

  1. Open Telegram, search for @BotFather, start a chat.
  2. Send /newbot
  3. Pick a display name (e.g. "Kyle's Autopilot")
  4. Pick a username ending in "bot" (e.g. "kyle_autopilot_bot")
  5. BotFather replies with a token like:
       7891234567:AAH-xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
     COPY THAT TOKEN.

EOF

read -rp "Paste bot token: " TG_TOKEN
TG_TOKEN="${TG_TOKEN// /}"

if [[ -z "$TG_TOKEN" || ! "$TG_TOKEN" =~ ^[0-9]+:[A-Za-z0-9_-]+$ ]]; then
  echo "❌ That doesn't look like a Telegram bot token. Expected format: <digits>:<letters>" >&2
  exit 2
fi

# Verify token via /getMe before continuing
echo
echo "→ verifying token via /getMe…"
ME=$(curl -sS --max-time 10 "https://api.telegram.org/bot${TG_TOKEN}/getMe" 2>&1)
ME_OK=$(echo "$ME" | jq -r '.ok // false' 2>/dev/null)
if [[ "$ME_OK" != "true" ]]; then
  ERR=$(echo "$ME" | jq -r '.description // .' 2>/dev/null | head -c 200)
  echo "❌ token failed: $ERR" >&2
  exit 3
fi
BOT_USERNAME=$(echo "$ME" | jq -r '.result.username')
echo "✅ token works — bot is @$BOT_USERNAME"

cat <<EOF

╔════════════════════════════════════════════════════════════════════╗
║  Step 2 — Open your bot in Telegram and send it ANY message       ║
║                                                                    ║
║  Open: https://t.me/$BOT_USERNAME                                  ║
║  Tap "Start" or send "hello" — anything works.                     ║
╚════════════════════════════════════════════════════════════════════╝

EOF

read -rp "Press Enter once you've sent a message to the bot… " _

# Discover chat_id via getUpdates
echo "→ fetching chat_id via /getUpdates…"
UPDATES=$(curl -sS --max-time 10 "https://api.telegram.org/bot${TG_TOKEN}/getUpdates" 2>&1)
UPDATES_OK=$(echo "$UPDATES" | jq -r '.ok // false' 2>/dev/null)
if [[ "$UPDATES_OK" != "true" ]]; then
  echo "❌ /getUpdates failed. Try sending another message to the bot, then re-run this script." >&2
  exit 4
fi

# Most-recent message's chat.id
TG_CHAT=$(echo "$UPDATES" | jq -r '.result | last | .message.chat.id // empty' 2>/dev/null)
if [[ -z "$TG_CHAT" ]]; then
  echo "❌ no messages found. Send the bot a message, then re-run this script." >&2
  echo "   (If you sent one already, Telegram may have already consumed the update — try again.)" >&2
  exit 5
fi
echo "✅ chat_id discovered: $TG_CHAT"

# Write config (merge if file exists with non-telegram keys)
if [[ -f "$CONFIG" ]]; then
  TMP=$(mktemp)
  jq --arg t "$TG_TOKEN" --arg c "$TG_CHAT" '.telegram = {token: $t, chat_id: $c}' "$CONFIG" > "$TMP"
  mv "$TMP" "$CONFIG"
else
  jq -n --arg t "$TG_TOKEN" --arg c "$TG_CHAT" '{telegram: {token: $t, chat_id: $c}}' > "$CONFIG"
fi
chmod 600 "$CONFIG"
echo "✅ wrote $CONFIG (chmod 600)"

# Verify end-to-end via tg-doctor
echo
echo "→ running tg-doctor.sh…"
echo
if [[ -x "$SCRIPT_DIR/tg-doctor.sh" ]]; then
  "$SCRIPT_DIR/tg-doctor.sh"
else
  echo "ℹ️  tg-doctor.sh not found in $SCRIPT_DIR — skipping final check."
fi

echo
echo "🎉 Telegram wiring complete. Future /autopilot runs will route through this bot."
echo "   To re-verify any time: $SCRIPT_DIR/tg-doctor.sh"
