# Skill tidy checklist

Judgment checks the audit script cannot do. Read the SKILL.md and its references first, then apply these. Report a finding only when you can point at the line.

## Description (frontmatter)

The description is the only text an agent sees when deciding whether to load the skill. It carries the whole trigger.

- States **what** the skill does and **when** to use it ("Trigger when...", "Use when...").
- Names the concrete words a user would say (file types, tool names, verbs), not just the skill's internal vocabulary.
- States hard limits that would otherwise waste a load (platform, "read-only", "does not support X").
- Under 1024 characters. Long is fine when every clause helps routing; cut clauses that only describe internals.
- No overlap that makes two skills fight for the same request. If two descriptions both claim a request, point them at each other ("For X, use `other-skill` instead.").

Weak: `Help with Jira.`
Better: `Get, search, create, update, comment on, or transition Jira issues and list Software boards. Trigger when the user mentions a Jira issue key or JQL.`

## Structure

- SKILL.md holds what an agent needs on **every** run: when to use it, safety rules, the workflow, the commands.
- `references/` holds lookup material needed on **some** runs: full option tables, schemas, long examples, API detail.
- Anything a reader must know *before* opening a reference stays in SKILL.md. A safety rule moved into a reference is a safety rule that gets missed.
- Each reference is linked from SKILL.md with a line saying when to read it.
- One level of links: SKILL.md to a reference. Avoid reference chains.

## Duplication and staleness

- The same rule written in SKILL.md and in a reference: keep it in one place, link from the other.
- Option tables, flag lists, or script names that no longer match `scripts/`. Check against the real files.
- Instructions naming tools, flags, env vars, or paths that do not exist. Verify before reporting; grep the scripts.
- A "Quick Start" in the README that differs from the SKILL.md commands.
- Commands shown for only one shell where the repo convention shows both (`pwsh -File` and the Windows PowerShell 5.1 form).
- Hard-coded personal paths, server names, or credentials. Credentials are always a finding. Server names may be intentional (for example a named test server); report as INFO and ask.

## Safety content

- A skill that deletes, overwrites, or writes to a remote system states what it will not do and what needs approval.
- Destructive scripts have a dry-run or confirmation path, and SKILL.md says to use it.
- Secrets come from environment variables or a `.env` that is git-ignored; none are in the skill. Check `env.example*` files hold placeholders only.

## Writing

- Imperative, specific, short. "Run X" beats "You may want to consider running X".
- Cut filler: restated headings, "In this section we will...", explanations of things any agent knows.
- Tables for lookups, numbered steps for procedures, bullets for rules. Do not mix them in one block.
- Keep every rule, command, and constraint when tightening. If unsure whether a sentence carries a rule, keep it.

## Files

- Every file in `scripts/` and `references/` is reachable from SKILL.md or a reference.
- Scripts have a header comment or `.SYNOPSIS`, and a usage example in the docs.
- Test fixtures and smoke tests live in a clearly named folder and are git-ignored if they hold captured output. `.bak` copies never belong in the repo.
- Build output (`bin/`, `obj/`, `__pycache__`) is ignored by the repo `.gitignore`.

## README (repo root)

- One row in "Skills at a glance" and one `### <name> Skill` section per skill, same name as the directory.
- The row's "Requires" column matches the SKILL.md `compatibility`.
- Section lists Location, Key Features, Structure, Quick Start, and links, matching its neighbours.
- No section for a skill that has been removed or renamed.

## Fix rules

| Finding | Safe default |
|---|---|
| Broken link, target moved | Fix the link |
| Broken link, target never existed | Ask: remove mention or create file |
| Missing README row/section | Add it, copying the neighbouring format |
| Untracked `.bak`/cache | Offer to delete as a batch |
| Tracked `.bak` or fixture | Ask per file; if approved use `git rm`, not a plain delete |
| Non-ASCII `.ps1` without BOM | Replace non-ASCII characters with ASCII equivalents (preferred), or add a BOM |
| SKILL.md over 500 lines | Propose which sections move to `references/`; do not move until approved |
| Orphaned reference/script | Ask: link it or recommend removal |
| Vague description | Propose new text; apply only when approved |
