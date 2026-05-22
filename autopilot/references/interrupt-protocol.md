# Interrupt Protocol

Three inbound channels converge into `<run-dir>/inbox/`. The orchestrator drains the inbox at the start of every loop iteration.

## Channels

### Telegram (primary)

`scripts/tg-poll.sh` calls Telegram's `getUpdates` API with the bot token from `~/.autopilot/config.json`. It writes one file per new message:

- Plain text reply → `inbox/tg-<msg_id>.txt` containing the message body
- Inline keyboard tap (approve/reject button) → `inbox/approve-<approval_id>.txt` containing `approved` or `rejected` + optional note
- Command (`/status`, `/abort`, `/pause`) → `inbox/cmd-<msg_id>.txt`

The poller persists the last `update_id` in `~/.autopilot/.tg-offset` so it doesn't re-process messages.

### Email (Gmail label `autopilot-replies`)

When notify.sh sends an email, it sets a unique `In-Reply-To` header and tags the thread with the Gmail label `autopilot-replies`. The Gmail MCP polls that label on each loop iteration via `mcp__eca1ec87-ef5a-4bc6-9d0f-efa104feec76__search_threads` with the query `label:autopilot-replies is:unread`.

Each new thread → `inbox/email-<thread_id>.txt` with the body.

### Direct file drop

User can write any file to `<run-dir>/inbox/` from any terminal:

```bash
echo "switch focus to feature X" > ~/.autopilot/<run-id>/inbox/redirect.txt
echo "abort" > ~/.autopilot/<run-id>/inbox/abort.txt
```

Useful when Telegram + Gmail are unavailable, or for scripting.

## Intent classification

When the orchestrator drains a message, it classifies intent:

1. **Approval answer** — message body matches `^(approve|reject)\s+([a-z0-9-]+)` OR file is `inbox/approve-<id>.txt`. Resolve `approvals/<id>.md` accordingly.
2. **Abort** — body matches `^abort$` (case-insensitive) or file is `inbox/abort.txt`. Set `status.json.status = "aborted"`, notify, exit loop.
3. **Status query** — body matches `^(status|where are we|update)\??$`. Reply via notify.sh (Telegram only) with current state. Don't change run state.
4. **Redirect** — body starts with `redirect:`, `pivot:`, `switch focus to`, `actually:`, or `change goal:`. Append to `goal.md` (don't replace) and dispatch planner with replan flag.
5. **Pause** — body matches `^pause$`. Set `status.json.status = "paused"`, write a note to journal, notify, stop loop.
6. **Resume** — body matches `^(resume|continue|go)$`. If status is paused, set to running, kick the loop.
7. **Note** — anything else. Append to `journal.jsonl` with kind=`user_note`. Don't change run state. The note is visible to subagents on next dispatch.

## Latency targets

- Active CC session: max 1 loop iteration to react = ≤2 min
- CC session closed: messages queue until user invokes `/autopilot resume`

## Mid-iteration interrupt (when CC is active)

If the user types in the active CC chat mid-iteration:

- Whatever Claude is doing in the orchestrator pauses naturally at the next tool call boundary
- The user's message is treated as a manual file drop: write `inbox/cc-<timestamp>.txt`
- Drain on the next loop iteration

This means: in the active session, interrupts are functionally instant. Across sessions, they wait until resume.

## Approval gates — full protocol

When the orchestrator hits a yellow-tier action:

1. Write `approvals/<task-id>.md` with:
   - The proposed action (what would be done, in plain English)
   - The estimated impact (who sees it, what changes)
   - The artifact path (link to the draft, if any)
   - The risk tier and the rule that put it there
2. Call `scripts/notify.sh approval <task-id>`. The script sends a Telegram message with two inline keyboard buttons: `Approve <task-id>` and `Reject <task-id>`. Tapping writes the right file to inbox.
3. Set task status to `awaiting_approval`. Do NOT execute.
4. On next iteration, if approval present:
   - Approved → execute the action, audit, commit. Mark task done.
   - Rejected → mark task `rejected`, append journal, do not retry without replanning.
5. If no approval and >30 min since last ping → re-ping (Telegram). After 2 hours total, also email. After 3 days total, mark task `failed_no_approval` and notify "blocked" class.

## Anti-flood

- Don't ping Telegram more than once per 5 min unless the message class is `blocked`.
- Don't email more than once per 30 min for the same approval.
- Heartbeat is bounded: max 1 per hour, regardless of activity volume.
