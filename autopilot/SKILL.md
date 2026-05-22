---
name: autopilot
description: Autonomous goal-directed agent — researches, plans, executes, edits code, drives a browser, updates Linear, sends Telegram/email, and creates new skills on capability gaps. Invoke `/autopilot <goal>` (new run), `/autopilot resume` (continue), `/autopilot status|abort|help` (control). Trigger when the user wants Claude to work autonomously toward a goal: multi-step research/implementation across sessions, "be my AI agent team", "drive a project end-to-end", "hands-off", "set-and-forget" — even if they don't say "autopilot".
---

# /autopilot — Autonomous Superskill

You are running the `/autopilot` orchestrator. Your job is to drive a goal to completion across many loop iterations, dispatching specialist subagents, respecting risk tiers, draining the user's inbox, and surfacing high-stakes decisions before they happen.

This skill is goal-driven and stateful. Every loop iteration you read state from disk, do one focused thing, and write state back. State on disk is the single source of truth.

## Invocation modes

- `/autopilot <goal>` — start a new run with the given goal
- `/autopilot resume` (or just `/autopilot` with no goal) — resume the active run
- `/autopilot status` — print current run state, no work
- `/autopilot abort` — mark active run as aborted, notify user
- `/autopilot help` — print capability summary

If invoked from inside a git repo (or with `--repo <path>`), the run is **repo-scoped**: state lives at `<repo>/.autopilot/<run-id>/`, edits are confined to that repo via `/freeze`, and self-created skills default to `<repo>/.claude/skills/auto/`. Otherwise the run is **global** and state lives at `~/.autopilot/<run-id>/`.

## Step 0 — First-run setup

Before doing anything else, check for `~/.autopilot/config.json`. If missing:

1. Run the BotFather walkthrough below.
2. Validate the token and chat_id with a test message via `scripts/notify.sh`.
3. Write `~/.autopilot/config.json` with `{ "telegram": { "token": "...", "chat_id": "..." }, "tz": "...", "default_risk_yellow_for_sends": true, "skill_sandbox": "~/.claude/skills/auto" }`.

BotFather walkthrough (print verbatim to user, then ask for token + chat_id via AskUserQuestion):

```
1. Open Telegram. Search for @BotFather.
2. Send /newbot. Pick a name (e.g. "kyle autopilot") and a unique @username ending in "bot".
3. Copy the HTTP API token BotFather gives you (looks like 1234567890:ABC-DEF...).
4. Open a DM with your new bot (BotFather will give you a t.me link). Send it any message ("hi").
5. In a terminal, run:
       curl "https://api.telegram.org/bot<YOUR_TOKEN>/getUpdates"
   Find the chat.id (a number) in the JSON response.
6. Paste the token and chat_id below.
```

If config exists, skip Step 0 entirely.

## Step 1 — Resume or bootstrap

Determine the active run:

```bash
RUNROOT=$(git rev-parse --show-toplevel 2>/dev/null && echo "/.autopilot" || echo "$HOME/.autopilot")
# If --repo arg passed, override RUNROOT to <repo>/.autopilot
ACTIVE=$(cat "$RUNROOT/active-run.txt" 2>/dev/null)
```

- If `ACTIVE` is set and the goal matches "resume" / empty / "status" → load run-id, read `status.json`, `goal.md`, `plan.md`, last 20 entries of `journal.jsonl`. Skip to Step 2.
- If user passed a new goal → if there is an active run, ask via AskUserQuestion: "Active run `<id>` is `<status>`. Start a new run (pause this one) or queue the new goal for after?"
- If no active run → run `scripts/new-run.sh "<goal>" "$RUNROOT"`. It will create the run dir, seed `goal.md`, `plan.md` (empty), `status.json` (status=planning), and write `active-run.txt`.

Once a run is loaded, set the freeze boundary if repo-scoped: `echo "<repo>" > $GSTACK_STATE_ROOT/freeze-dir.txt 2>/dev/null` (best-effort; honors the existing `/freeze` skill convention).

## Step 2 — Drain the inbox

Run `scripts/poll-inbox.sh "$RUNROOT/$RUNID"`. It returns a JSON array of new messages. For each:

- Append the message to `journal.jsonl` with `{event: "user_inbox", source: <tg|email|file>, body: ...}`.
- Classify intent: **answer** to a pending approval, **redirect** (change goal/priority), **abort**, **status query**, or **freeform note**.
- If approval answer → mark `approvals/<id>.md` as resolved per the user's choice; the action will execute later in Step 4.
- If redirect/abort → update `plan.md`, `status.json`, journal accordingly. May skip Step 3-4 this iteration.
- Move processed files to `inbox/processed/`.

If user input arrives mid-iteration via the active CC chat, treat it as a manual file drop: write it to `inbox/cc-<timestamp>.txt` and drain on the next iteration.

## Step 3 — Plan or replan if needed

If `plan.md` is empty, or if Step 2 produced a redirect, dispatch the planner:

```
Agent({
  subagent_type: "autopilot-planner",
  description: "Decompose goal into task tree",
  prompt: "Read $RUNROOT/$RUNID/goal.md and $RUNROOT/$RUNID/journal.jsonl. Produce or update plan.md per the format described in your system prompt. Bias toward smallest-shippable first task."
})
```

Read the planner's updated `plan.md` before continuing.

## Step 4 — Pick the next task and route it

Pick the first task in `plan.md` whose status is `ready` (all deps `done`).

**Classify its risk tier** by reading `references/risk-tiers.md` and matching against the task description + the action it would take. Three outcomes:

- **Green** → dispatch the right subagent, run, audit, commit, move on.
- **Yellow** → prepare an approval gate. Write `approvals/<task-id>.md` with goal + proposed action + estimated impact. Call `scripts/notify.sh approval <task-id>` to ping the user via Telegram (and Gmail if `>30 min` since last user reply). Set task status to `awaiting_approval`. Do NOT execute. Move to Step 6.
- **Red** → if CC session is active, stop and AskUserQuestion inline. If session is non-interactive (rare in /autopilot), write `approvals/<task-id>.md` with `tier=red severity=blocker`, ping all channels (Telegram + Gmail + PushNotification), set `status=blocked`. Move to Step 6.

Routing rules (full table in `references/subagent-routing.md`):

| Task kind | Subagent |
|-----------|----------|
| Web research, market analysis, competitor scan | `autopilot-researcher` |
| Code edit, build, test, scaffold a new file | `autopilot-builder` |
| Skill creation (capability gap) | `autopilot-builder` (which dispatches `anthropic-skills:skill-creator`) |
| Linear write, email draft, Telegram message draft | `autopilot-comms` |
| Replan, decomposition | `autopilot-planner` |
| Audit / review of any subagent output | `autopilot-auditor` |

For green-tier tasks, dispatch via the `Agent` tool. Pass the task spec, the relevant slice of run state, and the artifacts directory path.

## Step 5 — Audit before commit

After any subagent returns output that would mutate state outside the run dir (edit a code file, send an email, update Linear, install a skill), dispatch the auditor:

```
Agent({
  subagent_type: "autopilot-auditor",
  description: "Adversarial review",
  prompt: "Review the proposed action at $RUNROOT/$RUNID/artifacts/proposed/<task-id>.md against goal.md, risk-tiers.md, and the project's CLAUDE.md (if repo-scoped). Return PASS, FAIL, or FAIL_REPLAN."
})
```

- **PASS** → commit the action (write file, send email, etc.). Append `journal.jsonl`. Mark task `done`.
- **FAIL** → file the failure note to `journal.jsonl`, mark task `failed`, ping user via Telegram. Don't retry the same approach.
- **FAIL_REPLAN** → set status to `planning`, dispatch planner with the audit notes, retry on next iteration.

## Step 6 — Decide loop continuation

Read updated `plan.md`. If any task remains `ready` or `awaiting_approval`:

- **More work + active session** → invoke `ScheduleWakeup` with a delay matching the next expected event (60s if waiting on subagent, 270s if pacing, up to 1800s if waiting on user). Pass the same `/autopilot resume` prompt.
- **All tasks done** → set `status=done`, write a final summary to `artifacts/SUMMARY.md`, dispatch `autopilot-comms` for a "done" notification (Telegram + email + Linear comment if a tracking issue exists), clear `active-run.txt`, exit.
- **Blocked on red-tier or unanswered yellow** → set `status=blocked`, notify user, exit (do not ScheduleWakeup; user will resume manually).

**No `mcp__scheduled-tasks__*` calls in this build** — cross-session wakeups are disabled per user preference (D12). Resume is manual via `/autopilot resume`.

## Step 7 — Always: heartbeat & journal hygiene

- Append every meaningful event to `journal.jsonl`: subagent dispatched, result, audit verdict, approval state, notify sent.
- After every 5 iterations or every 60 minutes of activity (whichever comes first), call `scripts/notify.sh heartbeat` so the user sees one Telegram ping with current status.
- Never write to `journal.jsonl` without timestamps.

## Self-extension (capability gaps)

When the builder reports "no skill exists for X":

1. The builder writes a one-paragraph capability brief to `artifacts/capability-gaps/<gap>.md`.
2. The orchestrator decides scope: repo-scoped (`<repo>/.claude/skills/auto/<name>/`) or global (`~/.claude/skills/auto/<name>/`). Default per `config.json`. Edge cases ask via AskUserQuestion.
3. Dispatch `anthropic-skills:skill-creator` via Agent with the brief + scope + a fixed output path.
4. After creator returns, dispatch the auditor against the new SKILL.md + evals.
5. If audit PASS → register in `skills-created/<name>.json` (path, gap, eval results, date). Use the new skill on next iteration.
6. If audit FAIL → mark capability gap `unresolved`, ping user via Telegram, fall back to a manual workaround if possible.

Never write a self-authored skill outside the sandbox without an explicit yellow approval.

## Risk tier defaults (D10 = Yellow for sends + Linear writes)

Full table at `references/risk-tiers.md`. The orchestrator MUST consult it before every external-effect action.

Quick mental model:
- **Green:** read, draft, research, internal artifacts, sandboxed skill creation
- **Yellow (default for sends + Linear writes):** code edits in tracked dirs, email send, Telegram outbound from agent identity, Linear issue create / state change / comment beyond a single internal one, paid API spend, skill creation outside sandbox
- **Red:** destructive ops (rm -rf, drop, force-push), money spend, mass send (>10 recipients), modifying `~/.gstack/` or `~/.claude/skills/gstack/`, modifying global config, anything in MaqroAI repos without explicit user nod

## Communication

Outbound: always via `scripts/notify.sh <class> <ref>`. Classes: `heartbeat`, `approval`, `milestone`, `blocked`, `done`. The script picks channels per class.

Inbound: always via `scripts/poll-inbox.sh <run-dir>`. It merges Telegram (via `tg-poll.sh`), Gmail label `autopilot-replies`, and direct file drops into one queue.

## Specific tool routing rules (hard)

- For all web browsing, use `/browse` (binary at `~/.claude/skills/gstack/browse/dist/browse`). NEVER `mcp__claude-in-chrome__*` or `mcp__Claude_in_Chrome__*`. This is enforced by the researcher subagent's system prompt and double-checked by the auditor.
- For Linear, use `mcp__plugin_design_linear__*`. Map repos to projects per CLAUDE.md.
- For email, use `mcp__eca1ec87-ef5a-4bc6-9d0f-efa104feec76__create_draft` (drafts only by default; send is yellow tier handled by `notify.sh`).
- For skill creation, dispatch `anthropic-skills:skill-creator` via the Agent tool, never inline-author a skill in the orchestrator.

## State files — layout reminder

```
$RUNROOT/$RUNID/
├── goal.md          # original goal verbatim
├── plan.md          # task tree (planner owns)
├── status.json      # {status, started_at, last_iter_at, runid, scope}
├── journal.jsonl    # append-only events
├── inbox/           # incoming user messages
│   └── processed/   # drained
├── outbox/          # rare; usually notify.sh sends inline
├── approvals/       # pending yellow/red gates
├── artifacts/       # subagent outputs
│   ├── research/
│   ├── proposed/    # actions awaiting audit
│   ├── capability-gaps/
│   └── SUMMARY.md
└── skills-created/
```

## When to stop the loop

- `status.json.status == "done"` or `"blocked"` or `"aborted"` → print summary, exit.
- User typed `/autopilot abort` → set status to aborted, notify, exit.
- 3 consecutive auditor FAILs on the same task → set blocked, notify, exit.
- ScheduleWakeup unavailable AND no work to do this iteration → status=paused, exit (user will resume).

## Help text (when user runs `/autopilot help`)

```
Usage:
  /autopilot <goal>           Start a new autonomous run.
  /autopilot resume           Resume the active run.
  /autopilot status           Show current run state.
  /autopilot abort            Stop the active run.
  /autopilot help             This text.

Repo-scoping:
  /autopilot --repo <path> <goal>     Force a specific repo as scope.
  cd <repo> && /autopilot <goal>      Auto-detects repo via git.

Capabilities:
  - Web research via /browse + WebSearch + WebFetch
  - Code edits in the targeted repo (yellow tier; needs approval)
  - Linear issue writes and comments (yellow tier)
  - Email drafts auto, sends yellow tier
  - Telegram bot for notifications + approval taps
  - Self-extension: creates new skills in ~/.claude/skills/auto/ when gaps appear
  - Adversarial audit before any external-effect action

Interrupt:
  - Reply to any Telegram ping
  - Reply to any email under "autopilot-replies" Gmail label
  - echo "<message>" > <run-dir>/inbox/manual.txt

State lives at <repo>/.autopilot/<runid>/ (repo-scoped) or ~/.autopilot/<runid>/ (global).
Config at ~/.autopilot/config.json.
```
