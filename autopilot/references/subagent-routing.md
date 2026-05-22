# Subagent Routing

5 specialist subagents. Pick by task kind. When unsure, default to planner for decomposition.

## Routing table

| Task kind / signal | Subagent | Notes |
|--------------------|----------|-------|
| Goal decomposition, replan, prioritization | `autopilot-planner` | Always after a redirect or audit FAIL_REPLAN |
| Web research, market scan, competitor analysis | `autopilot-researcher` | Uses `/browse` + WebSearch + WebFetch |
| Reading docs / API references | `autopilot-researcher` | If output is research notes; if output is code, use builder |
| Code edit, scaffold, refactor, run tests | `autopilot-builder` | Yellow tier on code edits |
| Capability gap → new skill needed | `autopilot-builder` | Builder dispatches `anthropic-skills:skill-creator` |
| Linear issue / comment / state change | `autopilot-comms` | Yellow tier |
| Email draft (any recipient) | `autopilot-comms` | Draft is green; send is yellow |
| Telegram outbound (other than the user's own chat) | `autopilot-comms` | Yellow tier |
| Adversarial review before commit | `autopilot-auditor` | Always before external-effect actions |

## When to dispatch multiple subagents in parallel

Only when tasks are truly independent. Examples:
- 3 separate research questions → dispatch 3 researchers in one Agent block
- Drafting an email AND drafting a Linear ticket about the same milestone → comms agent twice in parallel

Never parallelize:
- Planner (only one plan at a time)
- Builder (file edits collide)
- Auditor (sequential by design — audits one artifact)

## Subagent state expectations

Every dispatch passes:
1. `goal.md` content (sliced if long)
2. The task's section of `plan.md`
3. The artifacts subdirectory the subagent should write to
4. The journal slice relevant to this task

Subagents return:
1. Their output (research notes / code diff / draft / verdict)
2. A status: `complete`, `needs_followup`, `blocked`, `escalate`
3. (Optional) `capability_gap` if they hit a missing skill

The orchestrator parses the return, audits if needed, commits or escalates.

## Escalation paths

- Subagent returns `blocked` → orchestrator marks task blocked, notifies user
- Subagent returns `escalate` → orchestrator increases tier to yellow at minimum, queues approval
- Subagent returns `capability_gap` → builder is dispatched with the gap, may produce a new skill via `anthropic-skills:skill-creator`
- Auditor returns FAIL → task marked failed, journal updated, no retry
- Auditor returns FAIL_REPLAN → planner re-dispatched with audit notes

## Tool sets per subagent

Recorded here for sanity-checking the agent files:

- **planner**: Read, Write, WebSearch, Agent
- **researcher**: Read, Write, WebSearch, WebFetch, Bash (only `~/.claude/skills/gstack/browse/dist/browse <args>` and a few other allowlisted commands)
- **builder**: Read, Write, Edit, Bash, Agent
- **comms**: Read, Write, plus Linear MCP tools, Gmail MCP tools, Bash (for `notify.sh` to Telegram)
- **auditor**: Read, Bash (read-only), WebSearch

The auditor never edits, never sends, never dispatches another subagent. It reads, reasons, and returns a verdict.
