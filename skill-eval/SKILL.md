---
name: skill-eval
description: "Evaluate another Agent Skill with evidence instead of a hunch: run test prompts with and without the skill (or against its previous version) in clean headless sessions, grade assertions, aggregate pass rate, time, and token cost into a benchmark, and test whether the skill's description triggers on the right prompts. Trigger when the user asks to evaluate, test, benchmark, measure, or compare a skill, asks whether a skill actually helps or improves output, wants evals or test cases for a skill, wants to tune a skill's description or trigger rate, or asks why a skill does not load. For structure, link, and spec problems use skill-tidy instead."
compatibility: "Requires the fuseraft CLI on PATH with a working model and key (each run is a headless `fuseraft exec`, so evals cost tokens). Windows PowerShell 5.1 or PowerShell 7+. The skill under test must not also be installed in ~/.fuseraft/skills."
---

# Skill Eval

Test a skill the way agentskills.io recommends: realistic prompts, a baseline, graded assertions, a benchmark, a human look, then iterate. This answers "does the skill work reliably, and better than no skill?". Spec and structure checks belong to `skill-tidy`.

Two evals, run separately:

| Eval | Question | Script |
|---|---|---|
| Output quality | Does the skill make results better, and at what cost? | `Invoke-SkillEval.ps1`, `Invoke-SkillEvalGrader.ps1`, `Measure-SkillEval.ps1` |
| Triggering | Does the description make agents load it (and only when they should)? | `Test-SkillTrigger.ps1` |

All scripts are in `scripts/`. Run them as `pwsh -File <script>`, or without `pwsh`: `powershell -NoProfile -ExecutionPolicy Bypass -File <script>`.

## Safety and cost

- Every run is a real model call. Before the first run, state the plan and rough size (evals x configurations x runs, or queries x runs) and get the user's go-ahead. A starter set is 2-3 evals x 2 configurations x 1 run.
- Runs happen in throwaway folders inside `<skill>-workspace/`, never in the user's project. Do not point a run at real data; copy a fixture into `evals/files/`.
- `--approve edits` (the default) lets a run write files in its own folder but not run shell, git, or http. Use `-Approve all` only when the skill cannot work without scripts, and tell the user that shell runs unprompted.
- Trigger runs are always read-only.
- The skill folder is copied into each run, minus `evals/`, so a run cannot read its own test set or expected answers.
- Never edit the skill under test, delete a workspace, or install or remove a global skill without being asked. The workspace is the evidence trail; keep it.

## Preconditions

1. **Global install collision.** If the skill is installed in `~/.fuseraft/skills` (`fuseraft skills list`), every run sees it, including the baseline. The scripts refuse to run. Ask the user to run `fuseraft skills remove <name>` for the eval and reinstall afterwards. Do not do it yourself.
2. **Spec-valid skill.** Run `fuseraft skills validate <skill-dir>` first. An invalid skill may not load at all, which looks like a trigger failure.
3. **A model that can run unattended.** `fuseraft doctor` should pass.

## Output-quality eval

### 1. Write test cases (`<skill>/evals/evals.json`)

Read the skill's SKILL.md first, then draft 2-3 cases. Follow [references/eval-design.md](references/eval-design.md) for the file format, what makes a good prompt, and how to write assertions. Show the draft to the user before running. Essentials:

- Prompts are what a user would really type: casual and precise mixes, file names, context. At least one edge case.
- Add input fixtures under `evals/files/` and list them in `files`.
- Do not write assertions yet, unless the skill's output is mechanically checkable. You rarely know what good looks like until you have seen a run.

### 2. Run

```powershell
pwsh -File scripts/Invoke-SkillEval.ps1 -Skill <skill-dir>
```

This creates `<skill>-workspace/iteration-N/eval-<id>/{with_skill,without_skill}/` with `outputs/`, `timing.json`, `reply.md`, `transcript.jsonl`. Each run is a new process in a new folder, so context is clean.

- Improving an existing skill: snapshot the current version first, then compare against it with `-Baseline old_skill -BaselineSkill <snapshot-dir>`.
- `-Runs 3` gives a `stddev`; with one run per eval, read raw pass counts and the delta instead.
- `-DryRun` prints the plan and writes nothing.
- The console flags `CONTAMINATED` (baseline loaded the skill) and `FAILED` runs. A contaminated baseline invalidates that comparison; report it, do not average it in.

### 3. Add assertions, then grade

Read the outputs and transcripts from iteration 1 yourself. Then add `assertions` to each case in `evals.json` (see the reference): verifiable, specific, not brittle. Prefer `{"text": ..., "check": {...}}` code checks for anything mechanical; plain strings go to an LLM judge that must quote evidence.

```powershell
pwsh -File scripts/Invoke-SkillEvalGrader.ps1 -Skill <skill-dir> -Iteration 1
```

Writes `grading.json` beside each run. Existing grades are kept unless `-Force`.

### 4. Aggregate and analyse

```powershell
pwsh -File scripts/Measure-SkillEval.ps1 -Skill <skill-dir> -Iteration 1
```

Writes `benchmark.json` (mean and stddev of pass rate, seconds, tokens, cost per configuration, and the delta against the baseline) and prints findings. Act on them as follows:

| Finding | Meaning | Action |
|---|---|---|
| `ALWAYS-PASS` | Passes with and without the skill | Remove or tighten: it measures nothing |
| `ALWAYS-FAIL` | Fails everywhere | Fix the assertion, or the case is too hard |
| `SKILL-VALUE` | Passes only with the skill | The skill's value. Find which instruction did it |
| `SKILL-REGRESSION` | Worse with the skill | Read both transcripts; the skill is misleading the agent |
| `FLAKY` | Inconsistent across runs | Ambiguous instructions; add an example or sharpen the wording |
| `NOT-LOADED` | `with_skill` run never loaded the skill | Description did not trigger, so that run tested nothing. Go to the trigger eval |
| `CONTAMINATED` | Baseline loaded the skill | Comparison invalid |
| `SLOW`, `TOKEN-HEAVY` | Over 2x the median | Read that transcript for the bottleneck |

Judge the delta as cost against benefit: a large pass-rate gain for a modest token increase is worth it; doubled tokens for a few points is not. A skill that scores no better than the baseline is a finding: say so plainly.

### 5. Human review

Assertions only check what you thought to ask. Show the user the actual outputs next to the grades for each case (open files, quote replies) and ask for specific feedback. Save it as `iteration-N/feedback.json`: `{"eval-<id>": "specific complaint, or empty string if fine"}`. "Missing axis labels" is useful; "looks bad" is not.

### 6. Iterate

Using failed assertions, the feedback, and the transcripts (the transcripts say *why*), propose edits to SKILL.md and show them to the user. Apply only what they approve. Guidance for the edits:

- Generalise. Fix the underlying issue, not the specific test prompt.
- Keep the skill lean. Remove instructions the transcripts show were wasted effort; if pass rate has plateaued after adding rules, try removing some.
- Explain why ("do X because Y goes wrong") instead of bare ALWAYS/NEVER.
- If every run wrote the same helper script, bundle it under `scripts/`.

Snapshot the skill, apply the edit, then rerun with a new iteration number (`-Baseline old_skill` against the snapshot, or `without_skill` again). Compare with `Measure-SkillEval.ps1 -Iteration N+1 -Compare N`. Stop when the user is satisfied, feedback is empty, or iterations stop improving.

## Trigger eval

Use this when the skill is not loading, loads when it should not, or the user wants a better description. Follow [references/trigger-eval.md](references/trigger-eval.md) for writing the queries and the optimisation loop.

```powershell
pwsh -File scripts/Test-SkillTrigger.ps1 -Skill <skill-dir> -Label v1
pwsh -File scripts/Test-SkillTrigger.ps1 -Skill <skill-dir> -Label v2 -Description "candidate text"
```

- Queries live in `<skill>/evals/trigger_queries.json`: about 20, half should-trigger and half should-not, the negatives being near-misses. Draft them, show the user, then run.
- The first run assigns each query to `train` (60%) or `validation` (40%) and saves it. The split then stays fixed.
- Revise the description from **train** failures only. Pick the best candidate by **validation** pass rate; the last one is not always the best. Do not add keywords copied from failed queries; address the category they represent.
- Keep the description under 1024 characters. Apply the winner to SKILL.md only after the user approves, and confirm with 5-10 fresh queries that were never in either set.

A one-step request the agent can do with basic tools may not trigger any skill, however good the description. Phrase should-trigger queries around work that needs the skill's specialised knowledge.

## Report

Lead with the answer: does the skill beat the baseline, by how much, at what cost. Then the numbers (pass rate, time, tokens per configuration), the notable findings, and the recommended next step. State what was not tested, and any run that failed or was contaminated. Do not commit workspace folders; they are ignored by the repo `.gitignore`. If the user wants a commit, use the `commit` skill.
