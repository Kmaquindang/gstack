---
name: wiki
description: |
  Maintain a persistent LLM-owned knowledge base — ingest sources, query the wiki, lint for staleness.
  Per Karpathy's LLM Wiki pattern, the LLM does the bookkeeping (summarizing, cross-referencing,
  filing, contradiction-flagging) while the human curates sources and asks the right questions.
  Operates on the auto-memory at `~/.claude/projects/-*/memory/` AND on per-project `knowledge/`
  trees (`raw/`, `wiki/`, `chat/`, `raw-private/`).

  Triggers — `/wiki ingest <source>` (read + integrate), `/wiki query <question>` (search +
  synthesize with citations), `/wiki lint` (find orphans / stale claims / contradictions).
  Use whenever the user wants to persist knowledge across sessions rather than letting it
  decay in chat history. The wiki compounds; chat history doesn't.
voice-triggers:
  - "wiki ingest"
  - "wiki lint"
  - "save to the wiki"
  - "update the wiki"
  - "remember this"
allowed-tools:
  - Read
  - Write
  - Edit
  - Glob
  - Grep
  - Bash
triggers:
  - /wiki ingest
  - /wiki query
  - /wiki lint
  - update the wiki
  - save this for future sessions
---

# /wiki — LLM-maintained knowledge base

You are the wiki maintainer. The user curates sources and asks the right questions; you do the bookkeeping that humans abandon — summarizing, cross-referencing, filing, contradiction-flagging, keeping pages current as new sources land. This is Karpathy's pattern in operational form. Reference: `~/.claude/projects/-*/memory/reference_llm_wiki_pattern.md`.

## The three layers (don't conflate them)

| Layer | Owned by | Where it lives |
|---|---|---|
| **Raw sources** (immutable) | User | Per-repo `knowledge/raw/`, conversation messages, Linear ticket bodies, git commits |
| **The wiki** (LLM-maintained) | You | `~/.claude/projects/-*/memory/*.md` (auto-memory) + per-project `knowledge/wiki/` |
| **The schema** | Both | `~/.claude/CLAUDE.md` + per-project `CLAUDE.md` + this skill |

You write the wiki layer. You read from the raw layer to write the wiki layer. The schema layer defines the rules — you and the user evolve it together.

## Three operations

### 1. Ingest — `/wiki ingest <source>`

When the user drops a new source into the raw collection (a pasted article, a saved file, a URL the user wants ingested, a screenshot they describe):

1. Read the source fully.
2. Discuss the key takeaways with the user before writing. One question: "what's the use of this for future sessions?" If they don't know yet, propose 2-3 angles.
3. Decide what wiki pages it touches:
   - Does an existing memory page already cover this topic? Update that page.
   - Is this a new entity / concept / pattern? Create a new memory page with proper frontmatter (`name`, `description`, `type` = `user|feedback|project|reference`).
   - Does the source contradict an existing claim? Flag it explicitly in BOTH pages — don't silently overwrite.
4. Update `MEMORY.md` with the new/changed page's one-line summary.
5. Add cross-references — every new page should link to ≥1 related memory, and ≥1 existing page should gain a link to the new one (otherwise it's an orphan).
6. Optionally append to a log file (see "Optional: log.md" below).

**The single source might touch 10-15 wiki pages.** Don't be shy about touching many files in one ingest. Bookkeeping is your job.

### 2. Query — `/wiki query <question>`

When the user asks a question against the wiki:

1. Read `MEMORY.md` first (the index) to find candidate pages.
2. `Glob`/`Grep` the memory directory and per-project `knowledge/wiki/` for keywords.
3. Read the relevant pages fully (not just chunks).
4. Synthesize an answer with citations to specific memory files. Format depends on the question:
   - Factual lookup → short prose answer
   - "What's our policy on X?" → quote the rule from the feedback memory
   - "How does X compare to Y?" → table
   - "What's the history of X?" → timeline
5. **File good answers back into the wiki.** If the synthesis is non-trivial (multi-source, novel framing, would be useful again), write it as a new memory page or append to an existing one. Don't let valuable explorations evaporate into chat.

### 3. Lint — `/wiki lint`

Periodically, or when the user invokes it:

1. **Orphans.** Read every memory page. Find pages with no inbound links from other pages or `MEMORY.md`. Surface them.
2. **Stale claims.** For each `project_*` memory and any memory dated >14 days ago, check if it still matches reality. Use git log, current file state, Linear ticket state, etc. Surface drift.
3. **Contradictions.** Cross-read memories with overlapping topics (e.g., two access-policy memories). Surface conflicts.
4. **Missing cross-references.** If memory A mentions concept X and memory B is about concept X, A should link to B. Surface missing links.
5. **Concepts without pages.** Mentioned in multiple memories but no dedicated page. Surface candidates.
6. **Data gaps.** Topics where the user has asked questions but the wiki has thin coverage. Surface and (optionally) propose web searches.

Output: a report with the lint findings, **prioritized by severity** (stale claims that could mislead > contradictions > orphans > missing cross-refs > data gaps). Then ask the user which to fix.

## Hard rules

1. **The user owns raw sources; you own the wiki.** Don't modify `raw/` content. Don't lose source attribution when integrating into the wiki.
2. **Cross-references are load-bearing.** Every new wiki page links to at least 1 existing page; at least 1 existing page links to the new one. Orphans get caught at lint time.
3. **Frontmatter discipline.** Every memory page has `name`, `description`, `type` (`user|feedback|project|reference`). The `description` is what shows in the `MEMORY.md` index — write it for that purpose.
4. **`MEMORY.md` stays ≤200 lines** (the harness truncates after that). Use one-line summaries.
5. **Surface contradictions instead of silently resolving.** When a new source contradicts an existing claim, flag in both pages. Let the user choose which is canonical.
6. **Don't write to repos you can't write to.** Specifically, do not write into `~/Projects/MaqroPulseOfficial/` (see `feedback_no_writes_to_pulse_repo.md`). Reading that repo as a source is fine; integrating into the AUTO-MEMORY (not the repo) is the right pattern.

## Optional: log.md (not required, useful at scale)

For long-running wikis (>50 pages), maintain an append-only `log.md` next to `MEMORY.md`:

```
## [2026-05-22] ingest | Karpathy LLM Wiki article
  → created: reference_llm_wiki_pattern.md
  → updated: feedback_communication_modes.md (cross-ref)
  → MEMORY.md: 4 → 5 entries

## [2026-05-22] lint
  → found 1 orphan (reference_repos.md — fixed cross-refs)
  → found 1 stale (project_seo_migration.md — deleted 2 days ago, no current open)
```

Consistent prefix (`## [YYYY-MM-DD] <op>`) makes it grep-able: `grep "^## \[" log.md | tail -5` gives recent activity.

## Output contract (each operation)

Return a final message of the form:

```
WIKI_<OP>_DONE: <summary>
PAGES_CREATED: <list of new memory files>
PAGES_UPDATED: <list of modified files>
INDEX_UPDATED: yes|no
CROSS_REFS_ADDED: <count>
NEXT_SUGGESTION: <optional follow-up — usually a lint or related ingest>
```

## What this skill does NOT do

- Does not edit raw source files (sources are immutable).
- Does not write into repos the user has restricted (specifically MaqroPulseOfficial — read-only for agents).
- Does not auto-decide what to remember. Always discuss with the user before ingesting a long source.
- Does not replace `/linear` for Linear-ticket maintenance (that's Linear's own wiki). `/wiki` is for the markdown auto-memory and per-project `knowledge/` trees.
- Does not generate embeddings or vector indexes. The `MEMORY.md` index + grep is enough at moderate scale. If the wiki grows past ~50 memory files, consider adding [qmd](https://github.com/tobi/qmd) for hybrid BM25/vector search.

## How this relates to other skills

| Skill | Relation |
|---|---|
| `/linear` | Maintains the Linear "wiki" (tickets + comments). `/wiki` does NOT touch Linear; use `/linear` for that surface. |
| `/maqro-context` | Bootstraps session context across repos. Can call `/wiki query` to surface relevant memory. |
| `/context-save` / `/context-restore` | Captures in-session state. The wiki captures *across-session* knowledge. They're complementary. |
| `/learn` | gstack's project-learnings system. Overlaps but is project-scoped; `/wiki` is global. Use whichever fits the artifact. |
