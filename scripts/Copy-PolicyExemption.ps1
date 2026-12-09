<#
.SYNOPSIS
    Copies a policy exemption to the matching assignment (same initiative/policy) in other subscriptions.

.DESCRIPTION
    Reads the source exemption, finds the source assignment's policy (set) definition, then in each
    target subscription finds an assignment of the same definition and creates an exemption with
    the same name, category, policy reference IDs, description and expiry.

    If the source exemption is scoped to the subscription, the target scope is the target
    subscription. For resource-group or resource-level exemptions pass -TargetScope explicitly
    (one per target). Supports -WhatIf.

.EXAMPLE
    .\Copy-PolicyExemption.ps1 -SourceExemptionId '/subscriptions/<a>/providers/Microsoft.Authorization/policyExemptions/vng-no-metrics' -TargetSubscriptionIds <b>,<c> -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string] $SourceExemptionId,
    [Parameter(Mandatory)] [string[]] $TargetSubscriptionIds,
    [string[]] $TargetScope
)

function Get-Prop($obj, [string] $name) {
    if ($obj.PSObject.Properties[$name]) { return $obj.$name }
    if ($obj.Properties -and $obj.Properties.PSObject.Properties[$name]) { return $obj.Properties.$name }
}

$src = Get-AzPolicyExemption -Id $SourceExemptionId
$srcAssignmentId = Get-Prop $src 'PolicyAssignmentId'
$srcAssignment = Get-AzPolicyAssignment -Id $srcAssignmentId
$definitionId = Get-Prop $srcAssignment 'PolicyDefinitionId'
$srcScope = ($SourceExemptionId -split '/providers/Microsoft.Authorization/policyExemptions/')[0]
$isSubScope = $srcScope -match '^/subscriptions/[^/]+$'

"Source: $($src.Name)  category=$(Get-Prop $src 'ExemptionCategory')  definition=$definitionId"

for ($i = 0; $i -lt $TargetSubscriptionIds.Count; $i++) {
    $sub = $TargetSubscriptionIds[$i]
    $scope = if ($TargetScope) { $TargetScope[$i] } elseif ($isSubScope) { "/subscriptions/$sub" } else {
        Write-Warning "Source exemption isn't subscription-scoped; pass -TargetScope for $sub"; continue }

    $assign = Get-AzPolicyAssignment -Scope "/subscriptions/$sub" -ErrorAction SilentlyContinue |
        Where-Object { (Get-Prop $_ 'PolicyDefinitionId') -eq $definitionId } | Select-Object -First 1
    if (-not $assign) { Write-Warning "No assignment of $definitionId in $sub"; continue }

    $p = @{
        Name              = $src.Name
        Scope             = $scope
        PolicyAssignment  = $assign
        ExemptionCategory = (Get-Prop $src 'ExemptionCategory')
        DisplayName       = (Get-Prop $src 'DisplayName')
        Description       = (Get-Prop $src 'Description')
    }
    $refs = Get-Prop $src 'PolicyDefinitionReferenceId'
    if ($refs) { $p.PolicyDefinitionReferenceId = $refs }
    $exp = Get-Prop $src 'ExpiresOn'
    if ($exp) { $p.ExpiresOn = [datetime]$exp }

    if ($PSCmdlet.ShouldProcess($scope, "Create exemption '$($src.Name)' on assignment $($assign.Name)")) {
        try { New-AzPolicyExemption @p | Out-Null; "Created in $scope" }
        catch { "FAILED $scope : $($_.Exception.Message)" }
    }
}
'Add each new exemption to templates/exemption-register.csv.'
