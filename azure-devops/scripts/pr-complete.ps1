<#
.SYNOPSIS
Completes (merges) an Azure DevOps pull request through REST.

.DESCRIPTION
Reads the pull request, then sends a completion request for its current source commit so the merge
fails instead of picking up commits pushed after you looked. Branch policies are always enforced;
there is no bypass option. The source branch is kept unless -DeleteSourceBranch is given, because a
release branch is often the source of more than one pull request.

.PARAMETER Id
Pull request ID (required).

.PARAMETER MergeStrategy
Merge strategy: noFastForward (default, a real merge commit), squash, rebase, or rebaseMerge.

.PARAMETER MergeCommitMessage
Merge commit message. Defaults to the message already on the pull request's completion options.

.PARAMETER DeleteSourceBranch
Delete the source branch after the merge. Off by default.

.PARAMETER TransitionWorkItems
Move linked work items to their completed state. Off by default.

.PARAMETER Org
Azure DevOps organization or collection URL (default: ADO_URL).

.PARAMETER Project
Azure DevOps project name (default: ADO_PROJECT).

.PARAMETER Repo
Repository name (default: ADO_REPO).

.PARAMETER Backend
Backend selection mode: auto, cli, or rest. Only REST is implemented.

.PARAMETER Output
Output format: json, table, or tsv.

.PARAMETER Verbose
Adds request detail and a masked PAT preview to the output.

.EXAMPLE
pwsh -File scripts/pr-complete.ps1 -Repo MyRepo -Id 123
#>
[CmdletBinding()]
param(
    [string]$Org,
    [string]$Project,
    [string]$Repo,
    [ValidateSet('auto', 'cli', 'rest')][string]$Backend = 'auto',
    [ValidateSet('json', 'table', 'tsv')][string]$Output = 'json',
    [int]$Id,
    [ValidateSet('noFastForward', 'squash', 'rebase', 'rebaseMerge')][string]$MergeStrategy = 'noFastForward',
    [string]$MergeCommitMessage,
    [switch]$DeleteSourceBranch,
    [switch]$TransitionWorkItems
)

$ErrorActionPreference = 'Stop'
$detail = ($VerbosePreference -eq 'Continue')
$VerbosePreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot '_ado_common.ps1')

Assert-AdoRequiredParameter -Bound $PSBoundParameters -Name 'Id'
$Backend = $Backend.ToLowerInvariant()
$Output = $Output.ToLowerInvariant()
$MergeStrategy = Resolve-AdoChoice -Value $MergeStrategy -Choices @('noFastForward', 'squash', 'rebase', 'rebaseMerge')

try {
    $context = Resolve-AdoContext -Org $Org -Project $Project -Repo $Repo -IncludeRepo
    $repoName = Assert-AdoContextValue -Context $context -Key 'repo' -Description 'repository name'
    $availability = Get-AdoBackendAvailability -Context $context
    $resolvedBackend = Resolve-AdoBackend -Requested $Backend -Availability $availability -Supported 'rest'
    if ($resolvedBackend -ne 'rest') { throw (New-AdoError 'pr-complete.ps1 currently supports only the REST backend') }

    $pullRequestPath = '_apis/git/repositories/' + (ConvertTo-AdoQuote -Text $repoName) + '/pullRequests/' + $Id
    $current = (Invoke-AdoRest -Context $context -Method GET -Project $context['project'] -Path $pullRequestPath)['data']

    $currentStatus = Get-AdoItem $current 'status'
    if ($currentStatus -ne 'active') { throw (New-AdoError ("Pull request $Id is $currentStatus, not active; nothing to complete")) }
    if ([bool](Get-AdoItem $current 'isDraft' $false)) { throw (New-AdoError ("Pull request $Id is a draft")) }
    $mergeStatus = Get-AdoItem $current 'mergeStatus'
    if ($mergeStatus -ne 'succeeded') { throw (New-AdoError ("Pull request $Id merge status is '$mergeStatus', not 'succeeded'")) }

    $sourceCommit = Get-AdoItem (Get-AdoItem $current 'lastMergeSourceCommit') 'commitId'
    if (-not (Test-AdoValue $sourceCommit)) { throw (New-AdoError 'Pull request has no lastMergeSourceCommit to complete against') }

    $message = $MergeCommitMessage
    if (-not (Test-AdoValue $message)) { $message = Get-AdoItem (Get-AdoItem $current 'completionOptions') 'mergeCommitMessage' }

    $completionOptions = [ordered]@{
        mergeStrategy       = $MergeStrategy
        deleteSourceBranch  = [bool]$DeleteSourceBranch
        transitionWorkItems = [bool]$TransitionWorkItems
        bypassPolicy        = $false
    }
    if (Test-AdoValue $message) { $completionOptions['mergeCommitMessage'] = $message }

    $requestBody = [ordered]@{
        status                = 'completed'
        lastMergeSourceCommit = [ordered]@{ commitId = $sourceCommit }
        completionOptions     = $completionOptions
    }

    $response = Invoke-AdoRest -Context $context -Method PATCH -Project $context['project'] -Path $pullRequestPath -Body $requestBody
    $pullRequest = $response['data']
    if ($null -eq $pullRequest) { $pullRequest = [ordered]@{} }

    $payload = [ordered]@{
        operation = 'pr-complete'
        backend   = $resolvedBackend
        context   = (New-AdoContextPayload -Context $context -Availability $availability -RequestedBackend $resolvedBackend -IncludeRepo -Detail:$detail)
        request   = [ordered]@{ repo = $repoName; id = $Id; source_commit = $sourceCommit; completion_options = $completionOptions }
        result    = [ordered]@{
            pull_request_id = (Get-AdoItem $pullRequest 'pullRequestId' $Id)
            title           = (Get-AdoItem $pullRequest 'title')
            status          = (Get-AdoItem $pullRequest 'status')
            merge_status    = (Get-AdoItem $pullRequest 'mergeStatus')
            source_branch   = (Get-AdoItem $pullRequest 'sourceRefName')
            target_branch   = (Get-AdoItem $pullRequest 'targetRefName')
            closed_date     = (Get-AdoItem $pullRequest 'closedDate')
            merge_commit    = (Get-AdoItem (Get-AdoItem $pullRequest 'lastMergeCommit') 'commitId')
            auto_complete   = (Get-AdoItem (Get-AdoItem $pullRequest 'autoCompleteSetBy') 'displayName')
        }
    }
    if ($detail) { $payload['rest'] = [ordered]@{ status_code = $response['status_code']; url = $response['url'] } }

    Write-AdoOutput -Payload $payload -Format $Output
    exit 0
}
catch {
    if (-not (Test-AdoError $_)) { throw }
    Write-AdoOutput -Payload ([ordered]@{ error = $_.Exception.Message }) -Format $Output
    exit 1
}
