# Designing output-quality evals

Read this before writing or changing `evals/evals.json`.

## File format

```json
{
  "skill_name": "csv-analyzer",
  "evals": [
    {
      "id": 1,
      "slug": "top-months-chart",
      "prompt": "I have a CSV of monthly sales in sales_2025.csv. Find the top 3 months by revenue and make a bar chart.",
      "expected_output": "A bar chart image of the top 3 months by revenue, with labelled axes and values.",
      "files": ["evals/files/sales_2025.csv"],
      "assertions": [
        {"text": "A PNG chart file was produced", "check": {"type": "file_exists", "path": "*.png"}},
        "The chart shows exactly 3 months",
        "Both axes are labelled"
      ]
    }
  ]
}
```

| Field | Required | Notes |
|---|---|---|
| `id` | yes | Unique. Names the folder `eval-<id>` unless `slug` is set |
| `slug` | no | Readable folder name, `eval-<slug>` |
| `prompt` | yes | The user message, verbatim |
| `expected_output` | yes | What success looks like, in words. The judge reads it |
| `files` | no | Paths relative to the skill, copied into the run's working folder by file name. `{"src": "evals/files/a.csv", "dest": "data/a.csv"}` picks the destination |
| `assertions` | later | Strings (LLM judge) or `{text, check}` objects (code) |

Fixtures live in `evals/files/`. The runner leaves `evals/` out of the copy of the skill each run sees, so the test set and expected answers are not readable by the agent being tested.

## Writing prompts

- Start with 2-3. Expand only after a first round of results.
- Vary phrasing, detail, and formality: one casual ("hey can you clean up this csv"), one precise ("Parse data/input.csv, drop rows where column B is null, write data/output.csv").
- Include at least one edge case: malformed input, an unusual request, an instruction the skill words ambiguously.
- Use realistic context: file paths, column names, a reason. "Process this data" tests nothing.
- Prompts must be self-contained. The run starts with no history and no knowledge of the skill's author.
- For skills that call remote systems (Jira, Azure DevOps, databases), do not point evals at real systems. Test the parts that work offline, or stub the endpoint, or leave the skill to the trigger eval and manual testing.

## Writing assertions

Add them after reading the first outputs.

Good: verifiable, specific, countable. "The output file is valid JSON." "The report includes at least 3 recommendations." "The commit subject is 72 characters or fewer."

Weak: "The output is good" (ungradable). "Uses exactly the phrase 'Total Revenue: $X'" (brittle: correct output worded differently fails).

Not everything needs an assertion. Style, visual design, and "feels right" go to human review.

### Code checks

Use these for anything mechanical; they are more reliable than a judge. `path` is relative to the run's `outputs/` folder and may use wildcards; `path: "reply"` means the agent's final reply.

| `type` | Fields | Passes when |
|---|---|---|
| `file_exists` | `path` | a matching file exists |
| `file_absent` | `path` | no matching file exists |
| `json_valid` | `path` | the file parses as JSON |
| `contains` | `path`, `value` | the text contains `value` (case-insensitive) |
| `not_contains` | `path`, `value` | it does not |
| `regex` | `path`, `pattern` | the pattern matches (ignore case, multiline) |
| `min_lines` | `path`, `value` | at least `value` non-empty lines |
| `json_path_equals` | `path`, `key` (dotted), `value` | the JSON value equals `value` as text |

### LLM-judged assertions

A plain string is graded by a read-only headless run that reads the output files and reply. The judge is told: PASS needs quoted evidence, a label without substance is a FAIL, and anything it cannot check (such as an image it cannot see) is a FAIL. If a judge run errors, the assertion fails with the error as evidence; it never silently passes. Spot-check a few judged results by reading the evidence.

### Review the assertions themselves

After each round, look for assertions that are too easy (pass with and without the skill), too hard (fail everywhere), or unverifiable from outputs alone. `Measure-SkillEval.ps1` flags the first two. Fix them before the next iteration, or the pass rate will not mean anything.

## Baselines

| Baseline | Use when |
|---|---|
| `without_skill` (default) | First evaluation of a new skill: does it help at all? |
| `old_skill` | Improving a skill: is the new version better than the last? Snapshot before editing: `Copy-Item <skill> <workspace>\skill-snapshot -Recurse` |
| `none` | You only want the with-skill numbers, for example while debugging an assertion |

## Skills that need scripts or tools

A skill whose workflow runs shell commands cannot complete under `-Approve edits`. Use `-Approve all` for that eval after telling the user; commands run unprompted inside the run's working folder, so keep fixtures disposable. For skills that need credentials, a database, or network access, evaluate only the offline parts.

## Limits to state in the report

- A model-graded pass is not proof. Say which assertions were code-checked and which were judged.
- One run per eval cannot show variance. Say so, or use `-Runs 3`.
- The agent under test is the machine's default model. Results may differ on other models.
