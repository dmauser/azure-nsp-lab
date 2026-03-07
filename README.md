# Azure Network Security Perimeter Lab

A hands-on lab demonstrating how to migrate PaaS services (Azure Data Lake Storage Gen2 and Azure Key Vault) from their built-in network firewalls to **Azure Network Security Perimeter (NSP)** — the modern, unified perimeter control plane for Azure PaaS.

> **Microsoft Azure Verified Modules (AVM)** are used throughout this lab for all infrastructure components, ensuring production-quality, well-tested Bicep deployments.

---

## Architecture

```mermaid
graph TB
    subgraph Internet["🌐 External Access"]
        CorpIP["🏢 Corporate Office\n/On-Premises\n(IP CIDR Allow-List)"]
        DevOps["⚙️ DevOps Agents\n(CI/CD Pipelines)"]
    end

    subgraph AzureSubscription["Azure Subscription"]
        subgraph RG["📦 Resource Group: rg-nsp-lab"]

            subgraph VNet["Virtual Network: nsplab-vnet (10.10.0.0/16)"]
                subgraph SubnetVM["Subnet: snet-vms (10.10.1.0/24)"]
                    VM["🖥️ Test VM\n(Ubuntu 22.04 LTS)\nSystem-Assigned MSI\nNo Public IP"]
                end

                subgraph SubnetPE["Subnet: snet-private-endpoints (10.10.2.0/24)"]
                    PE_Blob["🔗 Private Endpoint\nStorage (blob)"]
                    PE_DFS["🔗 Private Endpoint\nStorage (dfs)"]
                    PE_KV["🔗 Private Endpoint\nKey Vault"]
                end

                subgraph SubnetBastion["AzureBastionSubnet (10.10.3.0/26)"]
                    Bastion["🛡️ Azure Bastion\n(Secure VM Access)"]
                end
            end

            subgraph NSP["🔐 Network Security Perimeter: nsplab-nsp"]
                subgraph Profile["Profile: default-profile"]
                    RuleInIP["📥 Inbound Rule\nCorporate IP Prefix"]
                    RuleInSub["📥 Inbound Rule\nAzure Subscription"]
                    RuleOut["📤 Outbound Rule\nAzure Monitor / Entra"]
                end
                AssocStorage["Association: Storage\n(Learning → Enforced)"]
                AssocKV["Association: Key Vault\n(Learning → Enforced)"]
            end

            subgraph PaaS["PaaS Services"]
                Storage["🗄️ Azure Data Lake Storage Gen2\nnsplab-st-xxxxx\nContainers: raw-data, processed-data, configs"]
                KV["🔑 Azure Key Vault\nnsplab-kv-xxxxx\nSecrets: db-connection-string\napi-key, sas-token"]
            end

            subgraph DNS["Private DNS Zones"]
                DNS_Blob["privatelink.blob.core.windows.net"]
                DNS_DFS["privatelink.dfs.core.windows.net"]
                DNS_KV["privatelink.vaultcore.azure.net"]
            end
        end
    end

    VM -- "Private Endpoint (always allowed)" --> PE_Blob
    VM -- "Private Endpoint (always allowed)" --> PE_DFS
    VM -- "Private Endpoint (always allowed)" --> PE_KV
    PE_Blob --- Storage
    PE_DFS --- Storage
    PE_KV --- KV

    PE_Blob -. "DNS" .-> DNS_Blob
    PE_DFS -. "DNS" .-> DNS_DFS
    PE_KV -. "DNS" .-> DNS_KV

    Bastion -- "RDP/SSH (port 3389/22)" --> VM

    CorpIP -- "Phase 1: Built-in Firewall\nPhase 2/3: NSP Inbound Rule" --> Storage
    CorpIP -- "Phase 1: Built-in Firewall\nPhase 2/3: NSP Inbound Rule" --> KV
    DevOps -- "Phase 1: Built-in Firewall\nPhase 2/3: NSP Inbound Rule" --> KV

    NSP -- "Controls" --> Storage
    NSP -- "Controls" --> KV

    classDef nsp fill:#ff6b35,color:#fff,stroke:#e55b25
    classDef paas fill:#0078d4,color:#fff,stroke:#005a9e
    classDef network fill:#107c10,color:#fff,stroke:#0a5e0a
    classDef vm fill:#5c2d91,color:#fff,stroke:#4a2072
    classDef dns fill:#767676,color:#fff,stroke:#505050

    class NSP,Profile,RuleInIP,RuleInSub,RuleOut,AssocStorage,AssocKV nsp
    class Storage,KV paas
    class VNet,SubnetVM,SubnetPE,SubnetBastion,PE_Blob,PE_DFS,PE_KV,Bastion network
    class VM vm
    class DNS,DNS_Blob,DNS_DFS,DNS_KV dns
```

---

## Real-World Use Cases

### Use Case 1 — Data Engineering Pipeline (Storage Account)

| Aspect | Before NSP | After NSP |
|--------|-----------|-----------|
| Resource | ADLS Gen2 for Spark/Databricks jobs | Same resource |
| Access control | Storage firewall: deny-all + IP allow-list for on-prem CIDR + VNet service endpoints | NSP profile: subscription-level inbound rule, IP rule for CI/CD agents |
| Problem | Every new subnet, VNet peering, or IP range change requires updating Storage firewall — error-prone, no centralised audit | NSP is the single control point; changes to the perimeter are managed in one place |
| Migration | Storage `publicNetworkAccess` → `SecuredByPerimeter`; NSP association mode → `Enforced` | Firewall rules become redundant (can be removed) |

### Use Case 2 — Application Configuration Store (Key Vault)

| Aspect | Before NSP | After NSP |
|--------|-----------|-----------|
| Resource | Key Vault storing DB connection strings, API keys, TLS certificates | Same resource |
| Access control | Key Vault firewall: deny-all + VNet rules for application subnet + IP list for DevOps agents | NSP profile: subscription-level inbound rule, outbound rule allowing Entra ID |
| Problem | Break-glass scenarios (cert rotation from a new IP) require manual firewall updates; key rotation pipelines fail when agent IPs change | NSP subscription-level rules cover all managed identities in the subscription without IP tracking |
| Migration | Key Vault `publicNetworkAccess` → `SecuredByPerimeter`; NSP association mode → `Enforced` | Access policies migrated to RBAC + NSP takes over network control |

---

## Lab Phases

```
┌─────────────────────────────────────────────────────────────────────────────┐
│  PHASE 1 – Built-in Firewall                                                │
│  ─────────────────────────────                                               │
│  Storage Account and Key Vault use their own network firewall rules.         │
│  No NSP exists. This represents the typical "as-is" enterprise state.       │
│                                                                              │
│  Storage:   publicNetworkAccess=Enabled, defaultAction=Deny, ipRules=[CIDR] │
│  Key Vault: publicNetworkAccess=Enabled, defaultAction=Deny, ipRules=[CIDR] │
└────────────────────────────┬────────────────────────────────────────────────┘
                             │  Deploy: nspLearning
                             ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│  PHASE 2 – NSP Learning Mode                                                │
│  ─────────────────────────────                                               │
│  NSP is created with associations in Learning mode.                          │
│  Built-in firewall rules remain active (belt-and-suspenders).                │
│  NSP observes traffic patterns and emits diagnostic logs – nothing blocked.  │
│                                                                              │
│  Storage:   publicNetworkAccess=SecuredByPerimeter                           │
│  Key Vault: publicNetworkAccess=SecuredByPerimeter                           │
│  NSP:       associations.accessMode=Learning                                 │
└────────────────────────────┬────────────────────────────────────────────────┘
     Review NSP logs, validate │  Deploy: nspEnforced
     all traffic is captured   ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│  PHASE 3 – NSP Enforced                                                     │
│  ─────────────────────────────                                               │
│  NSP profile access rules are the sole network control plane.                │
│  Traffic not matching any rule is DENIED and logged.                         │
│  Built-in firewall rules are overridden (can be removed for clarity).        │
│                                                                              │
│  Storage:   publicNetworkAccess=SecuredByPerimeter                           │
│  Key Vault: publicNetworkAccess=SecuredByPerimeter                           │
│  NSP:       associations.accessMode=Enforced                                 │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## Repository Structure

```
azure-nsp-lab/
├── main.bicep                         # Main orchestrator (all phases)
├── main.bicepparam                    # Parameters – Phase 1 (builtinFirewall)
├── parameters/
│   ├── phase2-nsp-learning.bicepparam # Parameters – Phase 2 (nspLearning)
│   └── phase3-nsp-enforced.bicepparam # Parameters – Phase 3 (nspEnforced)
├── modules/
│   ├── network.bicep                  # VNet, NSGs, Bastion, Private DNS Zones (AVM)
│   ├── storage.bicep                  # ADLS Gen2 Storage Account (AVM)
│   ├── keyvault.bicep                 # Key Vault (AVM)
│   ├── vm.bicep                       # Test VM + NIC (AVM)
│   └── nsp.bicep                      # Network Security Perimeter (native API)
├── scripts/
│   ├── deploy.sh                      # Bash end-to-end deploy script
│   ├── cleanup.sh                     # Tear-down script
│   └── test-access.ps1                # PowerShell connectivity validation
├── LICENSE
└── README.md
```

---

## Prerequisites

| Requirement | Notes |
|-------------|-------|
| Azure subscription | Contributor or Owner role on the resource group |
| Azure CLI ≥ 2.61 | `az upgrade` to ensure latest version |
| Bicep CLI | Installed automatically by `az bicep install` |
| Azure PowerShell | For `test-access.ps1`: `Install-Module Az -Scope CurrentUser` |
| NSP region support | NSP is in preview – check [region availability](https://learn.microsoft.com/azure/private-link/network-security-perimeter-overview) |

### Required Azure Resource Providers

Register these providers before deploying:

```bash
az provider register --namespace Microsoft.Network
az provider register --namespace Microsoft.Storage
az provider register --namespace Microsoft.KeyVault
az provider register --namespace Microsoft.Compute
```

---

## Quick Start

### 1. Clone and Configure

```bash
git clone https://github.com/dmauser/azure-nsp-lab.git
cd azure-nsp-lab
```

### 2. Gather Required Values

```bash
# Your Object ID (needed for Key Vault admin role assignment)
ADMIN_OBJECT_ID=$(az ad signed-in-user show --query id -o tsv)
echo "Admin Object ID: $ADMIN_OBJECT_ID"

# Your public IP (for built-in firewall / NSP inbound IP rule)
MY_IP=$(curl -s https://api.ipify.org)/32
echo "Your public IP: $MY_IP"

# Current Subscription ID
SUB_ID=$(az account show --query id -o tsv)
echo "Subscription ID: $SUB_ID"
```

### 3. Update Parameters

Edit `main.bicepparam` and replace the placeholder values:

```bicep
param allowedIpPrefix  = '203.0.113.50/32'  // your IP from step 2
param adminObjectId    = '<GUID from step 2>'
param adminPassword    = '<strong password>'
```

### 4. Create Resource Group

```bash
az group create --name rg-nsp-lab --location eastus
```

---

## Deployment Guide

### Phase 1 — Built-in Firewall (Starting State)

Deploy Storage, Key Vault, VNet, Bastion, and a test VM. NSP is **not** deployed. PaaS services use their own network firewall rules.

```bash
# Option A – using the deploy script (recommended)
chmod +x scripts/deploy.sh
./scripts/deploy.sh \
  --resource-group rg-nsp-lab \
  --location eastus \
  --phase builtinFirewall \
  --object-id $ADMIN_OBJECT_ID \
  --ip $MY_IP

# Option B – using Azure CLI directly
az deployment group create \
  --resource-group rg-nsp-lab \
  --template-file main.bicep \
  --parameters main.bicepparam \
  --parameters adminObjectId=$ADMIN_OBJECT_ID adminPassword='YourPassword123!'
```

**Expected result:** Storage Account and Key Vault have a `defaultAction: Deny` firewall with your IP in the allow-list.

---

### Phase 2 — NSP in Learning Mode

Add the NSP and associate it with both PaaS resources in **Learning** mode. The existing firewall rules remain active. NSP observes traffic and emits logs.

```bash
# Option A – deploy script
./scripts/deploy.sh \
  --resource-group rg-nsp-lab \
  --phase nspLearning \
  --object-id $ADMIN_OBJECT_ID \
  --ip $MY_IP

# Option B – Azure CLI
az deployment group create \
  --resource-group rg-nsp-lab \
  --template-file main.bicep \
  --parameters parameters/phase2-nsp-learning.bicepparam \
  --parameters adminObjectId=$ADMIN_OBJECT_ID adminPassword='YourPassword123!'
```

**What changes:**
- `publicNetworkAccess` on both resources switches to `SecuredByPerimeter`.
- NSP is created with a profile containing inbound IP and subscription-level rules.
- NSP associations are in `Learning` mode — no traffic is blocked.

**Action:** Enable Diagnostic Settings on the NSP:

```bash
NSP_ID=$(az network perimeter list --resource-group rg-nsp-lab --query "[0].id" -o tsv)

az monitor diagnostic-settings create \
  --name nsp-diag \
  --resource $NSP_ID \
  --logs '[{"category":"NspPublicInboundPerimeterRulesAllowed","enabled":true},{"category":"NspPublicInboundPerimeterRulesDenied","enabled":true},{"category":"NspPublicOutboundPerimeterRulesAllowed","enabled":true},{"category":"NspPublicOutboundPerimeterRulesDenied","enabled":true},{"category":"NspPrivateInboundAllowed","enabled":true},{"category":"NspPublicInboundResourceRulesAllowed","enabled":true},{"category":"NspPublicInboundResourceRulesDenied","enabled":true}]' \
  --workspace <LOG_ANALYTICS_WORKSPACE_RESOURCE_ID>
```

**Query NSP logs** (Log Analytics KQL):

```kql
// All traffic matched by NSP in the last hour
NSPMatchedFlows
| where TimeGenerated > ago(1h)
| project TimeGenerated, ResourceId, SourceIp, DestinationIp, DestinationPort, AccessRuleVersion, MatchedRule, ResultAction
| order by TimeGenerated desc
```

---

### Phase 3 — NSP Enforced

Switch NSP associations to **Enforced** mode. NSP is now the sole network access controller. Non-matching traffic is **denied**.

```bash
# Option A – deploy script
./scripts/deploy.sh \
  --resource-group rg-nsp-lab \
  --phase nspEnforced \
  --object-id $ADMIN_OBJECT_ID \
  --ip $MY_IP

# Option B – Azure CLI
az deployment group create \
  --resource-group rg-nsp-lab \
  --template-file main.bicep \
  --parameters parameters/phase3-nsp-enforced.bicepparam \
  --parameters adminObjectId=$ADMIN_OBJECT_ID adminPassword='YourPassword123!'
```

**What changes:**
- NSP association `accessMode` → `Enforced`.
- The NSP profile's access rules are now authoritative.
- Built-in firewall rules are overridden by NSP in Enforced mode.

---

## Testing Connectivity

### From the Test VM (via Bastion)

1. Open [Azure Portal](https://portal.azure.com) → find `nsplab-vm`
2. Click **Connect → Bastion** → enter credentials
3. Run the following commands in the VM terminal:

```bash
# Use VM managed identity
az login --identity

# Test Storage Account access via private endpoint (should always work)
SA_NAME=$(az storage account list --resource-group rg-nsp-lab --query "[0].name" -o tsv)
az storage blob list \
  --account-name $SA_NAME \
  --container-name raw-data \
  --auth-mode login \
  --output table

# Test Key Vault access via private endpoint + MSI (should always work)
KV_NAME=$(az keyvault list --resource-group rg-nsp-lab --query "[0].name" -o tsv)
az keyvault secret list --vault-name $KV_NAME --output table
az keyvault secret show --vault-name $KV_NAME --name db-connection-string --query "value" -o tsv
```

### From Your Workstation (PowerShell)

```powershell
.\scripts\test-access.ps1 -ResourceGroup rg-nsp-lab
```

### Simulating a Block (Phase 3 Demo)

```bash
NSP_NAME=$(az network perimeter list -g rg-nsp-lab --query "[0].name" -o tsv)

# Remove the IP inbound rule → should block your workstation
az network perimeter profile access-rule delete \
  --resource-group rg-nsp-lab \
  --perimeter-name $NSP_NAME \
  --profile-name default-profile \
  --name inbound-corporate-ip --yes

# Verify block: try accessing Storage from workstation → 403/timeout
# Check logs: NSPPublicInboundPerimeterRulesDenied in Log Analytics

# Restore the rule
az network perimeter profile access-rule create \
  --resource-group rg-nsp-lab \
  --perimeter-name $NSP_NAME \
  --profile-name default-profile \
  --name inbound-corporate-ip \
  --direction Inbound \
  --address-prefixes "$MY_IP"
```

---

## NSP Diagnostic Logs Reference

| Log Category | Description |
|-------------|-------------|
| `NspPublicInboundPerimeterRulesAllowed` | Inbound public traffic allowed by NSP profile rules |
| `NspPublicInboundPerimeterRulesDenied` | Inbound public traffic denied by NSP profile rules |
| `NspPublicOutboundPerimeterRulesAllowed` | Outbound traffic allowed by profile rules |
| `NspPublicOutboundPerimeterRulesDenied` | Outbound traffic denied by profile rules |
| `NspPrivateInboundAllowed` | Private endpoint traffic (always allowed in NSP) |
| `NspPublicInboundResourceRulesAllowed` | Traffic allowed by resource-level firewall within NSP |
| `NspPublicInboundResourceRulesDenied` | Traffic denied by resource-level firewall within NSP |

### Useful KQL Queries

```kql
// Denied inbound traffic – identify missing rules
NSPMatchedFlows
| where TimeGenerated > ago(24h)
| where ResultAction == "Deny"
| summarize Count=count() by SourceIp, DestinationIp, MatchedRule
| order by Count desc

// Traffic by source IP
NSPMatchedFlows
| where TimeGenerated > ago(1h)
| summarize Count=count() by SourceIp, ResultAction
| order by Count desc
```

---

## NSP vs. PaaS Built-in Firewall

| Feature | Built-in PaaS Firewall | Azure NSP |
|---------|----------------------|-----------|
| Scope | Per-resource | Multiple resources (Storage + KV + more) |
| Management plane | Per-resource | Centralised NSP resource |
| IP rules | ✅ | ✅ |
| VNet/subnet rules | ✅ (service endpoints) | ❌ (use private endpoints) |
| Subscription rules | ❌ | ✅ |
| NSP peering | ❌ | ✅ |
| FQDN outbound rules | ❌ | ✅ |
| Diagnostic logs | Per-resource | Centralised NSP logs |

---

## Troubleshooting

**NSP not available in region:** Try `eastus`, `westeurope`, or `southeastasia`.

**VM cannot reach Storage/KV via private endpoint:**
```bash
# From VM, check DNS resolution
nslookup <storageAccountName>.blob.core.windows.net
# Should resolve to 10.10.x.x, not a public IP
```

**Storage/KV returns 403 in Phase 3:** Your IP may not be in the NSP inbound rule.
```bash
curl https://api.ipify.org  # Get your current IP
# Then update the NSP inbound IP rule
```

---

## Cleanup

```bash
./scripts/cleanup.sh --resource-group rg-nsp-lab
# Or with auto-confirm:
./scripts/cleanup.sh --resource-group rg-nsp-lab --yes
```

---

## Resources

| Resource | Link |
|----------|------|
| Azure NSP Overview | https://learn.microsoft.com/azure/private-link/network-security-perimeter-overview |
| NSP Diagnostic Logs | https://learn.microsoft.com/azure/private-link/network-security-perimeter-diagnostic-logs |
| NSP with Storage | https://learn.microsoft.com/azure/storage/common/network-security-perimeter |
| NSP with Key Vault | https://learn.microsoft.com/azure/key-vault/general/network-security |
| AVM – Storage Account | https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/storage/storage-account |
| AVM – Key Vault | https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/key-vault/vault |
| AVM – Virtual Network | https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/network/virtual-network |

---

## License

MIT License — see [LICENSE](LICENSE) for details.