# Trigger evals and description optimisation

Read this before writing `evals/trigger_queries.json` or rewriting a description.

## Why the description matters

Agents load only each skill's `name` and `description` at startup and read the full SKILL.md only when a task seems to match. The description carries the whole trigger. Too narrow and the skill never loads; too broad and it loads for the wrong requests.

Agents consult skills mainly for tasks beyond what they can do alone. A trivial one-step request may not trigger even a perfect description, so test with tasks that need the skill's knowledge.

## Writing a good description

- Imperative: "Use this skill when..." and what the user is trying to achieve, not how the skill works inside.
- Name the user's words: file types, tools, verbs. Include cases where the user does not name the domain ("even if they don't mention CSV").
- Be a little pushy: list the contexts where it applies.
- State hard limits that would waste a load ("Windows only", "read-only", "does not support X"), and point at neighbouring skills ("For structure checks use `skill-tidy`").
- Short paragraph. Hard limit: 1024 characters.

Weak: `Process CSV files.`
Better: `Analyze CSV and tabular data files: summary statistics, derived columns, charts, cleaning. Use when the user has a CSV, TSV, or Excel file and wants to explore, transform, or visualize the data, even if they do not say "CSV" or "analysis".`

## Writing queries (`evals/trigger_queries.json`)

```json
[
  {"query": "I've got a spreadsheet in ~/data/q4_results.xlsx with revenue in col C and expenses in col D, can you add a profit margin column and flag anything under 10%?", "should_trigger": true},
  {"query": "whats the quickest way to convert this json file to yaml", "should_trigger": false}
]
```

About 20 queries: 8-10 should-trigger, 8-10 should-not-trigger.

**Should-trigger** queries vary in: phrasing (formal, casual, typos), explicitness (names the domain vs describes the need), detail (terse vs full of paths and backstory), and complexity (single step vs buried in a longer workflow). The most useful ones are those where the skill would help but the link is not obvious from the wording.

**Should-not-trigger** queries must be **near-misses**: they share keywords or concepts with the skill but need something else. "Write a fibonacci function" tests nothing. For a CSV-analysis skill, "update the formulas in my Excel budget spreadsheet" and "write a script that loads each CSV row into Postgres" are real tests. Also use the repo's other skills as negatives: the request that `skill-tidy` or `commit` should own.

Make them realistic: file paths, personal context ("my manager asked..."), specific names and values, casual language.

The file gains a `"set": "train"|"validation"` field on first run. Do not rearrange it afterwards, or runs will not be comparable.

## Running

```powershell
pwsh -File scripts/Test-SkillTrigger.ps1 -Skill <skill-dir> -Label v1
```

Each query runs 3 times (`-Runs`). A run triggered if the agent called `load_skill` for this skill. Pass means trigger rate >= 0.5 for should-trigger queries and < 0.5 for should-not. 20 queries x 3 runs is 60 model calls; get the user's agreement first, or use `-Set train` while iterating.

If a run errored, the rate is understated. Fix the error (model, network) before trusting it.

## The loop

1. Run the current description on train and validation (`-Label v1`).
2. List the **train** failures: should-trigger queries that did not trigger, should-not queries that did.
3. Revise from the train failures only:
   - Missed triggers: the description is too narrow. Broaden the scope or add the missing contexts.
   - False triggers: too broad. Say what the skill does not do, and where the boundary with neighbouring skills is.
   - Do not paste keywords from failed queries (overfitting). Find the category they represent.
   - Stuck after several rounds: try a structurally different framing rather than another tweak.
4. Test the candidate without touching SKILL.md: `-Description "..." -Label v2`.
5. Repeat for up to five rounds, or until train queries pass.
6. Choose the candidate with the best **validation** pass rate. It may not be the last one.
7. With the user's approval, write it into SKILL.md. Confirm it is under 1024 characters and passes `fuseraft skills validate <skill-dir>`.
8. Check on 5-10 new queries that were in neither set. These are the honest test of generalisation.

If results do not improve, the problem is probably the queries (too easy, too hard, mislabelled), not the description.

## Reading results

`results.json` in `<skill>-workspace/triggers/<label>/` holds the description tested, per-query trigger counts, and pass rates for all, train, and validation. Per-run transcripts are in `q<NN>-run<K>/transcript.jsonl`; open one to see what the agent did instead of loading the skill.
