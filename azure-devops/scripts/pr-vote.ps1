<#
.SYNOPSIS
Casts a review vote on an Azure DevOps pull request through REST.

.DESCRIPTION
Votes as the identity that owns the PAT (looked up through connectionData), unless -ReviewerId is
given. This records a review decision under that person's name, so only run it when that person
has actually decided. Branch policies are not affected; the vote only counts toward them.

.PARAMETER Id
Pull request ID (required).

.PARAMETER Vote
Vote to cast: approve (default, 10), approveWithSuggestions (5), reset (0, clears your vote),
waitForAuthor (-5), or reject (-10).

.PARAMETER ReviewerId
Identity ID to vote as. Defaults to the identity that owns the PAT.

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
pwsh -File scripts/pr-vote.ps1 -Repo MyRepo -Id 123

.EXAMPLE
pwsh -File scripts/pr-vote.ps1 -Repo MyRepo -Id 123 -Vote waitForAuthor
#>
[CmdletBinding()]
param(
    [string]$Org,
    [string]$Project,
    [string]$Repo,
    [ValidateSet('auto', 'cli', 'rest')][string]$Backend = 'auto',
    [ValidateSet('json', 'table', 'tsv')][string]$Output = 'json',
    [int]$Id,
    [ValidateSet('approve', 'approveWithSuggestions', 'reset', 'waitForAuthor', 'reject')][string]$Vote = 'approve',
    [string]$ReviewerId
)

$ErrorActionPreference = 'Stop'
$detail = ($VerbosePreference -eq 'Continue')
$VerbosePreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot '_ado_common.ps1')

Assert-AdoRequiredParameter -Bound $PSBoundParameters -Name 'Id'
$Backend = $Backend.ToLowerInvariant()
$Output = $Output.ToLowerInvariant()
$voteNames = @('approve', 'approveWithSuggestions', 'reset', 'waitForAuthor', 'reject')
$Vote = Resolve-AdoChoice -Value $Vote -Choices $voteNames
$voteValues = @{ approve = 10; approveWithSuggestions = 5; reset = 0; waitForAuthor = -5; reject = -10 }

try {
    $context = Resolve-AdoContext -Org $Org -Project $Project -Repo $Repo -IncludeRepo
    $repoName = Assert-AdoContextValue -Context $context -Key 'repo' -Description 'repository name'
    $availability = Get-AdoBackendAvailability -Context $context
    $resolvedBackend = Resolve-AdoBackend -Requested $Backend -Availability $availability -Supported 'rest'
    if ($resolvedBackend -ne 'rest') { throw (New-AdoError 'pr-vote.ps1 currently supports only the REST backend') }

    $reviewer = $ReviewerId
    if (-not (Test-AdoValue $reviewer)) {
        # connectionData is organization-level and is only served under a preview api-version.
        $connection = Invoke-AdoRest -Context $context -Method GET -Path '_apis/connectionData' -ApiVersion '7.0-preview'
        $reviewer = Get-AdoItem (Get-AdoItem $connection['data'] 'authenticatedUser') 'id'
        if (-not (Test-AdoValue $reviewer)) { throw (New-AdoError 'Could not determine the identity that owns the PAT; pass -ReviewerId') }
    }

    $voteValue = [int]$voteValues[$Vote]
    $path = '_apis/git/repositories/' + (ConvertTo-AdoQuote -Text $repoName) + '/pullRequests/' + $Id + '/reviewers/' + (ConvertTo-AdoQuote -Text $reviewer)
    $response = Invoke-AdoRest -Context $context -Method PUT -Project $context['project'] -Path $path -Body ([ordered]@{ vote = $voteValue })

    $data = $response['data']
    if ($null -eq $data) { $data = [ordered]@{} }
    $payload = [ordered]@{
        operation = 'pr-vote'
        backend   = $resolvedBackend
        context   = (New-AdoContextPayload -Context $context -Availability $availability -RequestedBackend $resolvedBackend -IncludeRepo -Detail:$detail)
        request   = [ordered]@{ repo = $repoName; id = $Id; reviewer_id = $reviewer; vote = $Vote; vote_value = $voteValue }
        result    = [ordered]@{
            reviewer     = (Get-AdoItem $data 'displayName')
            reviewer_id  = (Get-AdoItem $data 'id')
            unique_name  = (Get-AdoItem $data 'uniqueName')
            vote         = (Get-AdoItem $data 'vote')
            is_required  = (Get-AdoItem $data 'isRequired')
            has_declined = (Get-AdoItem $data 'hasDeclined')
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
