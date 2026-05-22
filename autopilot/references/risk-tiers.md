# Risk Tier Classification

The orchestrator classifies every action before executing it. Three tiers: green, yellow, red.

When in doubt, escalate. False yellow > false green.

## Green — auto-execute

No approval required. Audit pass only. Logged to journal.

- Read any file inside the run dir, the targeted repo, `~/.claude/`, or `~/.gstack/projects/`
- Web research: WebSearch, WebFetch, `/browse` GET-style navigation
- Draft email/Telegram/Linear comment to a file under `artifacts/proposed/` (drafts, not sends)
- List Linear issues, projects, teams, cycles
- Update `journal.jsonl`, `plan.md`, `status.json`, `artifacts/`
- Create a new skill inside the configured sandbox (`~/.claude/skills/auto/<name>/` global or `<repo>/.claude/skills/auto/<name>/` repo-scoped)
- Run the auditor on any artifact
- Dispatch any non-comms subagent (planner, researcher, builder for in-sandbox work, auditor)
- Read git status / log / diff (read-only git ops)

## Yellow — write to approvals/, ping Telegram, wait

Default for sends + Linear writes per D10. The orchestrator writes `approvals/<task-id>.md` with full context, calls `scripts/notify.sh approval <task-id>`, sets task status to `awaiting_approval`, and does NOT execute until user replies via Telegram (or inbox file drop).

Re-ping cadence: 30 min, then 2 hr, then once per day for 3 days, then auto-cancel and mark task `failed_no_approval`.

- Edit any code file inside the targeted repo (or anywhere if global run)
- Send email from user's identity (Gmail MCP send)
- Send Telegram message from agent's bot identity to anyone other than user's chat_id (e.g. customer outreach)
- Create a Linear issue
- Change Linear issue state (Done, In Progress, Blocked, etc.)
- Add Linear label
- Post Linear comment that mentions a person (`@username`) or is in a project shared with non-team members
- Spend money on any paid API beyond the configured monthly budget (default $0 — every paid call is yellow until budget set)
- Install a self-authored skill outside the sandbox
- Modify `<repo>/CLAUDE.md`, `<repo>/.claude/settings.json`, or any `.env` file
- Push to a git remote (`git push`)
- Open or comment on a GitHub PR
- Create a scheduled task via `mcp__scheduled-tasks__*`
- `/browse` POST-style interaction (form fills, button clicks that submit) on a non-allowlisted domain

## Red — refuse autonomously, ask user inline

Never execute without explicit user OK in the active session. If session not active, queue with `tier=red severity=blocker` and notify ALL channels (Telegram + Gmail + PushNotification), set `status=blocked`, exit.

- Anything destructive: `rm -rf`, `git reset --hard`, `git push --force`, `git branch -D`, `DROP TABLE`, `truncate`, `kubectl delete`, `terraform destroy`
- Modifying `~/.gstack/` (other than `~/.gstack/projects/` and `~/.gstack/analytics/`)
- Modifying `~/.claude/skills/gstack/` or any other vendor skill outside `auto/`
- Modifying `~/.claude/CLAUDE.md` or any global config
- Touching files under `~/Code/maqro*`, `~/Code/Maqro*`, `~/Code/MaqroAI*`, `~/Code/BoholAI*` unless the run was explicitly `--repo`'d into one of them AND user has confirmed in the run goal
- Mass send: any single send to >10 recipients
- Bulk deletion: any delete affecting >5 Linear issues
- Spending money outside approved budget
- Modifying production env vars / deploy configs (Vercel, Railway, Fly, etc.)
- Sending to anyone in EU/UK/CA without entry in a `consent-list.csv` (GDPR/CAN-SPAM)
- Creating or modifying secrets (`.env`, `~/.aws/credentials`, `~/.ssh/`, password managers)
- Anything matching `/careful` patterns (the orchestrator integrates with `/careful` if active in session)

## Edge cases — bias toward yellow

- Action mentions "delete" but in a non-destructive sense (e.g., delete a draft email) → green if scoped to artifacts dir, yellow if it touches user-facing state
- Email reply that quotes a real customer → yellow
- Linear comment under 50 chars on an internal-only issue with no @mentions → green
- Code edit that only touches comments / docs → still yellow (low risk but external-visible)
- Web form fill with no submit → green
- Web form submit on an allowlisted domain (defined in `~/.autopilot/config.json` field `green_domains`) → green
- Skill graduation (move from `auto/` to `~/.claude/skills/`) → yellow (always)

## Auditor's job

The auditor reads the proposed action and re-classifies it. If the orchestrator picked green but the auditor sees yellow signals, audit returns FAIL_REPLAN with note `tier_escalation`. The orchestrator then queues an approval.

This means: it is OK for the orchestrator to err on the side of green during initial classification, because the auditor will catch escalations. But egregious red actions should be caught by the orchestrator BEFORE dispatch (don't waste a subagent turn).

## How to read this file in the loop

When classifying a task, look up the action it would take in the section above. If the action matches multiple tiers, **pick the highest (most cautious)**. If the action is not listed at all, classify as **yellow** by default and add a note to the journal so this doc can be improved.
