<#
.SYNOPSIS
    Creates diagnostic settings for selected resource types in every subscription, sending all
    supported log categories and metrics to one Log Analytics workspace.

.DESCRIPTION
    For each resource, asks Azure which diagnostic categories it supports, then creates or
    updates a setting named -SettingName:
      - logs: category group 'allLogs' (falls back to individual categories if the type doesn't
        support category groups)
      - metrics: 'AllMetrics' only if the type exposes metrics
    Storage sub-services are given as 'Microsoft.Storage/storageAccounts/blobServices' (or
    fileServices/queueServices/tableServices). Supports -WhatIf. Requires Az.Monitor 4.x+.

.EXAMPLE
    .\Set-ResourceDiagnostics.ps1 -WorkspaceResourceId '<law id>' -ResourceTypes 'Microsoft.Network/networkSecurityGroups','Microsoft.KeyVault/vaults' -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string] $WorkspaceResourceId,
    [Parameter(Mandatory)] [string[]] $ResourceTypes,
    [string[]] $SubscriptionId,
    [string] $SettingName = 'diag-to-law'
)

$subs = if ($SubscriptionId) { $SubscriptionId } else { (Get-AzSubscription | Where-Object State -eq 'Enabled').Id }
$summary = @()

foreach ($sub in $subs) {
    Set-AzContext -SubscriptionId $sub | Out-Null
    foreach ($type in $ResourceTypes) {
        $ids = if ($type -match '^Microsoft\.Storage/storageAccounts/(\w+Services)$') {
            $svc = $Matches[1]
            (Get-AzStorageAccount).Id | ForEach-Object { "$_/$svc/default" }
        } else { (Get-AzResource -ResourceType $type).ResourceId }

        foreach ($id in $ids) {
            $cats = Get-AzDiagnosticSettingCategory -ResourceId $id -ErrorAction SilentlyContinue
            if (-not $cats) { $summary += [pscustomobject]@{ Resource = $id; Result = 'No diagnostic categories' }; continue }

            $logCats = $cats | Where-Object CategoryType -eq 'Logs'
            $hasMetrics = [bool]($cats | Where-Object CategoryType -eq 'Metrics')
            $metric = if ($hasMetrics) { @(New-AzDiagnosticSettingMetricSettingsObject -Enabled $true -Category AllMetrics) } else { @() }

            if (-not $PSCmdlet.ShouldProcess($id, "Diagnostic setting '$SettingName' (logs: $($logCats.Count), metrics: $hasMetrics)")) { continue }

            $params = @{ Name = $SettingName; ResourceId = $id; WorkspaceId = $WorkspaceResourceId; ErrorAction = 'Stop' }
            if ($metric) { $params.Metric = $metric }
            try {
                if ($logCats) { $params.Log = @(New-AzDiagnosticSettingLogSettingsObject -Enabled $true -CategoryGroup allLogs) }
                New-AzDiagnosticSetting @params | Out-Null
                $summary += [pscustomobject]@{ Resource = $id; Result = 'allLogs' + $(if ($hasMetrics) { ' + AllMetrics' }) }
            } catch {
                # type doesn't support category groups: list categories explicitly
                $params.Log = @($logCats | ForEach-Object { New-AzDiagnosticSettingLogSettingsObject -Enabled $true -Category $_.Name })
                try {
                    New-AzDiagnosticSetting @params | Out-Null
                    $summary += [pscustomobject]@{ Resource = $id; Result = "categories: $($logCats.Name -join ',')" }
                } catch { $summary += [pscustomobject]@{ Resource = $id; Result = "FAILED: $($_.Exception.Message)" } }
            }
        }
    }
}
$summary | Format-Table -AutoSize -Wrap
