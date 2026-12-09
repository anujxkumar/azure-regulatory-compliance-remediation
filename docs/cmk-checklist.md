# Customer-managed keys (CMK) checklist

## Key Vault (once per region)
- [ ] Soft delete **and purge protection** on (required by most services for CMK)
- [ ] Permission model: Azure RBAC
- [ ] Firewall: selected networks + private endpoint; allow trusted Microsoft services (Storage and Disk Encryption Sets use it; Automation does **not**)
- [ ] RSA key (2048/3072; HSM-backed on Premium/Managed HSM if the framework requires it)
- [ ] **Rotation policy**: e.g. rotate 30 days before expiry, expiry 2 years, notify 30 days before
- [ ] Diagnostic setting on the vault → Log Analytics (key access is auditable evidence)

## Per service
| Service | Identity | Role on key | Notes |
|---|---|---|---|
| Storage account | System or user-assigned MI | Key Vault Crypto Service Encryption User | Choose automatic key version updates; file/queue/table use the account key unless encryption scopes are configured |
| Managed disks | Disk Encryption Set MI | Key Vault Crypto Service Encryption User | VM must be deallocated to switch; double encryption (platform + CMK) is a DES type |
| Automation account | System MI | Key Vault Crypto Service Encryption User (or Get/Recover/WrapKey/UnwrapKey) | Only after creation; update the key version after rotation |
| Log Analytics | Dedicated cluster MI | Key Vault Crypto Service Encryption User | Requires a dedicated cluster (commitment tier) |
| Azure SQL | Server MI | Key Vault Crypto Service Encryption User | TDE protector |
| Microsoft 365 (Exchange, SharePoint) | Microsoft 365 service principals | Per Customer Key guidance | Separate onboarding process and licensing; plan with the M365 team |

## Gotchas
- Disabling or deleting a key in use makes data unavailable. Always check consumers first.
- Keys vs certificates: services use **keys**. A certificate in Key Vault also creates a key, but don't point services at certificate-backed keys you plan to renew as certificates.
- Check what a resource actually uses on the resource itself (`Encryption.KeyVaultProperties`), not by browsing the vault.

## References
- [CMK for Azure Storage](https://learn.microsoft.com/azure/storage/common/customer-managed-keys-overview)
- [Server-side encryption of managed disks](https://learn.microsoft.com/azure/virtual-machines/disk-encryption)
- [Encryption of Automation assets](https://learn.microsoft.com/azure/automation/automation-secure-asset-encryption)
- [Configure key rotation](https://learn.microsoft.com/azure/key-vault/keys/how-to-configure-key-rotation)
- [Services that support CMK](https://learn.microsoft.com/azure/security/fundamentals/encryption-customer-managed-keys-support)
