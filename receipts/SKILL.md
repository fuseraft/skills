---
name: receipts
description: Prove a claim before it shapes the work — a commit message's reason, a design doc's rationale, a library's documented behaviour, an agent's account of what it just did. Check for corroboration, read the source of the pinned version, read the event log, run a cheap live repro, and report the evidence, not a verdict. Use when an old reason is about to block or justify a change, when the user asks "can we prove it?", or when an agent reports a problem with its own tools.
---

# Receipts

A reason written down once is not a fact. This skill turns a claim into evidence, or shows it no longer
holds, before it decides anything.

## Arguments

Text after `$receipts`, for example `$receipts cf897d2 says grok returns empty completions with 54 tools`:

| Argument | Meaning |
|---|---|
| `<claim>` | The claim to check, in the user's words, or where it lives: a commit hash, `file:line`, a doc section, or a session id whose log should be read. |

Without arguments, it checks the claims the current conversation is leaning on, and lists them first so the user can narrow it. Words that aren't listed here are context for the task, not errors.

## When to Use

- A commit message, code comment, issue or design doc gives a technical reason, and that reason is
  about to block, justify or shape new work.
- A claim about a third-party library or framework ("X doesn't support Y", "Z shares state").
- An agent, including you, describes a failure in its own recent actions or tools.
- The user asks "can we prove it?", "is that still true?", "says who?"

Don't use it for claims nothing depends on.

## Workflow

### 1. State the claim exactly

Quote it, with its source (commit hash, file and line, doc section, session id) and its date. Write
down what would be true if it holds, and what would be true if it doesn't. A claim you can't make
falsifiable can't be settled; say so.

### 2. Look for corroboration

- `git log -S` / `git log -G` for the code it talks about; the commit's diff and its PR.
- A test that encodes it, an issue that reported it, a comment that repeats it independently.
- Whether the thing it describes still exists (the model, the API, the version, the code path).

One source with no test and no issue is a lead, not evidence.

### 3. Check the right source

| Claim about | Check |
|---|---|
| A library or framework | Its source **at the version the project pins** (lockfile, package reference, `git merge-base --is-ancestor`), not the latest docs or memory |
| Runtime or model behaviour | A small live repro: a throwaway config or script, a few runs, the real provider if credentials are available |
| What an agent did | The tool-call event log or session file: the arguments it sent and the results it got, not its narration |
| This codebase | The code and tests as they are now; run them |

Keep repros in a scratch directory outside the repo.

### 4. Report the evidence

For each claim: **holds**, **doesn't hold**, or **can't tell**, followed by the evidence (runs and their
output, `file:line` citations, the log lines). If it held once but not now (a retired model, an older
version), say that; the decision built on it may still stand for other reasons.

### 5. Fix the record

If the claim was wrong, correct where it lives (the doc, the comment, the plan) in the same change that
acts on it, or note it as a follow-up. If it held, add the evidence (a test, a dated note) so the next
person doesn't have to prove it again.

## Rules

- Never relay a historical reason as fact without saying it's unverified.
- Never trust an agent's account of its own actions over the log.
- Prefer a cheap live repro to an argument, when credentials and cost allow.
- Separate the claim from the decision: a wrong justification doesn't always mean a wrong decision.
