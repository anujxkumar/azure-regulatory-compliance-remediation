# Azure regulatory compliance remediation (HIPAA/HITRUST, NIST SP 800-171, CMMC L2)

> **Use this when:** regulatory compliance initiatives have been assigned in Microsoft Defender for Cloud / Azure Policy across several subscriptions and regions, the dashboard is full of non-compliant controls, and you need a repeatable way to fix them (diagnostic settings, activity logs, customer-managed keys, private networking, guest configuration) and to record justified exemptions.
> **Platforms:** Azure Policy, Microsoft Defender for Cloud, Azure Monitor / Log Analytics, Azure Key Vault, Azure Storage, Managed Disks, Azure Automation, Network Watcher, Azure PowerShell / CLI · **Effort:** 4–8 weeks for a small multi-subscription estate · **Risk:** Low–Medium (most changes are additive; CMK and network lock-down need testing)

> [!NOTE]
> **In plain words:** Microsoft's compliance dashboard scores your Azure setup against rule books such as security standards, and an existing environment often shows hundreds of red items. This guide is a repeatable way to work through them group by group: fix what's real, prove it with a re-scan, and formally record the few that genuinely don't apply.
>
> **Who it helps:** Teams preparing for an audit or cleaning up a failing compliance score.  
> **What you end up with:** A much greener dashboard, documented exemptions, and evidence you can hand to an auditor.  
> **Real-world size:** 4–8 weeks for a small estate with several subscriptions. Most fixes are low risk.

**At a glance**

```mermaid
flowchart LR
  A["Defender for Cloud<br/>compliance dashboard"] --> B["Failing controls"]
  B --> C{"Fix type"}
  C --> D["Quick fix or<br/>remediation task"]
  C --> E["Azure Policy<br/>deny or DINE"]
  C --> F["Exemption with<br/>justification"]
  D --> G["Re-scan and<br/>track score"]
  E --> G
  F --> G
```

## Contents
- [Repository contents](#repository-contents)
- [1. Overview & scope](#1-overview--scope)
- [2. Review / discovery](#2-review--discovery)
- [3. Planning](#3-planning)
- [4. Deployment / configuration](#4-deployment--configuration)
- [5. Validation & testing](#5-validation--testing)
- [6. Rollback](#6-rollback)
- [7. Findings & exceptions](#7-findings--exceptions)
- [8. Lessons learned](#8-lessons-learned)
- [9. Close-out](#9-close-out)
- [References](#references)

## Repository contents
| Path | What it is | Used in |
|---|---|---|
| [`scripts/Export-NonCompliance.ps1`](scripts/Export-NonCompliance.ps1) | Non-compliant resources per initiative/policy across all subscriptions → CSV (the working backlog) | [2. Review](#2-review--discovery) |
| [`scripts/Start-ComplianceScan.ps1`](scripts/Start-ComplianceScan.ps1) | Starts an on-demand policy evaluation for every subscription (or one resource group) as background jobs | [Phase 7](#phase-7--re-scan-and-report) |
| [`scripts/Set-ResourceDiagnostics.ps1`](scripts/Set-ResourceDiagnostics.ps1) | Creates diagnostic settings (all log categories + metrics where supported) for chosen resource types in every subscription, to one Log Analytics workspace | [Phase 1](#phase-1--diagnostic-settings) |
| [`scripts/Set-ActivityLogExport.ps1`](scripts/Set-ActivityLogExport.ps1) | Subscription-level diagnostic setting that sends all Activity Log categories to Log Analytics (and optionally storage) | [Phase 2](#phase-2--activity-log-export) |
| [`scripts/Copy-PolicyExemption.ps1`](scripts/Copy-PolicyExemption.ps1) | Copies an approved exemption to the same initiative assignment in other subscriptions | [Phase 6](#phase-6--exemptions) |
| [`scripts/Disable-DiskPublicAccess.ps1`](scripts/Disable-DiskPublicAccess.ps1) | Idempotent: sets managed disks to `PublicNetworkAccess=Disabled` and `NetworkAccessPolicy=DenyAll` (runbook-ready) | [Phase 4](#phase-4--network-lock-down) |
| [`scripts/Set-AutomationAccountCmk.ps1`](scripts/Set-AutomationAccountCmk.ps1) | Enables customer-managed key encryption on an existing Automation account, checking the Key Vault prerequisites first | [Phase 3](#phase-3--customer-managed-keys) |
| [`docs/cmk-checklist.md`](docs/cmk-checklist.md) | CMK by service: Key Vault settings, roles, rotation, gotchas | [Phase 3](#phase-3--customer-managed-keys) |
| [`docs/private-endpoints-dns.md`](docs/private-endpoints-dns.md) | Private endpoints, private DNS zones, DNS Private Resolver for on-prem, AMPLS | [Phase 4](#phase-4--network-lock-down) |
| [`templates/exemption-register.csv`](templates/exemption-register.csv) | Register of exemptions with justification, owner and review date | [Phase 6](#phase-6--exemptions) |

---

## 1. Overview & scope
| In scope | Out of scope |
|---|---|
| Azure resources in all in-scope subscriptions (two regions), Defender for Cloud regulatory dashboards, evidence for auditors | Microsoft 365 / Purview controls (separate workstream), application code, building the landing zone from scratch |

Work in a loop: **export backlog → fix by control family → re-scan → exempt what genuinely doesn't apply → report.**

---

## 2. Review / discovery
1. Confirm which standards are assigned where: Defender for Cloud → **Regulatory compliance** → *Manage compliance policies*.
2. Export the backlog:
   ```powershell
   Connect-AzAccount
   .\scripts\Export-NonCompliance.ps1 -InitiativeNameLike '*HIPAA*','*800-171*' -OutFile .\noncompliance.csv
   ```
3. Group the CSV by policy definition; most of the volume is usually a handful of policies (diagnostic settings, CMK, public network access, guest configuration).

| Typical failing policy | Fix in this repo |
|---|---|
| Audit diagnostic setting for selected resource types / Deploy diagnostic settings for NSGs, Key Vault, … | Phase 1 |
| Azure Monitor should collect activity logs from all regions / log profile | Phase 2 |
| Storage accounts / managed disks / Automation accounts should use customer-managed keys | Phase 3 |
| Public network access should be disabled (storage, Key Vault, disks); private endpoints should be used | Phase 4 |
| Windows machines should meet requirements for 'Security Options …' / Audit Administrators group members | Phase 5 |
| Flow logs should be configured for every NSG / virtual network | Phase 4 (VNet flow logs) |

---

## 3. Planning
| Decision | Recommendation |
|---|---|
| Central logging | One Log Analytics workspace per region or one central workspace; activity log and resource logs to it; long-term copy to an immutable storage account |
| Keys | One Key Vault per region (Premium if HSM-backed keys are required), soft delete + **purge protection**, RBAC permission model, key rotation policy |
| Order | Logging first (evidence), then CMK, then network lock-down (most likely to break things), then VM guest configuration |
| Change control | Each phase tested in one subscription before the others |
| Exemptions | Only with a written justification, an owner and an expiry/review date |

---

## 4. Deployment / configuration

### Phase 1 — Diagnostic settings
Send all log categories (`allLogs`) and `AllMetrics` (where the resource type supports metrics) to the workspace:
```powershell
.\scripts\Set-ResourceDiagnostics.ps1 -WorkspaceResourceId '/subscriptions/<sub>/resourceGroups/rg-logs/providers/Microsoft.OperationalInsights/workspaces/law-central' `
    -ResourceTypes 'Microsoft.Network/virtualNetworks','Microsoft.Network/networkSecurityGroups','Microsoft.KeyVault/vaults','Microsoft.Network/virtualNetworkGateways','Microsoft.Storage/storageAccounts/blobServices' -WhatIf
```
The script asks each resource which categories it supports, so types without metrics (or with no log categories) get only what's valid. Prefer **DeployIfNotExists** policies with remediation tasks for new resources; use the script to fix the existing estate quickly.

### Phase 2 — Activity log export
Legacy log profiles are retired; use a subscription diagnostic setting in each subscription:
```powershell
.\scripts\Set-ActivityLogExport.ps1 -WorkspaceResourceId '<law resource id>' -StorageAccountResourceId '<optional storage id>'
```

### Phase 3 — Customer-managed keys
Checklist per service: [`docs/cmk-checklist.md`](docs/cmk-checklist.md).
1. Key Vault: soft delete + purge protection, RBAC model, RSA 2048/3072 key, **rotation policy** (e.g. rotate every 12 months, expire at 24 months, notify 30 days before).
2. Storage accounts: user-assigned or system identity with **Key Vault Crypto Service Encryption User** → Encryption → Customer-managed key, automatic key version updates.
3. Managed disks: **Disk Encryption Set** (CMK, or double encryption with platform + customer key where the policy asks for it) → stop/deallocate VM → change disk encryption.
4. Automation accounts: CMK can only be enabled **after** creation, and the account's managed identity needs key permissions:
   ```powershell
   .\scripts\Set-AutomationAccountCmk.ps1 -ResourceGroup rg-automation -AutomationAccount aa-ops -VaultName kv-ops-eus2 -KeyName cmk-automation
   ```

### Phase 4 — Network lock-down
Design: [`docs/private-endpoints-dns.md`](docs/private-endpoints-dns.md).
1. Private endpoints for storage (blob/file), Key Vault, SQL; private DNS zones linked to the hub VNet; DNS Private Resolver inbound endpoint for on-prem conditional forwarders.
2. Disable public network access per resource once private connectivity is tested.
3. Managed disks:
   ```powershell
   .\scripts\Disable-DiskPublicAccess.ps1 -AllSubscriptions -WhatIf
   ```
4. Flow logs: create **VNet flow logs** (new NSG flow logs can't be created any more) to the log storage account, Traffic Analytics to the workspace.
5. Azure Monitor Private Link Scope (AMPLS) if the workspace must not be reached publicly.

### Phase 5 — Machine configuration (guest configuration)
1. VMs need a **system-assigned managed identity** and the guest configuration extension (`AzurePolicyforWindows` / `AzurePolicyforLinux`); assign the built-in initiative that deploys both.
2. Read the *reason for non-compliance* on each failing setting (Policy → Compliance → resource → *Details*): it shows the expected and the actual value.
3. Fix with GPO/Intune/local policy on the VM (e.g. *Network access: Remotely accessible registry paths*, firewall profiles, UAC), then re-scan. For "Administrators group members", set the allowed/expected members in the assignment parameters to match reality.

### Phase 6 — Exemptions
For controls that genuinely don't apply (e.g. a resource type that has no metrics to send, a VNet gateway's unsupported categories), create a **Waiver** or **Mitigated** exemption with a justification, then copy it to the same assignment in other subscriptions:
```powershell
.\scripts\Copy-PolicyExemption.ps1 -SourceExemptionId '/subscriptions/<sub-a>/providers/Microsoft.Authorization/policyExemptions/<name>' -TargetSubscriptionIds <sub-b>,<sub-c> -WhatIf
```
Record each one in [`templates/exemption-register.csv`](templates/exemption-register.csv).

### Phase 7 — Re-scan and report
```powershell
.\scripts\Start-ComplianceScan.ps1            # all subscriptions, background jobs
.\scripts\Export-NonCompliance.ps1 -InitiativeNameLike '*800-171*' -OutFile .\noncompliance-after.csv
```
Scans are asynchronous and can take a long time; compare the before/after CSVs and export the Defender for Cloud regulatory compliance report as evidence.

---

## 5. Validation & testing
| Test | Expected |
|---|---|
| Diagnostic settings on a sample of each resource type | Present, pointing to the workspace |
| `AzureActivity` and `AzureDiagnostics`/resource tables in the workspace | Recent records from every subscription |
| A storage account / disk / Automation account | Encryption shows the customer-managed key |
| From on-prem: `nslookup <account>.blob.core.windows.net` | Private IP via the resolver |
| Public access test to a locked-down resource | Denied |
| Defender for Cloud regulatory compliance | Passed control count increased; failures only where exempted or planned |

---

## 6. Rollback
- Diagnostic settings and activity log exports: remove the setting (no effect on workloads).
- CMK: switch the resource back to Microsoft-managed keys (never delete or disable the key while any resource still uses it).
- Network: re-enable public network access on the specific resource, or remove the private endpoint, while fixing DNS.
- Exemptions: delete the exemption; the next evaluation marks the resource again.

---

## 7. Findings & exceptions
| # | Finding | Impact | Action |
|---|---|---|---|
| F1 | VNets stayed non-compliant for "Audit diagnostic setting for selected resource types" although diagnostic settings existed | The policy checks that **all** logs and metrics are enabled | Re-created settings with `allLogs` + `AllMetrics` |
| F2 | VNet gateways failed the same policy: they don't offer the expected metrics option in diagnostic settings | Can't be made compliant by configuration | Documented **Waiver** exemption, copied to every subscription |
| F3 | `az policy state trigger-scan --resource <id>` returned *No HTTP resource was found that matches the request URI* (path doubled) | Couldn't trigger a resource-level scan | Triggered at resource group or subscription scope (`--resource-group`, `Start-AzPolicyComplianceScan`) |
| F4 | "Azure Monitor should collect activity logs from all regions" still failing after log profile changes | Policy targets the legacy log profile | Activity log via subscription diagnostic settings; documented the legacy policy as superseded |
| F5 | Automation account CMK via REST failed (*request body must specify required fields*; region/API version errors) | Couldn't enable CMK | Used `Set-AzAutomationAccount` with the key URI after assigning the managed identity and key permissions |
| F6 | Runbooks failed to reach Key Vault/Storage once their firewalls were enabled | Automation isn't a trusted Microsoft service | Moved those runbooks to a Hybrid Runbook Worker in an allowed subnet |
| F7 | Storage had been encrypted with keys while someone checked certificates in Key Vault | Confusion during validation | Checked `Encryption.KeyVaultProperties` on the resource, not the vault contents |
| F8 | Guest configuration policies showed no data on a VM | Extension missing (it was named differently than expected) / no managed identity | Deployed via the built-in prerequisites initiative; verified the `AzurePolicyforWindows` extension |
| F9 | NSG flow log policies couldn't be satisfied by creating NSG flow logs | New NSG flow logs can't be created; retirement 30 Sep 2027 | VNet flow logs instead; documented the legacy NSG policy |

**Exception register:** every exemption lists the control, resource scope, reason, compensating control, owner and review date.

---

## 8. Lessons learned
1. Export the backlog and group it by policy first; a few policies drive most of the red.
2. Make logging compliant before anything else: it's the evidence for every other control.
3. Turn on Key Vault purge protection and a rotation policy before any service depends on a key.
4. Plan private DNS end-to-end (Azure and on-prem) before disabling public access.
5. Exemptions are fine when they're documented, approved and reviewed.

## 9. Close-out
- [ ] Before/after non-compliance CSVs and the regulatory compliance report saved as evidence
- [ ] Exemption register approved by the client's compliance owner
- [ ] Key Vault rotation policies and key expiry alerts documented
- [ ] Runbooks (e.g. disk public access) scheduled and owned
- [ ] Remaining items with owners and dates

## Symptoms and error messages this guide helps with

If you searched for one of these, you're in the right place:

- **Azure Policy regulatory compliance score stays low after fixing resources**: Compliance re-evaluates on a schedule; trigger a scan with `Start-AzPolicyComplianceScan`.
- **"Resource logs in Key Vault should be enabled" and other diagnostic settings findings**: Deploying diagnostic settings at scale.
- **"Storage accounts should use customer-managed key for encryption"**: CMK setup and when to exempt.
- **Fixing HIPAA/HITRUST, NIST 800-171 or CMMC controls in Microsoft Defender for Cloud**: Mapping findings to fixes.
- **When to use a policy exemption instead of a fix**: Exemption categories and expiry.

## References
**Microsoft Learn**
- [Regulatory compliance in Defender for Cloud](https://learn.microsoft.com/azure/defender-for-cloud/regulatory-compliance-dashboard)
- [Get compliance data / on-demand evaluation scan](https://learn.microsoft.com/azure/governance/policy/how-to/get-compliance-data) · [Start-AzPolicyComplianceScan](https://learn.microsoft.com/powershell/module/az.policyinsights/start-azpolicycompliancescan)
- [Policy exemption structure](https://learn.microsoft.com/azure/governance/policy/concepts/exemption-structure) · [Remediate non-compliant resources](https://learn.microsoft.com/azure/governance/policy/how-to/remediate-resources)
- [Diagnostic settings in Azure Monitor](https://learn.microsoft.com/azure/azure-monitor/data-collection/diagnostic-settings) · [Activity log](https://learn.microsoft.com/azure/azure-monitor/fundamentals/activity-log)
- [Customer-managed keys for Azure Storage](https://learn.microsoft.com/azure/storage/common/customer-managed-keys-overview) · [Server-side encryption of managed disks](https://learn.microsoft.com/azure/virtual-machines/disk-encryption) · [Encryption of Automation assets](https://learn.microsoft.com/azure/automation/automation-secure-asset-encryption)
- [Key Vault key rotation](https://learn.microsoft.com/azure/key-vault/keys/how-to-configure-key-rotation) · [Key Vault soft delete](https://learn.microsoft.com/azure/key-vault/general/soft-delete-overview)
- [Runbook execution environment (firewalls, Hybrid Worker)](https://learn.microsoft.com/azure/automation/automation-runbook-execution)
- [Azure Private Endpoint DNS configuration](https://learn.microsoft.com/azure/private-link/private-endpoint-dns) · [Azure DNS Private Resolver](https://learn.microsoft.com/azure/dns/dns-private-resolver-overview) · [Azure Monitor Private Link Scope](https://learn.microsoft.com/azure/azure-monitor/fundamentals/private-link-security)
- [Migrate NSG flow logs to VNet flow logs](https://learn.microsoft.com/azure/network-watcher/nsg-flow-logs-migrate)
- [Machine configuration (guest configuration) overview](https://learn.microsoft.com/azure/governance/machine-configuration/overview/01-overview-concepts)
- [NIST SP 800-171 R2 regulatory compliance built-in initiative](https://learn.microsoft.com/azure/governance/policy/samples/nist-sp-800-171-r2)
