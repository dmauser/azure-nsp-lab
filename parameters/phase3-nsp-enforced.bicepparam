// parameters/phase3-nsp-enforced.bicepparam – Phase 3: NSP Enforced Mode
// ═══════════════════════════════════════════════════════════════════════
// Switch NSP to Enforced mode. NSP rules are now the authoritative
// control plane. The built-in PaaS firewall is overridden.
//
// Deployment command:
//   az deployment group create \
//     --resource-group rg-nsp-lab \
//     --template-file main.bicep \
//     --parameters parameters/phase3-nsp-enforced.bicepparam
//
// After deployment:
//   1. Traffic matching NSP inbound rules continues to work.
//   2. Traffic NOT matching any rule is blocked (verify with test-access.ps1).
//   3. Observe block events in NSP Diagnostic Logs / Azure Monitor.
//   4. Optionally demo by temporarily removing the IP rule and re-running tests.

using '../main.bicep'

param location = 'eastus'
param namePrefix = 'nsplab'
param deploymentPhase = 'nspEnforced'

param allowedIpPrefix = '0.0.0.0/32' // REPLACE WITH YOUR IP

param inboundAllowedSubscriptionIds = []

param adminObjectId = '00000000-0000-0000-0000-000000000000' // REPLACE
param adminUsername = 'labadmin'
param adminPassword = 'P@ssw0rd-NSP-Lab-2024!' // CHANGE BEFORE DEPLOYING

param vmSize = 'Standard_B2s'

param tags = {
  project: 'azure-nsp-lab'
  environment: 'lab'
  phase: 'nspEnforced'
  owner: 'network-team'
}
