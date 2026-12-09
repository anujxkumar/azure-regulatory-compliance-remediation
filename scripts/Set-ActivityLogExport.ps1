<#
.SYNOPSIS
    Sends every Activity Log category of each subscription to a Log Analytics workspace
    (and optionally a storage account) with a subscription diagnostic setting.

.DESCRIPTION
    Replaces legacy log profiles. Idempotent: re-running updates the same setting. Supports -WhatIf.

.EXAMPLE
    .\Set-ActivityLogExport.ps1 -WorkspaceResourceId '<law id>' -StorageAccountResourceId '<storage id>'
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string] $WorkspaceResourceId,
    [string] $StorageAccountResourceId,
    [string[]] $SubscriptionId,
    [string] $SettingName = 'activitylog-to-law'
)

$categories = 'Administrative', 'Security', 'ServiceHealth', 'Alert', 'Recommendation', 'Policy', 'Autoscale', 'ResourceHealth'
$subs = if ($SubscriptionId) { $SubscriptionId } else { (Get-AzSubscription | Where-Object State -eq 'Enabled').Id }

foreach ($sub in $subs) {
    Set-AzContext -SubscriptionId $sub | Out-Null
    $logs = $categories | ForEach-Object { New-AzDiagnosticSettingSubscriptionLogSettingsObject -Category $_ -Enabled $true }
    $p = @{ Name = $SettingName; SubscriptionId = $sub; WorkspaceId = $WorkspaceResourceId; Log = $logs }
    if ($StorageAccountResourceId) { $p.StorageAccountId = $StorageAccountResourceId }
    if ($PSCmdlet.ShouldProcess("/subscriptions/$sub", "Activity log diagnostic setting '$SettingName'")) {
        try { New-AzSubscriptionDiagnosticSetting @p | Out-Null; "OK  $sub" }
        catch { "FAILED $sub : $($_.Exception.Message)" }
    }
    # legacy log profiles (informational)
    $lp = Get-AzLogProfile -ErrorAction SilentlyContinue
    if ($lp) { "  note: legacy log profile '$($lp.Name)' still exists in $sub; remove it once the new setting is verified (Remove-AzLogProfile)" }
}
