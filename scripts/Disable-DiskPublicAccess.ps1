<#
.SYNOPSIS
    Disables public network access on managed disks (idempotent; runbook-ready).

.DESCRIPTION
    Sets PublicNetworkAccess = Disabled and NetworkAccessPolicy = DenyAll on every managed disk that
    isn't already set that way, in the current subscription or all subscriptions. Disks that are
    already compliant are skipped. Supports -WhatIf.

    In Azure Automation: run with -UseManagedIdentity; the Automation identity needs
    a role with Microsoft.Compute/disks/read and /write (e.g. Contributor or a custom role) on the scope.

.EXAMPLE
    .\Disable-DiskPublicAccess.ps1 -AllSubscriptions -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch] $AllSubscriptions,
    [string[]] $SubscriptionId,
    [switch] $UseManagedIdentity
)

if ($UseManagedIdentity) { Connect-AzAccount -Identity | Out-Null }
$subs = if ($SubscriptionId) { $SubscriptionId }
        elseif ($AllSubscriptions) { (Get-AzSubscription | Where-Object State -eq 'Enabled').Id }
        else { (Get-AzContext).Subscription.Id }

$changed = 0; $skipped = 0; $failed = 0
foreach ($sub in $subs) {
    Set-AzContext -SubscriptionId $sub | Out-Null
    foreach ($d in Get-AzDisk) {
        if ($d.PublicNetworkAccess -eq 'Disabled' -and $d.NetworkAccessPolicy -eq 'DenyAll') { $skipped++; continue }
        if ($PSCmdlet.ShouldProcess("$($d.ResourceGroupName)/$($d.Name)", 'PublicNetworkAccess=Disabled, NetworkAccessPolicy=DenyAll')) {
            try {
                $cfg = New-AzDiskUpdateConfig -PublicNetworkAccess Disabled -NetworkAccessPolicy DenyAll
                Update-AzDisk -ResourceGroupName $d.ResourceGroupName -DiskName $d.Name -DiskUpdate $cfg -ErrorAction Stop | Out-Null
                Write-Output "Updated $sub/$($d.ResourceGroupName)/$($d.Name)"; $changed++
            } catch { Write-Output "FAILED $($d.Name): $($_.Exception.Message)"; $failed++ }
        }
    }
}
Write-Output "Changed: $changed  Already compliant: $skipped  Failed: $failed"
if ($failed) { throw "$failed disk(s) failed." }
