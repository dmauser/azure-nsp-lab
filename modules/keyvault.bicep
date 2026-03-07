/*
  Module: keyvault.bicep
  Description: Deploys Azure Key Vault for the NSP lab.

  Real-World Use Case:
  ═══════════════════
  A multi-tier web application (front-end, API, worker VMs) retrieves
  database connection strings, third-party API keys, and TLS certificates
  from Key Vault at startup and periodically via MSI-based access. Access
  was previously governed by Key Vault firewall rules (VNet service endpoints
  for the application VNet, plus an explicit IP allow-list for the DevOps
  pipeline agents running on-premises). This module models that same resource
  in two phases:

    • builtinFirewall  – Key Vault firewall enabled; specific IPs and VNet
                         service-endpoint rules control who can reach the
                         data-plane. Public network access = Enabled.
    • nsp              – Public network access set to SecuredByPerimeter;
                         NSP profile takes over; built-in rules are preserved
                         for reference but overridden by NSP in Enforced mode.
*/

@description('Azure region for all resources')
param location string

@description('Key Vault name (3–24 chars, globally unique)')
param keyVaultName string

@description('Object ID of the principal that should receive initial Vault access (e.g. the deployment SP)')
param adminObjectId string

@description('Subnet resource ID for private endpoint placement')
param peSubnetId string

@description('Private DNS Zone resource ID (privatelink.vaultcore.azure.net)')
param dnsZoneKeyVaultId string

@description('''
Deployment phase controls the network access posture:
  builtinFirewall – Key Vault firewall allow-lists specific IPs.
  nsp             – Public access set to SecuredByPerimeter; NSP takes over.
''')
@allowed(['builtinFirewall', 'nsp'])
param deploymentPhase string = 'builtinFirewall'

@description('On-premises / DevOps agent IP prefix to allow in builtinFirewall phase (CIDR)')
param allowedIpPrefix string = ''

@description('Resource tags')
param tags object = {}

// ── Derived variables ──────────────────────────────────────────────────────────

var publicNetworkAccess = deploymentPhase == 'nsp' ? 'SecuredByPerimeter' : 'Enabled'

var networkAcls = {
  bypass: 'AzureServices'
  defaultAction: 'Deny'
  ipRules: !empty(allowedIpPrefix) && deploymentPhase == 'builtinFirewall'
    ? [{ value: allowedIpPrefix }]
    : []
  virtualNetworkRules: []
}

// ── Key Vault (AVM) ────────────────────────────────────────────────────────────
module keyVault 'br/public:avm/res/key-vault/vault:0.10.2' = {
  name: 'keyVaultDeploy'
  params: {
    name: keyVaultName
    location: location
    tags: tags

    sku: 'standard'
    enableRbacAuthorization: true       // use Azure RBAC instead of access policies
    enableVaultForDeployment: false
    enableVaultForDiskEncryption: false
    enableVaultForTemplateDeployment: true
    enableSoftDelete: true
    softDeleteRetentionInDays: 7
    enablePurgeProtection: false        // disabled so lab can be cleanly torn down

    publicNetworkAccess: publicNetworkAccess
    networkAcls: networkAcls

    // Role assignments – give the deploying principal Key Vault Administrator
    roleAssignments: [
      {
        roleDefinitionIdOrName: 'Key Vault Administrator'
        principalId: adminObjectId
        principalType: 'User'
      }
    ]

    // Secrets pre-seeded for the lab demo
    secrets: [
      {
        name: 'db-connection-string'
        value: 'Server=sql-prod.database.windows.net;Database=AppDB;Authentication=Active Directory Default;'
        contentType: 'application/x-connection-string'
        attributes: {
          enabled: true
        }
      }
      {
        name: 'api-key-thirdparty'
        value: 'DEMO-API-KEY-REPLACE-IN-PRODUCTION'
        contentType: 'text/plain'
        attributes: {
          enabled: true
        }
      }
      {
        name: 'storage-sas-token'
        value: 'sv=2022-11-02&ss=b&srt=sco&sp=rwdlacupiytfx&se=2030-01-01T00:00:00Z&st=2024-01-01T00:00:00Z&spr=https&sig=DEMO'
        contentType: 'text/plain'
        attributes: {
          enabled: true
        }
      }
    ]

    // Private Endpoint – always deployed for resolution inside the VNet
    privateEndpoints: [
      {
        name: '${keyVaultName}-pe-vault'
        service: 'vault'
        subnetResourceId: peSubnetId
        privateDnsZoneGroup: {
          name: 'vaultDnsGroup'
          privateDnsZoneGroupConfigs: [
            {
              name: 'vault'
              privateDnsZoneResourceId: dnsZoneKeyVaultId
            }
          ]
        }
      }
    ]
  }
}

// ── Outputs ────────────────────────────────────────────────────────────────────
output keyVaultId string = keyVault.outputs.resourceId
output keyVaultName string = keyVault.outputs.name
output keyVaultUri string = keyVault.outputs.uri
