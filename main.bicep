/*
  main.bicep – Azure Network Security Perimeter (NSP) Lab
  ════════════════════════════════════════════════════════
  This template orchestrates the full lab infrastructure and supports three
  deployment phases that walk participants through a real-world migration from
  PaaS built-in firewall rules to Azure Network Security Perimeter.

  Phase 1 – builtinFirewall
  ─────────────────────────
  Deploy Storage Account and Key Vault with classic network firewall rules:
    • Storage Account: firewall deny-all default; IP allow-list for corporate CIDR.
    • Key Vault:       firewall deny-all default; IP allow-list for DevOps agents.
  NSP is NOT deployed in this phase. This represents the "as-is" state.

  Phase 2 – nspLearning
  ──────────────────────
  Create Network Security Perimeter with associations in Learning mode:
    • Built-in firewall rules remain active (belt-and-suspenders approach).
    • NSP observes all traffic and emits diagnostic logs without blocking.
    • Use the NSP Activity Logs / Diagnostic Logs to validate traffic patterns
      before enforcing the perimeter.

  Phase 3 – nspEnforced
  ──────────────────────
  Switch NSP associations to Enforced mode:
    • NSP profile's access rules are now the sole control plane.
    • Built-in PaaS firewall is overridden by NSP in Enforced mode; rules become
      effectively redundant (they can be cleaned up for clarity).
    • Simulate an access denial by removing an IP rule and observe the block in
      NSP diagnostic logs.

  Deployment (example):
  ─────────────────────
    az deployment group create \
      --resource-group rg-nsp-lab \
      --template-file main.bicep \
      --parameters main.bicepparam

  To advance phases, re-deploy with an updated main.bicepparam that changes
  the `deploymentPhase` value.
*/

targetScope = 'resourceGroup'

// ── Parameters ─────────────────────────────────────────────────────────────────

@description('Azure region for all resources. Must support NSP (check Azure docs for region availability).')
param location string = resourceGroup().location

@description('Short name prefix used to build resource names (max 8 chars, lowercase alphanum).')
@maxLength(8)
param namePrefix string = 'nsplab'

@description('''
Lab deployment phase:
  builtinFirewall – PaaS resources use their own network firewall rules.
  nspLearning     – NSP is deployed in Learning mode alongside the firewall.
  nspEnforced     – NSP is in Enforced mode; it overrides the built-in firewall.
''')
@allowed(['builtinFirewall', 'nspLearning', 'nspEnforced'])
param deploymentPhase string = 'builtinFirewall'

@description('Corporate / on-premises CIDR prefix to allow through firewall or NSP inbound rule (e.g. 203.0.113.0/24). Leave empty to skip IP-based rules.')
param allowedIpPrefix string = ''

@description('Azure Subscription ID(s) to allow via NSP inbound subscription rule. Defaults to the current subscription if empty array is supplied.')
param inboundAllowedSubscriptionIds array = []

@description('Object ID of the principal deploying the lab (for Key Vault access policy seeding).')
param adminObjectId string

@description('VM administrator username.')
param adminUsername string = 'labadmin'

@description('VM administrator password.')
@secure()
param adminPassword string

@description('VM size for the test VM.')
param vmSize string = 'Standard_B2s'

@description('Resource tags applied to all resources.')
param tags object = {
  project: 'azure-nsp-lab'
  environment: 'lab'
  phase: deploymentPhase
}

// ── Derived Variables ──────────────────────────────────────────────────────────

// Unique suffix built from the resource group ID to avoid naming collisions
var uniqueSuffix = substring(uniqueString(resourceGroup().id), 0, 5)

var storageAccountName = '${namePrefix}st${uniqueSuffix}'
var keyVaultName = '${namePrefix}-kv-${uniqueSuffix}'
var nspName = '${namePrefix}-nsp'

// Map lab phase to the Storage / KV module's deploymentPhase parameter
var paasPhase = deploymentPhase == 'builtinFirewall' ? 'builtinFirewall' : 'nsp'

// Map lab phase to NSP access mode
var nspAccessMode = deploymentPhase == 'nspEnforced' ? 'Enforced' : 'Learning'

// Resolve inbound subscription list: default to current subscription
var resolvedSubscriptionIds = empty(inboundAllowedSubscriptionIds)
  ? [subscription().subscriptionId]
  : inboundAllowedSubscriptionIds

// ── Networking ─────────────────────────────────────────────────────────────────
module network './modules/network.bicep' = {
  name: 'networkDeploy'
  params: {
    location: location
    namePrefix: namePrefix
    tags: tags
  }
}

// ── Storage Account (ADLS Gen2) ────────────────────────────────────────────────
module storage './modules/storage.bicep' = {
  name: 'storageDeploy'
  params: {
    location: location
    storageAccountName: storageAccountName
    peSubnetId: network.outputs.peSubnetId
    dnsZoneStorageBlobId: network.outputs.dnsZoneStorageBlobId
    dnsZoneStorageDfsId: network.outputs.dnsZoneStorageDfsId
    deploymentPhase: paasPhase
    allowedIpPrefix: allowedIpPrefix
    tags: tags
  }
}

// ── Key Vault ──────────────────────────────────────────────────────────────────
module keyvault './modules/keyvault.bicep' = {
  name: 'keyVaultDeploy'
  params: {
    location: location
    keyVaultName: keyVaultName
    adminObjectId: adminObjectId
    peSubnetId: network.outputs.peSubnetId
    dnsZoneKeyVaultId: network.outputs.dnsZoneKeyVaultId
    deploymentPhase: paasPhase
    allowedIpPrefix: allowedIpPrefix
    tags: tags
  }
}

// ── Test VM ────────────────────────────────────────────────────────────────────
module vm './modules/vm.bicep' = {
  name: 'vmDeploy'
  params: {
    location: location
    namePrefix: namePrefix
    vmSubnetId: network.outputs.vmSubnetId
    adminUsername: adminUsername
    adminPassword: adminPassword
    vmSize: vmSize
    tags: tags
  }
}

// ── Role Assignments: VM MSI → Storage + Key Vault ─────────────────────────────
// Storage Blob Data Contributor – allows the VM to read/write blobs via MSI
resource storageBlobRoleAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(storage.outputs.storageAccountId, vm.outputs.vmPrincipalId, 'ba92f5b4-2d11-453d-a403-e96b0029c9fe')
  scope: resourceGroup()
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'ba92f5b4-2d11-453d-a403-e96b0029c9fe') // Storage Blob Data Contributor
    principalId: vm.outputs.vmPrincipalId
    principalType: 'ServicePrincipal'
  }
}

// Key Vault Secrets User – allows the VM to read secrets via MSI
resource kvSecretsRoleAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(keyvault.outputs.keyVaultId, vm.outputs.vmPrincipalId, '4633458b-17de-408a-b874-0445c86b69e6')
  scope: resourceGroup()
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '4633458b-17de-408a-b874-0445c86b69e6') // Key Vault Secrets User
    principalId: vm.outputs.vmPrincipalId
    principalType: 'ServicePrincipal'
  }
}

// ── Network Security Perimeter (Phase 2 and 3 only) ────────────────────────────
module nsp './modules/nsp.bicep' = if (deploymentPhase != 'builtinFirewall') {
  name: 'nspDeploy'
  params: {
    location: location
    nspName: nspName
    storageAccountId: storage.outputs.storageAccountId
    keyVaultId: keyvault.outputs.keyVaultId
    accessMode: nspAccessMode
    inboundAllowedIpPrefixes: !empty(allowedIpPrefix) ? [allowedIpPrefix] : []
    inboundAllowedSubscriptionIds: resolvedSubscriptionIds
    tags: tags
  }
}

// ── Outputs ────────────────────────────────────────────────────────────────────
output resourceGroupName string = resourceGroup().name
output location string = location
output deploymentPhase string = deploymentPhase

output vnetId string = network.outputs.vnetId
output vnetName string = network.outputs.vnetName

output storageAccountName string = storage.outputs.storageAccountName
output storageAccountId string = storage.outputs.storageAccountId
output storagePrimaryBlobEndpoint string = storage.outputs.storageAccountPrimaryEndpointBlob

output keyVaultName string = keyvault.outputs.keyVaultName
output keyVaultId string = keyvault.outputs.keyVaultId
output keyVaultUri string = keyvault.outputs.keyVaultUri

output vmName string = vm.outputs.vmName
output vmId string = vm.outputs.vmId
output vmManagedIdentityPrincipalId string = vm.outputs.vmPrincipalId

output nspId string = deploymentPhase != 'builtinFirewall' ? nsp!.outputs.nspId : 'not deployed'
output nspName string = deploymentPhase != 'builtinFirewall' ? nsp!.outputs.nspName : 'not deployed'
