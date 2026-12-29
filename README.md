# Skills Repository

This repository contains reusable skills for the fuseraft Agent Skills ecosystem — database operations, document generation, commits, sandboxed experimentation, data-flow mapping, terminal screenshots, Azure DevOps, disk cleanup, auditing and evaluating skills, and engineering discipline: getting a plan ready, building it, proving claims, attacking security features, and hardening tests. Most are stack-neutral; a few are tied to a language or platform, which the table below and each section call out.

## Skills at a glance

| Skill | What it does | Requires |
| ----- | ------------ | -------- |
| [dbconnect](#dbconnect-skill) | Test connectivity, inspect schema, and run guarded SQL against SQL Server or Oracle | .NET 10 SDK to build the CLI; the wrappers call `dbconnect.exe` (Windows) |
| [build-docx](#build-docx-skill) | Convert GitHub-flavored Markdown to a Word document | .NET 10 SDK |
| [sandbox-test](#sandbox-test-skill) | Verify a .NET change in a throwaway console harness before touching production code | .NET SDK, PowerShell |
| [commit](#commit-skill) | Stage and commit with a conventional-commit message | git |
| [datamap](#datamap-skill) | Map data flow through a C# codebase to a validated JSONL data map and CSV | PowerShell 5.1+ |
| [terminal-screenshot](#terminal-screenshot-skill) | Capture a real terminal screenshot on an isolated display | Linux/X11: Xvfb, tmux, wmctrl, ImageMagick, a GTK terminal |
| [azure-devops](#azure-devops-skill) | Work items, pull requests, repositories, and pipeline runs in Azure DevOps | PowerShell 5.1+ or 7+ (or Python 3), a personal access token |
| [disk-cleanup](#disk-cleanup-skill) | Find the largest folders on a Windows machine and prune only what the user approves | Python 3, PowerShell 5.1+ (Windows) |
| [mise-en-plan](#mise-en-plan-skill) | Iterate on a PLAN.md until it is ready to build: verify claims, settle unknowns, get decisions | Nothing |
| [service](#service-skill) | Build a ready plan phase by phase, with as-built notes, and review the whole before any PR | Nothing |
| [receipts](#receipts-skill) | Prove a claim (old rationale, library behaviour, an agent's self-report) before it shapes the work | Nothing |
| [canary](#canary-skill) | Try to defeat a security feature with planted fake secrets, through every route to the data | Nothing |
| [mutant-hunt](#mutant-hunt-skill) | Harden new tests before a commit: flake loops, mutation checks, CI's culture | A test runner (examples use .NET) |
| [skill-tidy](#skill-tidy-skill) | Audit the skills in a repository against the spec and fix only what the user approves | PowerShell 5.1+ |
| [skill-eval](#skill-eval-skill) | Measure whether a skill improves results, at what cost, and whether its description triggers | fuseraft with a working model, PowerShell 5.1+ |

## Using a skill

Each directory is a self-contained skill: a `SKILL.md` plus optional `references/` and `scripts/`. To make one available to fuseraft agents, install it from a clone of this repository:

```bash
fuseraft skills add azure-devops       # copies the skill into ~/.fuseraft/skills and indexes it
fuseraft skills list                   # show installed skills
fuseraft skills validate azure-devops  # check SKILL.md against the Agent Skills specification
```

A skill can also be used per project by placing it under `.agents/skills/` (or `.fuseraft/skills/`) in that project's directory.

## Contents

### dbconnect Skill

A skill for database connectivity testing, schema inspection, and SQL execution using the dbconnect CLI tool.

**Location:** `dbconnect/`

**Key Features:**
- Test SQL Server or Oracle (Kerberos) connectivity, with named connections kept in `*.connections` files
- Inspect database schema and run SQL text or SQL files, including migrations (SQL Server `GO` batch separators are split and run as separate batches)
- Read-only by default: INSERT/UPDATE/DELETE/MERGE/DDL/EXEC are blocked before a connection is opened unless `--allow-write` is passed
- Console output is capped at 200 rows (`--max-rows`); CSV exports (`--output`) are never truncated
- `--format table|json` output and a `--timeout` command timeout in seconds

**Structure:**
- `SKILL.md` - The skill definition and procedure
- `references/` - Usage documentation and examples
- `scripts/` - PowerShell and batch wrapper scripts
- `dbconnect/` - The dbconnect CLI tool source code

**Quick Start:**

Build the dbconnect tool:
```powershell
cd dbconnect/dbconnect
.\build.ps1
```

For detailed usage, see:
- [dbconnect CLI README](dbconnect/dbconnect/README.md) - Full CLI documentation
- [dbconnect SKILL.md](dbconnect/SKILL.md) - Skill usage instructions

### build-docx Skill

Converts GitHub-flavored Markdown to a Word document with a single bundled, schema-validated converter (Markdig + the OpenXML SDK). Requires the .NET 10 SDK.

**Location:** `build-docx/`

**Key Features:**
- Headings map to real Word *Heading* styles, and `#anchor` links jump to them
- Nested/ordered/lettered/task lists with real Word numbering, block quotes, GitHub alerts, footnotes
- Pipe and grid tables (alignment, repeating header row, colspan/rowspan), code blocks, images (PNG/JPEG/GIF/BMP, scaled to the page)
- ` ```mermaid ` diagrams rendered in-process to embedded images (Mermaider + Svg.Skia; no browser or Node)
- A safe subset of raw HTML; anything that can't be rendered produces a `warning:` instead of vanishing
- Output is validated against the OpenXML schema and written atomically; local images are confined to an image root

**Structure:**
- `SKILL.md` - The skill definition, supported Markdown, and known degradations
- `scripts/md2docx.cs` - The converter (a single-file .NET app)

**Quick Start:**

```bash
dotnet run build-docx/scripts/md2docx.cs -- report.md report.docx
```

For detailed usage, see:
- [build-docx SKILL.md](build-docx/SKILL.md) - Options, exit codes, supported Markdown, and degradations

### sandbox-test Skill

Builds and runs a throwaway .NET console harness to verify logic before modifying production code. .NET-specific by design.

**Location:** `sandbox-test/`

**Key Features:**
- Detect a .NET project (`*.csproj`, `*.sln`, `global.json`, `Directory.Build.props`) and report its scaffold/build/run/cleanup commands
- Scaffold a minimal, disposable `dotnet new console` harness instead of touching production files
- Instrument with labeled `[DBG]` debug output at every meaningful boundary
- Iterate up to 5 times before stopping to report findings and ask for guidance

**Structure:**
- `SKILL.md` - The skill definition and procedure
- `references/stack-patterns.md` - .NET detection markers, scaffold/build/run/debug patterns
- `scripts/detect_stack.ps1` - .NET project detection helper

**Quick Start:**

Confirm the project is .NET and get its harness commands:
```powershell
pwsh -File sandbox-test/scripts/detect_stack.ps1 <project-root>
```

For detailed usage, see:
- [sandbox-test SKILL.md](sandbox-test/SKILL.md) - Full workflow

### commit Skill

Stages and commits changes using the conventional commit format (`type: description` or `type(scope): description`, imperative mood, staged files named explicitly — never `git add -A`).

**Location:** `commit/`

**Key Features:**
- Enforces conventional subject lines (≤ 72 characters, imperative mood, no trailing period)
- Writes a body only when the change is non-trivial, explaining *why* rather than restating the diff
- Stages only the files that belong to the change — never `git add -A` or `git add .`
- Verifies the resulting commit before reporting it back
- Checks author, committer and signature before a commit is published

**Structure:**
- `SKILL.md` - The skill definition and procedure

**Quick Start:**

No setup required — apply the skill whenever a commit is needed, starting from:
```bash
git status --short && git diff HEAD
```

For detailed usage, see:
- [commit SKILL.md](commit/SKILL.md) - Full workflow and commit-type table

### datamap Skill

Maps data flow through a C# codebase from source (executed SQL via ADO.NET/Dapper, API calls, files) to destination (database tables, API endpoints, files on disk/SFTP/SharePoint, email). Produces a validated JSONL data map and converts it to a deterministic CSV.

**Location:** `datamap/`

**Key Features:**
- Detect SQL (ADO.NET/Dapper), API calls, and file I/O as sources; databases, APIs, files, and email as destinations — Entity Framework is explicitly out of scope since its generated SQL isn't statically visible
- Four-pass workflow: generate structural JSONL, validate, annotate `notes`, validate again, convert to CSV
- Deterministic output: schema validation rejects blank required fields, CSV conversion is RFC 4180-quoted with a fixed column order
- All read/validate/write operations go through PowerShell scripts rather than hand-edited JSONL

**Structure:**
- `SKILL.md` - The four-pass workflow (generate → validate → annotate → validate → convert)
- `references/` - The JSONL schema and field conventions, C# detection patterns (ADO.NET/Dapper/HttpClient/EPPlus/SSH.NET/Graph/etc.), and notes-writing guidance
- `scripts/` - PowerShell 5.1-compatible scripts to append, validate, annotate, and convert the datamap

**Quick Start:**

Generate, validate, and convert a datamap:
```powershell
pwsh -File datamap/scripts/New-DataMapEntry.ps1 -Path datamap.jsonl -FromJson rows.json
pwsh -File datamap/scripts/Test-DataMapJsonl.ps1 -Path datamap.jsonl
pwsh -File datamap/scripts/ConvertTo-DataMapCsv.ps1 -JsonlPath datamap.jsonl -CsvPath datamap.csv
```

For detailed usage, see:
- [datamap SKILL.md](datamap/SKILL.md) - Full four-pass workflow
- [datamap schema reference](datamap/references/schema.md) - Field conventions and sentinel values

### terminal-screenshot Skill

Captures a real screenshot of an actual terminal application running real commands — not an HTML/CSS mockup — on an isolated virtual display that never touches the user's real desktop or real settings. Linux/X11 only: it needs Xvfb, tmux, wmctrl, ImageMagick, and a GTK/X11 terminal emulator (tilix is the verified one).

**Location:** `terminal-screenshot/`

**Key Features:**
- Runs the terminal emulator on an isolated Xvfb display, forced off Wayland (`GDK_BACKEND=x11`) so it can't render on the user's real desktop
- Never uses `gsettings`/`dconf` to theme the session (that routes through the shared D-Bus bus and mutates the user's real app settings); colors are set at runtime only via OSC escape sequences
- Drives real content into the visible session via `tmux send-keys`, polling for a clean prompt instead of guessing sleep durations
- Full teardown-and-reverify checklist, including the sandbox's habit of silently reaping detached background processes between steps
- A variant for recording an animated README GIF from the same isolated display (lossless capture, palette conversion)

**Structure:**
- `SKILL.md` - Critical safety rules plus the full capture/crop/cleanup workflow

**Quick Start:**

No setup required — read the two Critical Safety Rules first, then follow the numbered workflow starting from:
```bash
for c in tilix xterm kitty alacritty gnome-terminal konsole foot wezterm; do command -v "$c" && break; done
```

For detailed usage, see:
- [terminal-screenshot SKILL.md](terminal-screenshot/SKILL.md) - Full workflow and both safety rules

### azure-devops Skill

Work items, pull requests, repositories, and pipelines in Azure DevOps through a shared set of PowerShell scripts (Windows PowerShell 5.1 or PowerShell 7+, no other runtime). Every script also has a Python 3 twin that uses only the standard library. Works against both Azure DevOps Services and on-prem Azure DevOps Server through the REST API; an `az` CLI backend is planned.

**Location:** `azure-devops/`

**Key Features:**
- Work items: create (with acceptance criteria), get, query, update fields/state, comment, list comments, delete
- Pull requests: list, get, create, update, comment, vote, and complete; repositories: list and code search
- Pipelines: list and filter runs by pipeline, branch, state, and result
- Consistent `-Backend auto|cli|rest` selection, with REST as the dependable path for on-prem collections
- Configured through `ADO_URL`, `ADO_PROJECT`, `ADO_PAT`, and optional `ADO_REPO`

**Structure:**
- `SKILL.md` - The skill definition, environment contract, and backend strategy
- `README.md` - Script usage and examples
- `references/` - Per-area script references (work items, pull requests, repositories, pipelines, foundation)
- `scripts/` - The PowerShell scripts and their shared `_ado_common.ps1`, and the Python twins and their shared `_ado_common.py`

**Quick Start:**

Check the environment and CLI/REST prerequisites:
```powershell
pwsh -File azure-devops/scripts/check-ado-prereqs.ps1
```

For detailed usage, see:
- [azure-devops SKILL.md](azure-devops/SKILL.md) - Scope, environment, and backend strategy
- [azure-devops README](azure-devops/README.md) - Script usage and examples

### disk-cleanup Skill

Finds what is using disk space on a Windows machine, normally the user profile, and deletes only what the user approves. Sizes are measured by a script, not guessed.

**Location:** `disk-cleanup/`

**Key Features:**
- Ranks folders by size with `largest_folders.py`, skipping symlinks and junctions
- Sorts candidates into regenerable (caches, build output) and irreversible, and lists what must never be touched
- Checks a repository for uncommitted files, unpushed commits and stashes before it is removed
- Deletes one approved target at a time, with a dry run, an age filter and a guard against apps that are still running

**Structure:**
- `SKILL.md` - The scan, propose, approve and delete workflow
- `references/cleanup-targets.md` - What is safe to remove, what is irreversible, and what to leave alone
- `scripts/` - `largest_folders.py`, `Test-RepoSafeToDelete.ps1`, `Remove-CleanupTarget.ps1`

**Quick Start:**

```powershell
python disk-cleanup/scripts/largest_folders.py $env:USERPROFILE -n 30 -d 2
```

For detailed usage, see:
- [disk-cleanup SKILL.md](disk-cleanup/SKILL.md) - The workflow and the safety rules

### mise-en-plan Skill

Gets a plan ready to build, the way *mise en place* gets a kitchen ready to cook. It loops over a `PLAN.md` until nothing stands between the user and Phase 1, then stops. It writes to the plan, never the product. Stack-neutral.

**Location:** `mise-en-plan/`

**Key Features:**
- A standard plan shape: the question, where we are (checked against the code), phases, uncertainties, open questions with leanings, dated decisions, cross-cutting rules, status
- Sorts every gap into a **fact** or **experiment** (the agent settles it), a **decision** (put to the user one at a time, with a recommendation), or an **external** blocker (recorded, not guessed)
- Records each finding in the plan with its evidence and a `Checked YYYY-MM-DD` date
- Stops at an explicit readiness bar, when only external blockers remain, or when a round settles nothing new; never builds, commits or opens PRs

**Structure:**
- `SKILL.md` - The plan shape, the readiness bar, the loop, and its rules

**Quick Start:**

No setup required. Ask the agent to get a plan ready, for example: "mise-en-plan PLAN.md before we start Phase 1."

For detailed usage, see:
- [mise-en-plan SKILL.md](mise-en-plan/SKILL.md) - Full loop and readiness bar

### service Skill

Builds a plan that `mise-en-plan` got ready, one phase at a time, and keeps the plan true while it does. Stack-neutral.

**Location:** `service/`

**Key Features:**
- Each phase: build, prove (unit tests, mutation checks, a live test the way a user would reach it), then dated as-built notes with deviations and open items
- Keeps the status checklist current and updates later phases when a deviation changes them
- No PR offers between phases; asks only when an uncovered decision, a broken premise or an outside blocker comes up
- Ends with a fresh full test run and a review of the whole change, then offers commit, PR or merge in one question

**Structure:**
- `SKILL.md` - Before the first phase, each phase, when to stop and ask, after the last phase

### receipts Skill

Turns a claim into evidence before it decides anything: a commit message's reason, a design doc's rationale, a library's documented behaviour, or an agent's account of its own actions. Stack-neutral.

**Location:** `receipts/`

**Key Features:**
- States the claim falsifiably, with its source and date
- Looks for corroboration (tests, issues, `git log -S`) and checks the right source: library code at the pinned version, a live repro, the tool-call event log
- Reports holds / doesn't hold / can't tell with the evidence, and fixes the record where the claim lives

**Structure:**
- `SKILL.md` - The workflow and where to check each kind of claim

### canary Skill

Attacks a security feature with planted fake secrets before anyone trusts it. Stack-neutral.

**Location:** `canary/`

**Key Features:**
- Distinctive fake secrets in every place the feature claims to cover, in a throwaway project and an isolated home
- Lists every route to the data (file readers, version control, shell globs, interpreters, network redirects, writes) and answers yes to every prompt
- A positive control after each fix, worst-case regression tests that are mutation-checked, and a final grep proving no canary leaked

**Structure:**
- `SKILL.md` - The six-step attack, fix and clean-up workflow

### mutant-hunt Skill

Hardens new tests before a commit: no flakes, no vacuous tests, no works-on-my-machine. Examples use .NET; the method applies to any runner.

**Location:** `mutant-hunt/`

**Key Features:**
- Mutation-checks each regression test (disable the fix, see it fail, restore, rebuild)
- Loops the full suite to expose cross-class flakes, with a symptom-to-cause table for diagnosis
- Reproduces CI's culture and environment, and guards against testing a stale mutant build

**Structure:**
- `SKILL.md` - The workflow, the flake table and the rules

### skill-tidy Skill

Audits the skills in a repository, then fixes only the findings the user approves. The audit script changes nothing.

**Location:** `skill-tidy/`

**Key Features:**
- Checks SKILL.md frontmatter against the Agent Skills spec
- Finds broken `references/` and `scripts/` links, orphaned files, stray backups and build output
- Flags PowerShell encoding problems, bloated SKILL.md bodies, and drift between the skills and the README
- Never deletes a skill, and asks by name before removing any file git tracks

**Structure:**
- `SKILL.md` - The audit-then-fix workflow and its safety rules
- `references/checklist.md` - The judgment checks and the fix rules
- `scripts/Test-SkillFolder.ps1` - The read-only audit (`-AsJson` for machine-readable output)

**Quick Start:**

```powershell
pwsh -File skill-tidy/scripts/Test-SkillFolder.ps1 -Root .
```

For detailed usage, see:
- [skill-tidy SKILL.md](skill-tidy/SKILL.md) - The workflow and the safety rules

### skill-eval Skill

Evaluates a skill with evidence: does it make results better than no skill (or than its previous version), at what cost, and does its description make agents load it when they should? Each run is a headless `fuseraft exec`, so evals cost tokens; the skill states the plan and size and asks before the first run.

**Location:** `skill-eval/`

**Key Features:**
- Runs test prompts with and without the skill in throwaway folders, never in the user's project
- Grades assertions and aggregates pass rate, time, and token cost into a benchmark across iterations
- Tests the description's trigger rate on a train/validation split with repeated runs
- Refuses to run while the skill is also installed globally, since that would contaminate the baseline

**Structure:**
- `SKILL.md` - Both eval workflows, their preconditions and safety rules
- `references/` - `eval-design.md` (writing evals and assertions) and `trigger-eval.md` (description triggering)
- `scripts/` - `Invoke-SkillEval.ps1`, `Invoke-SkillEvalGrader.ps1`, `Measure-SkillEval.ps1`, `Test-SkillTrigger.ps1`, and their shared `SkillEval.Common.ps1`

For detailed usage, see:
- [skill-eval SKILL.md](skill-eval/SKILL.md) - The workflows and the safety rules

## Development

Each skill follows the structure:
- **SKILL.md** - Skill metadata (`name`, `description`, and optionally `compatibility` in the frontmatter), triggers, procedure, and rules
- **references/** - Supporting documentation
- **scripts/** - Executable wrappers and helper scripts

Conventions:
- Check a skill with `fuseraft skills validate <skill-directory>` before committing it.
- PowerShell scripts are written to run on Windows PowerShell 5.1 as well as PowerShell 7+ (see `datamap` and `azure-devops`): no ternary or `??` operators, and ASCII-only source, since 5.1 reads BOM-less UTF-8 files as ANSI.
- Examples show `pwsh -File`. Each SKILL.md that runs scripts also gives the Windows PowerShell 5.1 form, `powershell -NoProfile -ExecutionPolicy Bypass -File`, for machines without `pwsh`.
- Commits use the conventional-commit format described in the [commit skill](commit/SKILL.md).
