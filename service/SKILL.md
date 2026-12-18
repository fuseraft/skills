---
name: service
description: Build a ready PLAN.md phase by phase — implement, test, live-test, write as-built notes and keep the status current — without stopping for a PR until every phase is done, then review the whole. Use when the user says to build, execute, "finish to completion" or "attack" a plan, or after mise-en-plan reports a plan ready.
---

# Service

*Mise en place* gets the kitchen ready; *service* is when the food goes out. This skill builds a plan
that is ready (see the `mise-en-plan` skill) and keeps the plan true while it does.

## Arguments

Text after `$service`, for example `$service --phase 3`:

| Argument | Meaning |
|---|---|
| `<path>` | The plan to build. Default: `PLAN.md` at the repository root. |
| `--phase <n>` | Build only phase *n*, then stop and report instead of moving on. |
| `--from <n>` | Start at phase *n*, treating earlier phases as done (check their status says so). |

Without arguments, it builds every phase not yet marked done, in order. Words that aren't listed here are context for the task, not errors.

## Before the first phase

1. Read PLAN.md, the repo's AGENTS.md / CLAUDE.md, and memory that touches the plan.
2. Check the plan is ready: decisions recorded, Phase 1 concrete, no open blocker on the next phase. If
   it isn't, say what's missing and run `mise-en-plan` first rather than guessing.
3. Agree the delivery shape if the plan doesn't state it: one branch for everything, or a branch and
   PR per phase. Default: one branch, a commit per phase, no PR until the end.
4. Check the starting point is clean: the default branch is up to date, the build and tests pass. A
   test that fails before you start is recorded, not silently fixed inside a phase.

## Each phase

### 1. Build

Implement what the phase delivers, following the repo's conventions and the plan's cross-cutting rules.
Keep to the phase: work that belongs to a later phase waits; work nobody planned goes in the notes as a
follow-up.

### 2. Prove

- Unit tests for the new behaviour, and a regression test for every bug found on the way.
- Mutation-check the tests that guard a fix: disable the fix, see them fail, restore, rebuild.
- Live-test what the phase changes, the way a user would reach it (the real CLI, the real UI, a real
  model), in an isolated home or temp directory. Unit tests alone don't finish a phase.
- If the change protects data or gates an action, try to defeat it (see the `canary` skill).

### 3. Write the as-built notes

Under the phase in PLAN.md, a `Phase N notes (as built, YYYY-MM-DD)` section:

- What was built, naming the files and types a later reader needs.
- **Deviations** from the plan, and why.
- What was live-tested, and the result.
- What's left open or deliberately deferred.

Update the status checklist. If a deviation changes a later phase, change that phase now.

### 4. Report and carry on

One short progress line to the user: phase, result, anything surprising. Don't offer to commit, push or
open a PR between phases; move to the next one.

## Stop and ask only when

- A decision the plan doesn't cover would change what gets built, or the user would reasonably want a
  say (a new dependency, a breaking change, a security trade-off).
- A finding invalidates the plan's premise or a later phase.
- Something outside your control blocks the phase (credentials, an outside team, a service down).

Ask one question with a recommendation, record the answer in the plan's Decisions section, and carry on.

## After the last phase

1. Build and run the whole test suite fresh, as CI would.
2. Review the whole change, not phase by phase: correctness, the plan's cross-cutting rules, leftovers
   (debug output, dead code, scratch files).
3. Fix what the review finds, then re-run the suite.
4. Update the plan's status and write a short summary: what shipped, deviations, open items.
5. Only now offer the next step (commit, PR, merge, release), bundled in one question.

## Rules

- The plan is the record. Anything decided, discovered or deferred goes in it, not only in the chat.
- Never commit, push or open a PR unless the user asked; never release without a separate ask.
- Never edit a frozen or golden test fixture to make a phase pass.
- Don't trust historical rationale to skip work; check it (see the `receipts` skill).
- Clean up live-test state: temp homes, sessions, processes you started.
