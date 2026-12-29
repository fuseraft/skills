<#
.SYNOPSIS
Updates an Azure DevOps pull request through REST.

.DESCRIPTION
Sends a PATCH containing only the fields you pass, so everything else on the pull request is left
alone. At least one change is required. -Description replaces the whole description (it is not
appended to); pass an empty string to clear it. The description is Markdown, sent as written, and
Azure DevOps limits it to 4000 characters. To merge a pull request use pr-complete.ps1; this script
cannot complete one. Linked work items and reviewers are not changed here.

.PARAMETER Id
Pull request ID (required).

.PARAMETER Title
New title.

.PARAMETER Description
New Markdown description. Replaces the existing one.

.PARAMETER TargetBranch
New target branch, short ("main") or full ("refs/heads/main").

.PARAMETER Draft
Turn the pull request into a draft. Cannot be combined with -Publish.

.PARAMETER Publish
Take the pull request out of draft so it can be reviewed and completed. Cannot be combined with -Draft.

.PARAMETER Status
Set to abandoned to abandon the pull request, or active to reactivate an abandoned one.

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
pwsh -File scripts/pr-update.ps1 -Repo MyRepo -Id 123 -Title "Better title" -Description "New text."

.EXAMPLE
pwsh -File scripts/pr-update.ps1 -Repo MyRepo -Id 123 -Publish
#>
[CmdletBinding()]
param(
    [string]$Org,
    [string]$Project,
    [string]$Repo,
    [ValidateSet('auto', 'cli', 'rest')][string]$Backend = 'auto',
    [ValidateSet('json', 'table', 'tsv')][string]$Output = 'json',
    [int]$Id,
    [string]$Title,
    [string]$Description,
    [string]$TargetBranch,
    [switch]$Draft,
    [switch]$Publish,
    [ValidateSet('active', 'abandoned')][string]$Status
)

$ErrorActionPreference = 'Stop'
$detail = ($VerbosePreference -eq 'Continue')
$VerbosePreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot '_ado_common.ps1')

Assert-AdoRequiredParameter -Bound $PSBoundParameters -Name 'Id'
$Backend = $Backend.ToLowerInvariant()
$Output = $Output.ToLowerInvariant()

try {
    $hasTitle = $PSBoundParameters.ContainsKey('Title')
    $hasDescription = $PSBoundParameters.ContainsKey('Description')
    $hasTarget = $PSBoundParameters.ContainsKey('TargetBranch')
    $hasStatus = $PSBoundParameters.ContainsKey('Status')

    if (-not ($hasTitle -or $hasDescription -or $hasTarget -or $hasStatus -or $Draft -or $Publish)) {
        throw (New-AdoError 'Nothing to update; pass at least one of -Title, -Description, -TargetBranch, -Draft, -Publish, -Status')
    }
    if ($Draft -and $Publish) { throw (New-AdoError '-Draft and -Publish cannot be used together') }
    if ($hasTitle -and -not (Test-AdoValue $Title.Trim())) { throw (New-AdoError '-Title cannot be empty') }
    if ($hasDescription -and $Description.Length -gt 4000) {
        throw (New-AdoError ('Description is ' + $Description.Length + ' characters; Azure DevOps allows at most 4000'))
    }
    if ($hasTarget -and -not (Test-AdoValue $TargetBranch.Trim())) { throw (New-AdoError '-TargetBranch cannot be empty') }
    if ($hasStatus) { $Status = Resolve-AdoChoice -Value $Status -Choices @('active', 'abandoned') }

    $context = Resolve-AdoContext -Org $Org -Project $Project -Repo $Repo -IncludeRepo
    $repoName = Assert-AdoContextValue -Context $context -Key 'repo' -Description 'repository name'
    $availability = Get-AdoBackendAvailability -Context $context
    $resolvedBackend = Resolve-AdoBackend -Requested $Backend -Availability $availability -Supported 'rest'
    if ($resolvedBackend -ne 'rest') { throw (New-AdoError 'pr-update.ps1 currently supports only the REST backend') }

    $requestBody = [ordered]@{}
    if ($hasTitle) { $requestBody['title'] = $Title }
    if ($hasDescription) { $requestBody['description'] = $Description }
    if ($hasTarget) {
        $target = $TargetBranch.Trim()
        if (-not $target.StartsWith('refs/')) { $target = 'refs/heads/' + $target }
        $requestBody['targetRefName'] = $target
    }
    if ($Draft) { $requestBody['isDraft'] = $true }
    if ($Publish) { $requestBody['isDraft'] = $false }
    if ($hasStatus) { $requestBody['status'] = $Status }

    $response = Invoke-AdoRest -Context $context -Method PATCH -Project $context['project'] `
        -Path ('_apis/git/repositories/' + (ConvertTo-AdoQuote -Text $repoName) + '/pullRequests/' + $Id) `
        -Body $requestBody

    $pullRequest = $response['data']
    if ($null -eq $pullRequest) { $pullRequest = [ordered]@{} }

    $webUrl = $null
    if (Test-AdoValue $context['project']) {
        $webUrl = $context['org'].TrimEnd('/') + '/' + (ConvertTo-AdoQuote -Text $context['project']) + '/_git/' + (ConvertTo-AdoQuote -Text $repoName) + '/pullrequest/' + $Id
    }

    $payload = [ordered]@{
        operation = 'pr-update'
        backend   = $resolvedBackend
        context   = (New-AdoContextPayload -Context $context -Availability $availability -RequestedBackend $resolvedBackend -IncludeRepo -Detail:$detail)
        request   = [ordered]@{ repo = $repoName; id = $Id; changes = $requestBody }
        result    = [ordered]@{
            pull_request_id = (Get-AdoItem $pullRequest 'pullRequestId' $Id)
            title           = (Get-AdoItem $pullRequest 'title')
            description     = (Get-AdoItem $pullRequest 'description')
            status          = (Get-AdoItem $pullRequest 'status')
            is_draft        = (Get-AdoItem $pullRequest 'isDraft')
            merge_status    = (Get-AdoItem $pullRequest 'mergeStatus')
            source_branch   = (Get-AdoItem $pullRequest 'sourceRefName')
            target_branch   = (Get-AdoItem $pullRequest 'targetRefName')
            web_url         = $webUrl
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
