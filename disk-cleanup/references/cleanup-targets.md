# Windows cleanup targets

Paths are relative to the user profile (`%USERPROFILE%`). "Guard" is the process that must be closed first (pass it as `-BlockIfRunning`). Sizes are what one real profile showed; treat them as examples.

## Tier 1: regenerable, delete without asking again

These rebuild or re-download on demand. Still report them in the plan.

| Path | Guard | Notes |
|---|---|---|
| `.nuget\packages` | none | Use `dotnet nuget locals global-packages --clear`. The first restore afterward is slow. |
| `AppData\Local\NuGet\v3-cache` | none | Use `dotnet nuget locals http-cache --clear`. |
| `AppData\Roaming\Code\CachedExtensionVSIXs` | `Code` | Cached extension installers. |
| `AppData\Roaming\Code\User\globalStorage\ms-dotnettools.vscode-dotnet-runtime\.dotnet` | `Code` | VS Code's cached .NET runtimes. |
| `AppData\Local\Temp\<n>\vscode-stable-system-x64` | `Code` | Installer leftover. |
| `AppData\Local\Temp\<n>\Roslyn` | none | Compiler cache. |
| `AppData\Local\Temp` | none | Use `-OlderThanDays 2`. Newer files are usually in use. |
| `.local\share\claude\versions\<old>` | none | Keep the version matching the live `.local\bin\claude.exe`. |
| `.local\bin\claude.exe.old.*` | none | Leftover from a past update. |
| `AppData\Local\Google\Chrome\User Data\{Default\Cache, Default\Code Cache, Default\GPUCache, Default\DawnWebGPUCache, Default\DawnGraphiteCache, ShaderCache, component_crx_cache, optimization_guide_model_store, WasmTtsEngine}` | `chrome` | Delete these named folders only. |

### Build output inside projects

- `bin`, `obj`, `packages` (old `packages.config` style) and `node_modules`.
- **Only delete these if they are untracked.** Check with `git -C <repo> ls-files | Select-String '(^|/)bin/'`. If any files are tracked, leave that `bin` alone.
- A `packages` folder needs a `packages.config` next to it so `nuget restore` can rebuild it.
- A `bin` folder with no project file beside it may be an installed or copied build, not build output. Treat it as Tier 2.

### VS Code `workspaceStorage` orphans

Each entry has a `workspace.json` with a `folder` URI. If that folder no longer exists, the entry is dead state. Decode the URI (`file:///c%3A/...`) and use `Test-Path`. Entries with no `workspace.json`, or non-local URIs, are skipped.

## Tier 2: irreversible, needs explicit user approval

None of this is regenerable, and often none of it is in git.

| Path | Guard | Notes |
|---|---|---|
| A whole git repo | n/a | Run `Test-RepoSafeToDelete.ps1` first. |
| A non-repo project folder | n/a | Nothing is backed up. Say so. |
| `AppData\Roaming\Mozilla\Firefox`, `Desktop\Old Firefox Data` | `firefox` | Contains bookmarks and passwords. Ask whether they have been exported. |
| `AppData\Roaming\Notepad++\backup` | `notepad++` | Unsaved-session files. List the largest ones first. Use `-KeepRoot`. |
| Exported data or CSV dumps (for example `source\timehub\files`, `build\data.csv`) | n/a | Ask whether they can be re-exported. |
| A copy of something that also exists as a `.zip` | n/a | Confirm the archive is there before deleting the folder. |
| `AppData\Roaming\npm\node_modules` packages | n/a | Run `npm ls -g --depth=0` and ask which ones to remove. Use `npm rm -g <pkg>`. |

## Never touch without being asked explicitly

- `AppData\Local\Google\Chrome\User Data\Default` itself. It holds bookmarks, passwords, history, extensions and sync data. Only the cache subfolders listed above are Tier 1.
- `.vscode\extensions`, `SQL Developer`, `Python*` user packages. These are installed tools, not caches.
- A folder or tool the **running agent** depends on. Examples are `AppData\Local\fuseraft` and `.local\bin\claude.exe`. Check `Get-Process | Where Path -like "*<name>*"` first.
- A skill's `bin` folder when its `SKILL.md` runs from it (for example `dbconnect\bin\dbconnect.exe`). Read the `SKILL.md` first.
- Unidentified app folders such as `com.adobe.dunamis`, `.openjfx\cache` and `Roaming\Profile\component_crx_cache`. Identify the owner before proposing anything.

## Command gotchas

- `dotnet nuget locals global-packages --clear` is correct. `global-clear` does not exist and fails with exit code 1.
- In `cmd.exe`, `;` does not chain commands. Use `&`, or run through PowerShell.
- PowerShell's `Get-ChildItem -Recurse` follows no junctions by default, but `largest_folders.py` skips them explicitly. Totals from the two can differ.
- A folder's size from `largest_folders.py` at depth 1 includes files directly inside it. Compare the parent total with the sum of its children to spot large loose files (that is how a 232 MB `data.csv` was found hiding in `build`).
