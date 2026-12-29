# Pull request scripts

Full reference for the pull request scripts in `scripts/`. All scripts currently require `-Backend rest` (or `auto`, which resolves to `rest`). See the top-level `README.md` for environment variables and common flags shared across all scripts.

Every script has a Python twin (`pr-list.py`, `pr-vote.py`, and so on) that takes the same options as lowercase, hyphenated flags: `--id`, `--repo`, `--vote`, `--merge-strategy`.

#### `scripts/pr-list.ps1`
Lists pull requests for a repository through REST.

Supported flags:
- `-Status <all|active|completed|abandoned>` - default `active`. Use `all` to include completed and abandoned pull requests.
- `-CreatorId`, `-ReviewerId` - filter by identity ID
- `-SourceBranch`, `-TargetBranch` - filter by branch
- `-Top`, `-Skip` - paging

#### `scripts/pr-get.ps1`
Retrieves a pull request by ID through REST, with optional threads and linked work item references.

#### `scripts/pr-create.ps1`
Creates a pull request through REST and returns its ID and web URL. The source branch must already be pushed to the remote.

Supported flags:
- `-Title` (required)
- `-SourceBranch` (required) - short (`my-feature`) or full (`refs/heads/my-feature`) name
- `-TargetBranch` - default `main`
- `-Description` - Markdown, sent as written; Azure DevOps allows at most 4000 characters
- `-Draft` - create the pull request as a draft
- `-WorkItemId` - work item ID(s) to link, as a quoted comma-separated list: `-WorkItemId "101,102"`
- `-ReviewerId` - reviewer identity GUID(s), as a quoted comma-separated list

Azure DevOps rejects a second active pull request for the same source and target pair, and the script reports that message. Branch policies and required reviewers set on the server still apply. The Python twin takes `--source-branch`, `--target-branch`, `--work-item-id` and `--reviewer-id`; the last two can also be repeated.

Example:

```powershell
pwsh -File scripts/pr-create.ps1 -Backend rest -Repo MyRepo -SourceBranch my-feature -Title "Add feature" -Description "What and why."
```

#### `scripts/pr-update.ps1`
Updates a pull request through REST. It sends only the fields you pass, so everything else is left alone, and it needs at least one change.

Supported flags:
- `-Id` (required)
- `-Title`
- `-Description` - Markdown; **replaces** the existing description rather than appending, and at most 4000 characters. Pass `""` to clear it.
- `-TargetBranch` - short or full name
- `-Draft` / `-Publish` - turn the pull request into a draft, or take it out of draft (not both)
- `-Status <active|abandoned>` - `abandoned` abandons the pull request; `active` reactivates an abandoned one

It cannot complete (merge) a pull request; use `pr-complete.ps1`. It does not change linked work items or reviewers. The Python twin takes `--id`, `--title`, `--description`, `--target-branch`, `--draft`, `--publish` and `--status`.

Example:

```powershell
pwsh -File scripts/pr-update.ps1 -Backend rest -Repo MyRepo -Id 123 -Title "Better title" -Description "New text."
```

#### `scripts/pr-comment.ps1`
Adds a pull request discussion thread through REST. Without `-FilePath` it is a general comment on the pull request; with `-FilePath` (and optionally line numbers) it is attached to that file.

Supported comment flags:
- `-Id`
- `-Comment`
- `-Status`
- `-CommentType`
- optional `-FilePath`
- optional `-RightFileStartLine`, `-RightFileStartOffset`, `-RightFileEndLine`, `-RightFileEndOffset`

Example:

```powershell
pwsh -File scripts/pr-comment.ps1 -Backend rest -Repo MyRepo -Id 123 -Comment "Please add a null check here."
```

#### `scripts/pr-vote.ps1`
Casts a review vote on a pull request through REST. It votes as the identity that owns the PAT, which it looks up itself, so you do not pass your own ID. This records a decision under that person's name; only run it when they have actually decided.

Supported flags:
- `-Id`
- `-Vote <approve|approveWithSuggestions|reset|waitForAuthor|reject>` - default `approve`. `reset` clears your vote.
- optional `-ReviewerId` - vote as a different identity instead of the PAT owner

The vote only counts toward branch policies; it does not bypass them. A pull request that is already completed or abandoned cannot be voted on (`TF401181`).

Example:

```powershell
pwsh -File scripts/pr-vote.ps1 -Backend rest -Repo MyRepo -Id 123
```

#### `scripts/pr-complete.ps1`
Completes (merges) a pull request through REST. It reads the pull request first and completes it against that exact source commit, so the merge fails rather than picking up commits pushed afterwards.

Branch policies are always enforced; there is no bypass option. If the pull request does not yet meet a policy such as a minimum number of approvals, the server rejects the request and the script reports its message. If auto-complete is already set on the pull request, it may merge on its own as soon as the policy is met, and this script will then report that the pull request is already completed.

Supported flags:
- `-Id`
- `-MergeStrategy <noFastForward|squash|rebase|rebaseMerge>` - default `noFastForward` (a real merge commit)
- optional `-MergeCommitMessage` - defaults to the message already on the pull request
- `-DeleteSourceBranch` - off by default, since one release branch is often the source of several pull requests
- `-TransitionWorkItems` - off by default

It refuses a pull request that is not active, is a draft, or whose merge status is not `succeeded`.

Example:

```powershell
pwsh -File scripts/pr-complete.ps1 -Backend rest -Repo MyRepo -Id 123
```
