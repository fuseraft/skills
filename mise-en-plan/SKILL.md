---
name: mise-en-plan
description: Iterate on a PLAN.md until it is ready to build — verify every claim against the code, turn unknowns into evidence or spikes, put each decision to the user with a recommendation, and repeat until the readiness bar is met. Use when the user says a plan isn't ready, asks to "firm up", "de-risk", "get ready to attack" or "finish planning" a plan, or before starting Phase 1 of a new PLAN.md. Never builds the plan itself.
---

# Mise en plan

A cook doesn't start until everything is chopped, measured and within reach. This skill does the same
for a plan: it loops over PLAN.md until nothing stands between the user and building Phase 1, then
stops. It writes to the plan; it doesn't write the product.

## Arguments

Text after `$mise-en-plan`, for example `$mise-en-plan docs/PLAN-auth.md --audit`:

| Argument | Meaning |
|---|---|
| `<path>` | The plan to work on. Default: `PLAN.md` at the repository root. |
| `--audit` | One round's audit only: score the plan against the bar and show the gap ledger, without settling anything or asking questions. |

Without arguments, it works on `PLAN.md` and loops until it stops on its own. Words that aren't listed here are context for the task, not errors.

## The plan's shape

If PLAN.md is missing a section, add it. Keep the plan local (git-ignored `PLAN*.md`) unless told
otherwise.

1. **The question** — one sentence: what this work makes true. Then what's out of scope.
2. **Where we are** — a table: area, what exists today, what's missing. Every "exists" cell is checked
   against the code, with the file named.
3. **Find the boundary first** (optional) — what has to be learned before committing to the order of
   the phases, and how the answer changes that order.
4. **Phases** — each one: what it delivers, done-when (tests, docs, live test), what it's blocked on.
   One branch and PR per phase unless the user says otherwise.
5. **Uncertainties** — numbered; each says what is unknown, why it matters, and how it will be settled.
6. **Open questions** — numbered; each with the agent's *leaning*, marked as a leaning, not a decision.
7. **Decisions (date)** — what the user decided, one line each.
8. **Cross-cutting rules** — from AGENTS.md / CLAUDE.md, memory, and the user's standing feedback.
9. **Status** — a checklist, one line per phase; as-built notes go under it later.

## The readiness bar

The plan is ready when all of these hold:

- [ ] The question is one sentence, and scope and non-goals are written down.
- [ ] Every claim about the current system cites a file, symbol, command output or doc, with
      `Checked YYYY-MM-DD`. Nothing is from memory or an old commit message alone.
- [ ] Every uncertainty is **settled** (evidence recorded), **a spike** (a small phase of its own,
      ahead of what depends on it), or **accepted** (the phase that will measure it is named).
- [ ] Every open question is decided by the user, or parked with a default the user agreed to.
- [ ] Every phase has a deliverable, a done-when and its dependencies; no phase depends on a later one.
- [ ] Phase 1's first step is concrete enough to start now: the files to touch and the first test.
- [ ] Anything only someone outside can settle (interviews, a design partner, another team) is listed
      as an external blocker, with what it blocks.

## The loop

Repeat until the bar is met or only external blockers remain.

### 1. Read

PLAN.md, the repo's AGENTS.md / CLAUDE.md, and memory that touches the plan. On round 2 and later, only
what changed.

### 2. Audit

Score the plan against the bar. Write every gap into a ledger, and give each one a kind:

| Kind | Who settles it | How |
|---|---|---|
| **Fact** | The agent | Read the code, docs, git history, package source; run a command |
| **Experiment** | The agent | A throwaway spike, a live test, a decompile, in a scratch directory, not the repo |
| **Decision** | The user | One question at a time, with a recommendation |
| **External** | Someone else | Record it as a blocker; don't guess the answer |

Facts and experiments are never put to the user. Decisions are never made by the agent.

### 3. Settle facts and experiments

Do these first: their answers often dissolve decisions or create new ones. Work in parallel where they
are independent. Record each result in the plan where it belongs, with evidence and date:

> Checked 2026-12-12: a wake's token budget counts only the bot's own calls (`BotWaker`).

When a result contradicts the plan, change the plan and say so in the round summary. A spike that turns
out to need more than an hour becomes a phase instead.

### 4. Put decisions to the user

One at a time, the one that unblocks the most first. Each question stands alone (the user may see only
the question), says what depends on it, and offers 2–4 options with the recommended one first. Record
the answer under **Decisions (date)** straight away, then update everything it touches.

### 5. Report the round

Short: what was settled (and anything that changed the plan), what new gaps turned up, what is left by
kind, and the bar's checklist. Then start the next round without waiting, unless what's left is only
decisions the user has deferred or external blockers.

## Stopping

- **Ready:** say so, show the met bar, and name Phase 1's first step. Don't start it: building is a
  separate request.
- **Blocked externally:** list the blockers and what each holds up. If some phases don't depend on
  them, say which ones could start.
- **Going in circles:** if a round settles nothing new, stop and say what is stuck.

## Rules

- Never build product code, open branches, commit or open PRs while running this skill.
- Spikes live in a scratch directory outside the repo and are deleted or summarized in the plan; no spike code goes in the repo.
- Don't trust historical rationale (commit messages, old plan text, memory): re-check it, and note the
  date you did.
- Keep leanings and decisions apart. A leaning is the agent's; a decision is the user's.
- Don't pad the plan. Each fact has one home; remove what has been superseded rather than adding to it.
- Market figures, quotes or third-party claims stay marked *unverified* until checked against the source.
