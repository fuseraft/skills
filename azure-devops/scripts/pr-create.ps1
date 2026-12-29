<#
.SYNOPSIS
Creates an Azure DevOps pull request through REST.

.DESCRIPTION
Opens a pull request from -SourceBranch into -TargetBranch (default main). Branch names may be
given short ("feature/x") or full ("refs/heads/feature/x"). The description is Markdown, which is
what Azure DevOps renders for pull requests, so it is sent as written. Azure DevOps rejects a
second active pull request for the same source and target branch pair; that message is reported
as the error. Branch policies and required reviewers configured on the server still apply.

.PARAMETER Title
Pull request title (required).

.PARAMETER SourceBranch
Branch holding the changes (required). It must already be pushed to the remote.

.PARAMETER TargetBranch
Branch to merge into (default: main).

.PARAMETER Description
Markdown description. Azure DevOps limits it to 4000 characters.

.PARAMETER Draft
Create the pull request as a draft.

.PARAMETER WorkItemId
Work item ID(s) to link, as a quoted comma-separated list, for example "101,102".

.PARAMETER ReviewerId
Identity GUID(s) to add as reviewers, as a quoted comma-separated list.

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
pwsh -File scripts/pr-create.ps1 -Repo MyRepo -SourceBranch my-feature -Title "Add feature" -Description "Why and what."

.EXAMPLE
pwsh -File scripts/pr-create.ps1 -Repo MyRepo -SourceBranch my-feature -TargetBranch release -Title "WIP" -Draft -WorkItemId "101,102"
#>
[CmdletBinding()]
param(
    [string]$Org,
    [string]$Project,
    [string]$Repo,
    [ValidateSet('auto', 'cli', 'rest')][string]$Backend = 'auto',
    [ValidateSet('json', 'table', 'tsv')][string]$Output = 'json',
    [string]$Title,
    [string]$SourceBranch,
    [string]$TargetBranch = 'main',
    [string]$Description,
    [switch]$Draft,
    [string[]]$WorkItemId,
    [string[]]$ReviewerId
)

$ErrorActionPreference = 'Stop'
$detail = ($VerbosePreference -eq 'Continue')
$VerbosePreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot '_ado_common.ps1')

Assert-AdoRequiredParameter -Bound $PSBoundParameters -Name 'Title', 'SourceBranch'
$Backend = $Backend.ToLowerInvariant()
$Output = $Output.ToLowerInvariant()

function ConvertTo-PrRefName {
    param([string]$Name)
    $trimmed = $Name.Trim()
    if ($trimmed.StartsWith('refs/')) { return $trimmed }
    return 'refs/heads/' + $trimmed
}

try {
    if (-not (Test-AdoValue $Title.Trim())) { throw (New-AdoError '-Title cannot be empty') }
    if (-not (Test-AdoValue $SourceBranch.Trim())) { throw (New-AdoError '-SourceBranch cannot be empty') }
    if (-not (Test-AdoValue $TargetBranch.Trim())) { throw (New-AdoError '-TargetBranch cannot be empty') }

    $sourceRef = ConvertTo-PrRefName -Name $SourceBranch
    $targetRef = ConvertTo-PrRefName -Name $TargetBranch
    if ($sourceRef -ceq $targetRef) { throw (New-AdoError 'Source and target branch are the same; there is nothing to merge') }

    if ((Test-AdoValue $Description) -and $Description.Length -gt 4000) {
        throw (New-AdoError ('Description is ' + $Description.Length + ' characters; Azure DevOps allows at most 4000'))
    }

    $workItems = @()
    if ($PSBoundParameters.ContainsKey('WorkItemId')) { $workItems = Expand-AdoListArgument -Values $WorkItemId }
    foreach ($item in $workItems) {
        if ($item -notmatch '^[0-9]+$') { throw (New-AdoError ("Work item ID '$item' is not a number")) }
    }
    $reviewers = @()
    if ($PSBoundParameters.ContainsKey('ReviewerId')) { $reviewers = Expand-AdoListArgument -Values $ReviewerId }

    $context = Resolve-AdoContext -Org $Org -Project $Project -Repo $Repo -IncludeRepo
    $repoName = Assert-AdoContextValue -Context $context -Key 'repo' -Description 'repository name'
    $availability = Get-AdoBackendAvailability -Context $context
    $resolvedBackend = Resolve-AdoBackend -Requested $Backend -Availability $availability -Supported 'rest'
    if ($resolvedBackend -ne 'rest') { throw (New-AdoError 'pr-create.ps1 currently supports only the REST backend') }

    $requestBody = [ordered]@{
        sourceRefName = $sourceRef
        targetRefName = $targetRef
        title         = $Title
        isDraft       = [bool]$Draft
    }
    if (Test-AdoValue $Description) { $requestBody['description'] = $Description }
    if ($workItems.Count -gt 0) {
        $requestBody['workItemRefs'] = @($workItems | ForEach-Object { [ordered]@{ id = [string]$_ } })
    }
    if ($reviewers.Count -gt 0) {
        $requestBody['reviewers'] = @($reviewers | ForEach-Object { [ordered]@{ id = $_ } })
    }

    $response = Invoke-AdoRest -Context $context -Method POST -Project $context['project'] `
        -Path ('_apis/git/repositories/' + (ConvertTo-AdoQuote -Text $repoName) + '/pullrequests') `
        -Body $requestBody

    $pullRequest = $response['data']
    if ($null -eq $pullRequest) { $pullRequest = [ordered]@{} }
    $newId = Get-AdoItem $pullRequest 'pullRequestId'

    $webUrl = $null
    if ((Test-AdoValue $newId) -and (Test-AdoValue $context['project'])) {
        $webUrl = $context['org'].TrimEnd('/') + '/' + (ConvertTo-AdoQuote -Text $context['project']) + '/_git/' + (ConvertTo-AdoQuote -Text $repoName) + '/pullrequest/' + $newId
    }

    $payload = [ordered]@{
        operation = 'pr-create'
        backend   = $resolvedBackend
        context   = (New-AdoContextPayload -Context $context -Availability $availability -RequestedBackend $resolvedBackend -IncludeRepo -Detail:$detail)
        request   = [ordered]@{ repo = $repoName; pull_request = $requestBody }
        result    = [ordered]@{
            pull_request_id = $newId
            title           = (Get-AdoItem $pullRequest 'title')
            status          = (Get-AdoItem $pullRequest 'status')
            is_draft        = (Get-AdoItem $pullRequest 'isDraft')
            merge_status    = (Get-AdoItem $pullRequest 'mergeStatus')
            source_branch   = (Get-AdoItem $pullRequest 'sourceRefName')
            target_branch   = (Get-AdoItem $pullRequest 'targetRefName')
            created_by      = (Get-AdoItem (Get-AdoItem $pullRequest 'createdBy') 'displayName')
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
