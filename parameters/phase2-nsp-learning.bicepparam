// parameters/phase2-nsp-learning.bicepparam – Phase 2: NSP Learning Mode
// ════════════════════════════════════════════════════════════════════════
// Deploy the NSP alongside existing firewall rules in Learning mode.
// NSP observes traffic but does NOT block anything yet.
//
// Deployment command:
//   az deployment group create \
//     --resource-group rg-nsp-lab \
//     --template-file main.bicep \
//     --parameters parameters/phase2-nsp-learning.bicepparam
//
// After deployment:
//   1. Open NSP > Diagnostic Settings → enable logs to Log Analytics.
//   2. Generate traffic (run test-access.ps1 / test-access.sh from the VM).
//   3. Query NSP logs in Log Analytics to review what would be allowed/denied.
//   4. Fine-tune access rules before enforcing.

using '../main.bicep'

param location = 'eastus'
param namePrefix = 'nsplab'
param deploymentPhase = 'nspLearning'

param allowedIpPrefix = '0.0.0.0/32' // REPLACE WITH YOUR IP

// Subscription IDs that should have inbound access through NSP.
// Default = current subscription (resolved at deploy time).
param inboundAllowedSubscriptionIds = []

param adminObjectId = '00000000-0000-0000-0000-000000000000' // REPLACE
param adminUsername = 'labadmin'
param adminPassword = 'P@ssw0rd-NSP-Lab-2024!' // CHANGE BEFORE DEPLOYING

param vmSize = 'Standard_B2s'

param tags = {
  project: 'azure-nsp-lab'
  environment: 'lab'
  phase: 'nspLearning'
  owner: 'network-team'
}
