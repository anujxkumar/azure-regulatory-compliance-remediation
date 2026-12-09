<#
.SYNOPSIS
    Enables customer-managed key (CMK) encryption on an existing Azure Automation account.

.DESCRIPTION
    1. Checks the Key Vault: soft delete and purge protection on, key is RSA.
    2. Assigns a system-assigned identity to the Automation account if missing.
    3. Grants the identity key access: RBAC role 'Key Vault Crypto Service Encryption User' on the
       key (RBAC vaults) or Get/Recover/WrapKey/UnwrapKey (access-policy vaults).
    4. Switches the account to the Key Vault key and shows the result.
    CMK can't be set when the account is created; this is done afterwards. Supports -WhatIf.

.EXAMPLE
    .\Set-AutomationAccountCmk.ps1 -ResourceGroup rg-automation -AutomationAccount aa-ops -VaultName kv-ops-eus2 -KeyName cmk-automation
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string] $ResourceGroup,
    [Parameter(Mandatory)] [string] $AutomationAccount,
    [Parameter(Mandatory)] [string] $VaultName,
    [Parameter(Mandatory)] [string] $KeyName
)

$vault = Get-AzKeyVault -VaultName $VaultName
if (-not $vault.EnableSoftDelete)      { throw 'Key Vault soft delete must be enabled.' }
if (-not $vault.EnablePurgeProtection) { throw 'Key Vault purge protection must be enabled (Update-AzKeyVault -EnablePurgeProtection).' }
$key = Get-AzKeyVaultKey -VaultName $VaultName -Name $KeyName
if ($key.KeyType -notlike 'RSA*') { throw "Key type is $($key.KeyType); Automation supports RSA keys only." }

$aa = Get-AzAutomationAccount -ResourceGroupName $ResourceGroup -Name $AutomationAccount
if (-not $aa.Identity.PrincipalId) {
    if ($PSCmdlet.ShouldProcess($AutomationAccount, 'Assign system identity')) {
        $aa = Set-AzAutomationAccount -ResourceGroupName $ResourceGroup -Name $AutomationAccount -AssignSystemIdentity
    }
}
$principalId = $aa.Identity.PrincipalId

if ($vault.EnableRbacAuthorization) {
    $scope = "$($vault.ResourceId)/keys/$KeyName"
    if (-not (Get-AzRoleAssignment -ObjectId $principalId -Scope $scope -RoleDefinitionName 'Key Vault Crypto Service Encryption User' -ErrorAction SilentlyContinue)) {
        if ($PSCmdlet.ShouldProcess($scope, 'Grant Key Vault Crypto Service Encryption User')) {
            New-AzRoleAssignment -ObjectId $principalId -Scope $scope -RoleDefinitionName 'Key Vault Crypto Service Encryption User' | Out-Null
            'Role assigned; waiting 60 s for propagation'; Start-Sleep -Seconds 60
        }
    }
} else {
    if ($PSCmdlet.ShouldProcess($VaultName, 'Access policy Get/Recover/WrapKey/UnwrapKey')) {
        Set-AzKeyVaultAccessPolicy -VaultName $VaultName -ObjectId $principalId -PermissionsToKeys Get, Recover, WrapKey, UnwrapKey
    }
}

if ($PSCmdlet.ShouldProcess($AutomationAccount, "Encrypt with $($vault.VaultUri)keys/$KeyName/$($key.Version)")) {
    Set-AzAutomationAccount -ResourceGroupName $ResourceGroup -Name $AutomationAccount `
        -AzureKeyVaultEncryption -KeyVaultUri $vault.VaultUri -KeyName $KeyName -KeyVersion $key.Version | Out-Null
}
(Get-AzAutomationAccount -ResourceGroupName $ResourceGroup -Name $AutomationAccount).Encryption | ConvertTo-Json -Depth 5
'After key rotation, update the account to the new key version (or re-run this script).'
