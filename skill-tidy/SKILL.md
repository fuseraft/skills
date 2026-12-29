---
name: skill-tidy
description: "Audit and tidy other Agent Skills in a skills repository: check SKILL.md frontmatter against the spec, find broken references/ and scripts/ links, orphaned files, stray backups and build output, encoding problems in PowerShell scripts, bloated SKILL.md bodies, and README drift. Audits first, then fixes only what the user approves. Trigger when the user asks to tidy, clean up, lint, audit, review, or organize a skill or the skills folder, or asks why a skill will not validate."
compatibility: "Requires Windows PowerShell 5.1 or PowerShell 7+ (pwsh) for the audit script. git is optional; it lets the audit tell tracked files from untracked ones. fuseraft is optional, for `fuseraft skills validate`."
---

# Skill Tidy

Tidy a folder of skills in two phases: **audit** (read-only), then **fix** (only what the user approves). Never fix during the audit.

## Safety

- The audit script changes nothing. Run it freely.
- Do not edit, move, or delete anything until the user has approved that specific finding or group of findings.
- Deleting a file that git tracks is a content decision, not tidying. Ask for each one by name. Untracked or ignored stray files (`*.bak`, `__pycache__`) can be offered as a batch.
- Never delete a skill directory. If a skill looks dead, say so and stop.
- Use `git mv` / `move_file` for renames so history and links can be followed, then fix every link to the old path.
- Do not invent summary, changelog, or report files. The report goes in the reply.
- Do not rewrite the *meaning* of a skill while tightening it. Remove duplication, stale text, and filler; keep every rule, command, and safety constraint.

## Step 1: Scope

If the user named a skill, audit that one. Otherwise audit the whole folder. Do not ask unless the root is unclear; default to the working directory.

## Step 2: Run the audit

```powershell
pwsh -File <this-skill>/scripts/Test-SkillFolder.ps1 -Root <skills-root>
pwsh -File <this-skill>/scripts/Test-SkillFolder.ps1 -Root <skills-root> -Skill <name>
```

Without `pwsh`: `powershell -NoProfile -ExecutionPolicy Bypass -File <script> -Root <skills-root>`.

Add `-AsJson` for machine-readable output. Exit code 1 means at least one ERROR.

Also run the official validator when fuseraft is installed. It is authoritative for the spec:

```bash
fuseraft skills validate <skills-root>/<name>
```

The script covers these checks:

| Check | Severity | Finds |
|---|---|---|
| frontmatter | ERROR / WARN | Missing or mismatched `name`, bad name characters, missing or over-long `description`, no "when to use" phrasing |
| links | ERROR | `references/...`, `scripts/...` paths in SKILL.md that do not exist |
| orphans | INFO | Files in `references/` or `scripts/` that no markdown mentions |
| stray | WARN / INFO | `*.bak`, `*.tmp`, `__pycache__`, `bin/`, `obj/`; WARN when git tracks them |
| encoding | WARN | Non-ASCII `.ps1` without a BOM (Windows PowerShell 5.1 misreads it) |
| size | WARN | SKILL.md body over 500 lines |
| readme | WARN | Skill missing from the README table or Contents, or README entry with no skill |

## Step 3: Judgment pass

The script cannot judge content. After it runs, read each SKILL.md you are tidying and apply [references/checklist.md](references/checklist.md): description quality, duplication between SKILL.md and references, stale instructions, missing safety rules, and sections that belong in `references/`. Add these as findings of your own, marked `JUDGMENT`.

Read before judging. Do not report a content problem from the file name or a skim.

## Step 4: Report, then ask

Present findings grouped by skill, worst first, and number them so the user can pick. Keep it short:

```
jira
  1. ERROR  links     SKILL.md mentions a reference file that does not exist
  2. WARN   stray     .fuseraft/tests/smoke-jira.ps1.bak (untracked or ignored)
azure-devops
  3. JUDGMENT  description does not say when to trigger
```

For each finding give the **proposed fix** in one line. End by asking which to apply: all, a list of numbers, or none. Use `ask_user` with those options when the choice is clear-cut.

Separate the findings into **mechanical** (safe, obvious fix: a broken link, a missing README row) and **content** (changes what a skill says or removes a tracked file). Offer mechanical fixes as a batch; take content fixes one at a time.

## Step 5: Apply approved fixes

- Make the smallest edit that fixes each approved finding. Use `patch_file`, not a rewrite.
- README rows: follow the existing table and section format. See the README "Development" section for conventions.
- A broken link where the target moved: fix the link. Where the target never existed: ask whether to remove the mention or create the file.
- Orphaned file: ask. Either link it from SKILL.md or recommend removal; do not delete on your own.
- Moving detail from a bloated SKILL.md into `references/`: leave a one-line pointer behind with a relative link, and keep the rules a reader needs *before* opening the reference in SKILL.md.

## Step 6: Re-audit and report

Run the script again (and `fuseraft skills validate` when available). Report:

- findings fixed, by number
- findings skipped or declined
- anything the re-audit newly flags

Do not commit unless asked. If the user wants a commit, use the `commit` skill.
