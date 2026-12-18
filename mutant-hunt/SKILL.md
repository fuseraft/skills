---
name: mutant-hunt
description: Harden new tests before a commit — loop the full suite to shake out flakes, mutation-check every regression test (disable the fix, see it fail), rebuild before trusting results, and reproduce CI's culture and environment. Use when about to commit or push new or changed tests, when a test fails only sometimes, or when CI fails but local runs pass. Not for every edit — it's a pre-commit step.
compatibility: Examples use the .NET CLI (dotnet test); the method applies to any test runner.
---

# Mutant hunt

A single green run proves little. A test can pass by luck (a flake waiting to happen), pass without
testing the fix (vacuous), or pass only on your machine (culture, environment). Hunt all three before
the commit, not after CI.

## Arguments

Text after `$mutant-hunt`, for example `$mutant-hunt ReplSkillTurnTests --quick`:

| Argument | Meaning |
|---|---|
| `<tests>` | The new or changed tests to mutation-check: a test class, a filter, or files. Default: the tests changed on this branch. |
| `--quick` | A handful of suite runs instead of the full flake loop, for work that isn't being committed yet. |

Without arguments, it hunts the tests changed on the current branch, with the full loop. Words that aren't listed here are context for the task, not errors.

## When to Use

- New or changed tests are about to be committed or pushed.
- A test fails one run in N.
- CI fails and local runs pass.

When the user hasn't asked to commit, run the suite a handful of times at most and say so; keep the
long loop for the commit.

## Workflow

### 1. Build fresh

Build once from clean source before any loop. Never rely on a build left over from a mutation check:
the binary under test would be the mutant.

```bash
dotnet build
```

### 2. Mutation-check each regression test

For every test that guards a fix:

1. Disable the fix (comment it out, `if (false)`, revert the hunk).
2. Rebuild and run that test: it must **fail**. If it passes, it's vacuous: fix the test.
3. Restore the fix, confirm the source is clean (`git diff`, grep for your mutation marker), rebuild.

Typical vacuous causes: the test never reaches the fixed path, asserts something always true, or the
environment differs from the bug's (for example `localhost` resolving to `::1` while only `127.0.0.1`
was occupied).

### 3. Loop the full suite

Loop the **whole** suite, not a filtered subset: many flakes need cross-class parallelism to show.

```bash
for i in $(seq 1 70); do
  dotnet test --no-build >"run-$i.log" 2>&1 || { echo "FAIL on run $i"; break; }
done
```

Aim for zero failures across ~140 runs (two loops if a tool call has a time cap). Don't rebuild during
a `--no-build` loop.

### 4. Diagnose failures from the log

Read the full stack trace (`grep -E "Error Message" -A25 run-N.log`) before guessing. Common causes:

| Symptom | Usual cause |
|---|---|
| "Address already in use" | Probing a free port, then binding it later; parallel classes race |
| A short string assert fails rarely | It matches inside a random GUID, temp path or timestamp |
| State from another test appears | Shared static, environment variable or home directory; fire-and-forget writes |
| Fails only on CI | Culture, time zone, line endings, path separators, missing tool |

Fix the cause, never add a retry to a test to hide it. Sometimes the flake is a real production race:
treat it as a bug.

### 5. Reproduce CI's environment

Run once with the CI culture and settings, for example `LC_ALL=C LANG=C dotnet test`, when the change
formats numbers, percentages or dates that tests assert on. Prefer explicit formatting in asserted
output over culture-dependent format strings. After pushing, check the CI result rather than assuming
it's green.

## Rules

- Rebuild after every restore; check the source is clean before a loop.
- Assert on the message's own format, never on short digit strings.
- Report the evidence: mutants killed, runs and failures. Leave loop counts out of PR descriptions.
