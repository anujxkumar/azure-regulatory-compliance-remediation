# Private endpoints and DNS

## Design
~~~text
On-prem DNS ──conditional forwarders (blob.core.windows.net, vault.azure.net, …)──► DNS Private Resolver inbound endpoint (hub VNet)
                                                                                     │
Azure VMs (custom DNS = DCs or resolver) ──────────────────────────────────────────► Azure DNS 168.63.129.16
                                                                                     │
                                                    Private DNS zones (privatelink.*) linked to the hub VNet
~~~

## Steps
1. Create private DNS zones once (hub subscription): `privatelink.blob.core.windows.net`, `privatelink.file.core.windows.net`, `privatelink.vaultcore.azure.net`, `privatelink.database.windows.net`, `privatelink.monitor.azure.com` (+ the AMPLS set), etc.
2. Link each zone to the hub VNet (and spokes if they don't use the hub for DNS).
3. Create private endpoints with **DNS zone group** integration so A records are created automatically.
4. DNS Private Resolver in the hub: inbound endpoint (for on-prem), outbound endpoint + forwarding ruleset (for on-prem names from Azure).
5. On-prem DNS: conditional forwarders for the **public** zone names (e.g. `blob.core.windows.net`) to the resolver's inbound IP. Don't forward `privatelink.*` only.
6. Test from on-prem and Azure: `nslookup <account>.blob.core.windows.net` → private IP.
7. Then disable public network access on the resource.

## Azure Monitor Private Link Scope (AMPLS)
- One AMPLS per DNS boundary; it changes DNS for **all** Azure Monitor endpoints in the networks that use it.
- Access modes: start with *Open* ingestion/query, move to *Private only* once all agents use private paths.

## Common breakages
| Symptom | Cause |
|---|---|
| Works from Azure, fails from on-prem | Conditional forwarder missing or pointing to the wrong zone name |
| Name resolves to public IP after PE creation | Zone not linked to the VNet the client's DNS server sits in |
| Copy throughput low over VPN | Site-to-site gateway SKU/tunnel limits; AzCopy concurrency (`AZCOPY_CONCURRENCY_VALUE`) |
| Automation runbook can't reach storage/Key Vault | Sandbox can't use private endpoints; use a Hybrid Runbook Worker |

## References
- [Private endpoint DNS configuration](https://learn.microsoft.com/azure/private-link/private-endpoint-dns)
- [Azure DNS Private Resolver](https://learn.microsoft.com/azure/dns/dns-private-resolver-overview)
- [Azure Monitor Private Link Scope](https://learn.microsoft.com/azure/azure-monitor/fundamentals/private-link-security)
