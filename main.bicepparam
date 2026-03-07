// main.bicepparam – Phase 1: Built-in Firewall (starting state)
// ══════════════════════════════════════════════════════════════
// Deploy the base lab infrastructure with PaaS built-in firewall rules.
// This represents the "as-is" posture before NSP migration.
//
// Deployment command:
//   az deployment group create \
//     --resource-group rg-nsp-lab \
//     --template-file main.bicep \
//     --parameters main.bicepparam
//
// After deployment, verify that:
//   1. The VM CAN reach Storage/KV via private endpoints (always allowed).
//   2. Direct public access from the allowed corporate IP works.
//   3. Direct public access from any other IP is blocked (firewall deny).

using './main.bicep'

param location = 'eastus'
param namePrefix = 'nsplab'
param deploymentPhase = 'builtinFirewall'

// ── Replace with your corporate/on-prem CIDR or your public IP ───────────────
// Find your public IP: curl https://api.ipify.org
// Example: '203.0.113.50/32'  or  '203.0.113.0/24'
param allowedIpPrefix = '0.0.0.0/32' // REPLACE WITH YOUR IP

// ── Replace with the Object ID of the user deploying the lab ─────────────────
// Find it: az ad signed-in-user show --query id -o tsv
param adminObjectId = '00000000-0000-0000-0000-000000000000' // REPLACE

param adminUsername = 'labadmin'
param adminPassword = 'P@ssw0rd-NSP-Lab-2024!' // CHANGE BEFORE DEPLOYING

param vmSize = 'Standard_B2s'

param tags = {
  project: 'azure-nsp-lab'
  environment: 'lab'
  phase: 'builtinFirewall'
  owner: 'network-team'
}
