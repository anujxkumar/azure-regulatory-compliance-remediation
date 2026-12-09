<#
.SYNOPSIS
    Exports non-compliant resources per policy assignment / initiative across subscriptions to CSV.

.DESCRIPTION
    Read-only. For each subscription the signed-in account can read, gets the latest
    non-compliant policy states, adds the assignment and policy display names, and writes one
    row per resource/policy. Filter to specific initiatives with -InitiativeNameLike (matched
    against the assignment display name).

.EXAMPLE
    Connect-AzAccount
    .\Export-NonCompliance.ps1 -InitiativeNameLike '*HIPAA*','*800-171*' -OutFile .\noncompliance.csv
#>
[CmdletBinding()]
param(
    [string[]] $InitiativeNameLike = @('*'),
    [string[]] $SubscriptionId,
    [string] $OutFile = ".\noncompliance-$(Get-Date -Format yyyyMMdd).csv"
)

function Get-Prop($obj, [string] $name) {
    # Az.Resources 6.x nests under .Properties; 7.x flattens
    if ($obj.PSObject.Properties[$name]) { return $obj.$name }
    if ($obj.Properties -and $obj.Properties.PSObject.Properties[$name]) { return $obj.Properties.$name }
}

$subs = if ($SubscriptionId) { $SubscriptionId | ForEach-Object { Get-AzSubscription -SubscriptionId $_ } } else { Get-AzSubscription | Where-Object State -eq 'Enabled' }
$defNames = @{}
$rows = foreach ($s in $subs) {
    Set-AzContext -SubscriptionId $s.Id | Out-Null
    $assignments = @{}
    foreach ($a in Get-AzPolicyAssignment) {
        $dn = Get-Prop $a 'DisplayName'
        if (-not $dn) { $dn = $a.Name }
        $assignments[$a.Name] = $dn
    }
    $states = Get-AzPolicyState -Filter "ComplianceState eq 'NonCompliant'" -ErrorAction SilentlyContinue
    foreach ($st in $states) {
        $assignName = $assignments[$st.PolicyAssignmentName]
        if (-not ($InitiativeNameLike | Where-Object { $assignName -like $_ })) { continue }
        if (-not $defNames.ContainsKey($st.PolicyDefinitionId)) {
            $d = Get-AzPolicyDefinition -Id $st.PolicyDefinitionId -ErrorAction SilentlyContinue
            $defNames[$st.PolicyDefinitionId] = (Get-Prop $d 'DisplayName')
        }
        [pscustomobject]@{
            Subscription       = $s.Name
            Assignment         = $assignName
            Policy             = $defNames[$st.PolicyDefinitionId]
            PolicyReferenceId  = $st.PolicyDefinitionReferenceId
            ResourceType       = $st.ResourceType
            ResourceGroup      = $st.ResourceGroup
            ResourceId         = $st.ResourceId
            Timestamp          = $st.Timestamp
        }
    }
}
$rows | Export-Csv $OutFile -NoTypeInformation
"$($rows.Count) non-compliant rows -> $OutFile"
$rows | Group-Object Policy | Sort-Object Count -Descending | Select-Object Count, Name -First 15 | Format-Table -AutoSize
