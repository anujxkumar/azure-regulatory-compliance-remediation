<#
.SYNOPSIS
    Starts an on-demand Azure Policy compliance evaluation for each subscription (or one resource group).

.DESCRIPTION
    Uses Start-AzPolicyComplianceScan as background jobs. Scans are asynchronous and can take a
    long time on large scopes. Resource-level triggers aren't supported by this cmdlet; use the
    resource group scope instead.

.EXAMPLE
    .\Start-ComplianceScan.ps1                      # all enabled subscriptions
    .\Start-ComplianceScan.ps1 -SubscriptionId <id> -ResourceGroupName rg-network
#>
[CmdletBinding()]
param(
    [string[]] $SubscriptionId,
    [string] $ResourceGroupName,
    [switch] $Wait
)

$subs = if ($SubscriptionId) { $SubscriptionId } else { (Get-AzSubscription | Where-Object State -eq 'Enabled').Id }
$jobs = foreach ($id in $subs) {
    Set-AzContext -SubscriptionId $id | Out-Null
    if ($ResourceGroupName) { Start-AzPolicyComplianceScan -ResourceGroupName $ResourceGroupName -AsJob }
    else { Start-AzPolicyComplianceScan -SubscriptionId $id -AsJob }
    "Started scan for $id$(if ($ResourceGroupName) { " / $ResourceGroupName" })" | Write-Host
}
if ($Wait) { $jobs | Wait-Job | Select-Object Id, State, PSBeginTime, PSEndTime | Format-Table -AutoSize }
else { 'Jobs running. Check with: Get-Job | Format-Table Id, State' }
