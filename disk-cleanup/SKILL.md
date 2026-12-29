---
name: disk-cleanup
description: "Find the largest folders on a Windows machine and safely prune them. Trigger when the user asks what is using disk space, wants to free space, or asks what can be deleted or pruned from their profile or a project tree. Scans with largest_folders.py, classifies candidates as regenerable vs irreversible, checks git state before removing repos, and deletes only what the user approves."
---

# Disk Cleanup

Scan a directory (normally the user profile), rank what is using space, propose what can go, and delete only what the user approves. The scan and the deletions use bundled scripts so results are measured, not guessed.

## When to use

- "What's taking up space?", "free up disk space", "what can we delete/prune?"
- Cleaning a profile, a `source`/`sandbox` tree, or a single project.

Do **not** use this skill to uninstall applications or to clean system folders outside the user profile (`C:\Windows`, `Program Files`).

## Scripts

| Script | Purpose |
|---|---|
| `scripts/largest_folders.py` | Rank folders by size. `python largest_folders.py <dir> -n <top> -d <depth>`. Skips symlinks and junctions. |
| `scripts/Test-RepoSafeToDelete.ps1` | Read-only. Reports uncommitted files, unpushed commits, stashes and remotes. Exit 0 safe, 2 not safe, 3 not a repo. |
| `scripts/Remove-CleanupTarget.ps1` | Delete one target with a running-app guard (`-BlockIfRunning`), `-OlderThanDays`, `-KeepRoot` and `-DryRun`. Prints size freed and `exists-after`. |

Read `references/cleanup-targets.md` before proposing anything. It lists what is regenerable, what is irreversible and what must never be touched.

## Workflow

### 1. Scan

```powershell
python scripts/largest_folders.py $env:USERPROFILE -n 30 -d 2
```

Then drill into the biggest items with `-d 2` or `-d 3` (`AppData`, `.nuget`, `source`, and so on). Run these as separate commands. In `cmd.exe`, `;` does not chain commands, so use `shell="powershell"` for loops.

If a parent total is much larger than the sum of its listed children, there are large loose files. List them with `Get-ChildItem -File | Sort Length -Desc`.

### 2. Investigate before judging

Do not guess from names alone. For each large candidate, check:

- Is it a git repo, and are its `bin`/`obj`/`packages` tracked? (`git ls-files`)
- Is there a project file next to a `bin` folder, or is it a copied build?
- Does a `packages.config` exist, so a restore can rebuild `packages`?
- Is the app running? (`Get-Process`)
- Does something in the session depend on it, such as the agent's own executable or a skill's `bin`?

### 3. Present a plan and ask

Group candidates into three tiers using `references/cleanup-targets.md`:

1. **Regenerable**: caches, build output, old tool versions. Safe to delete.
2. **Irreversible**: data exports, browser profiles, unsaved-session backups, repos, non-repo project folders. Needs explicit approval. Use `ask_user` with concrete sizes.
3. **Leave alone**: installed tools, the user's real browser profile, anything the agent is running from.

State what each deletion costs (for example "the next restore will re-download packages") and name the guard (an app that must be closed). Nothing is deleted until the user answers.

### 4. Delete

- **Repos:** run `Test-RepoSafeToDelete.ps1` first. If it exits 2, stop and report what would be lost. If it exits 3, say that nothing is backed up. Untracked files in an otherwise pushed repo are lost with it, so tell the user what they are (list them).
- **Everything else:** `Remove-CleanupTarget.ps1 -Path <p> [-BlockIfRunning <proc>]`. If it exits 4, the app is running: ask the user to close it, then retry. Do not kill the process.
- Use `-DryRun` first for large or unfamiliar targets.
- Use tool commands for tool-managed caches (`dotnet nuget locals ... --clear`, `npm rm -g`).

### 5. Verify and report

- Each delete line prints `exists-after=False`. If it prints `True`, say so and name the locked files rather than reporting success.
- Rescan with the same `largest_folders.py` command and report before and after totals.
- Report what was skipped and why, and what remains open.

## Rules

- Never delete anything before the user approves the plan. A request to "go ahead and clean up everything you can" still excludes Tier 3 and any exclusions the user states (for example "leave the VS Code extensions alone").
- Never delete the user profile root, a drive root or an installed tool the user excluded.
- Do not delete a repo with uncommitted or unpushed work without an explicit, informed yes.
- A tracked `bin` is source. Leave it.
- Do not close or kill the user's applications. Ask them to.
- If a command fails (non-zero exit), report it and fix the command. Do not claim the space was freed.
- Do not extrapolate. Report only sizes you measured, and say "unverified" for the rest.
