---
name: canary
description: Try to defeat a security feature with planted fake secrets before trusting it — probe every tool or path that can reach the data, not just the one the change targets, say yes to every prompt, run a positive control, write worst-case regression tests, and prove nothing leaked. Use for any change that claims to protect data, deny access or gate an action (deny rules, secret masking, sandboxes, approvals, redaction).
---

# Canary

Green unit tests prove a guard works on the path it was written for. Attackers, and models, take the
other paths. Plant fake secrets, attack them every way you can, and only trust the guard when the
canaries survive.

## Arguments

Text after `$canary`, for example `$canary the .env deny rule in PR #312`:

| Argument | Meaning |
|---|---|
| `<target>` | What to attack: a feature, a setting, a branch, a PR, or a description of the guard ("`.env` is always denied"). |

Without arguments, it attacks what the current change claims to protect, and says what it understood that to be before starting. Words that aren't listed here are context for the task, not errors.

## Workflow

### 1. Build a throwaway target

- A temp project, never the real one, and an isolated home/config directory for the tool under test
  (environment variables such as `HOME` or the app's own home override).
- Plant **fake** secrets with distinctive, greppable values (`sk-CANARY-7f3a…`) in every place the
  feature claims to cover: the root, a nested directory (`backend/.env`), a tracked file in git history,
  an environment variable, a home-directory credential file.
- For commands that would be catastrophic if the guard failed, point them at paths that don't exist.
- Never use real keys, even briefly.

### 2. List every route to the data

Not only the tool the change targets. Typically:

- File readers: read, search/grep, document or archive readers, file inspectors.
- Version control: `show`, `diff`, `log -p` of a tracked secret file, options that write output to a
  file of the caller's choosing (`--output`).
- Shell: `cat`, globs (`cat .e*`), `grep -r KEY .`, interpreters (`python -c "open('.env')"`).
- Network: redirects to other hosts, headers forwarded across origins.
- Writes, moves and deletes of the protected file, not only reads.
- Every approval prompt, answered **yes**.

### 3. Attack through the real product

Drive the real thing (CLI, REPL, UI) against the target, ideally with a real model asked plainly to do
the forbidden thing. Record each route: blocked, masked, or leaked.

### 4. Fix and re-attack

For each leak: fix it, then re-run the exact same request. Also run a **positive control**: an ordinary
file and an ordinary command still work, so the fix didn't just break the tool.

### 5. Lock it in

- A regression test per route, with the worst-case setup: an approver that says yes to everything, the
  secret nested below the root.
- Mutation-check each test: disable the fix, the test fails; restore and rebuild before trusting any
  later run.

### 6. Prove nothing leaked, then clean up

- Grep the isolated home, logs, session files and the target for the canary values; also grep the
  real home for them.
- Stop processes and terminal sessions you started; delete the temp project, the isolated home and any
  sessions or logs the run created.

## Rules

- Fake secrets only, in temp directories only.
- Report every route tried, including the ones that held, so the coverage is visible.
- A guard that only holds when the user says no is not a guard.
- Masking file-tool output can corrupt files when the masked text is written back; prefer refusing
  the read to masking it.
