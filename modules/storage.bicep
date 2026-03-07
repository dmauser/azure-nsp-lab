/*
  Module: storage.bicep
  Description: Deploys Azure Data Lake Storage Gen2 (ADLS Gen2) for the NSP lab.

  Real-World Use Case:
  ═══════════════════
  A data engineering team runs Spark/Databricks jobs that read raw data from and
  write processed results back to ADLS Gen2 containers. Access control was
  originally enforced through Storage Account network firewall rules
  (IP allow-lists for on-premises CIDR ranges and service endpoints for the
  Azure VNet). This module shows that same resource configured in two modes:

    • builtinFirewall  – classic approach: public network access enabled,
                         specific IP ranges and VNet subnets allowed via
                         the Storage firewall, all other traffic denied.
    • nsp              – NSP approach: public network access set to
                         SecuredByPerimeter so the NSP controls all traffic.
                         Built-in firewall rules are preserved but effectively
                         overridden by the NSP profile associations.
*/

@description('Azure region for all resources')
param location string

@description('Storage Account name (must be globally unique, 3-24 lowercase alphanum)')
param storageAccountName string

@description('Subnet resource ID for private endpoint placement')
param peSubnetId string

@description('Private DNS Zone resource ID for blob (privatelink.blob.core.windows.net)')
param dnsZoneStorageBlobId string

@description('Private DNS Zone resource ID for dfs (privatelink.dfs.core.windows.net)')
param dnsZoneStorageDfsId string

@description('''
Deployment phase controls the network access posture:
  builtinFirewall – Storage firewall allow-lists specific IPs / subnets.
  nsp             – Public access set to SecuredByPerimeter; NSP takes over.
''')
@allowed(['builtinFirewall', 'nsp'])
param deploymentPhase string = 'builtinFirewall'

@description('On-premises / corporate IP prefix to allow in builtinFirewall phase (CIDR, e.g. 203.0.113.0/24)')
param allowedIpPrefix string = ''

@description('Resource tags')
param tags object = {}

// ── Derived variables ──────────────────────────────────────────────────────────

// In builtinFirewall phase we explicitly allow the supplied IP prefix.
// In nsp phase we set the publicNetworkAccess to 'SecuredByPerimeter' so the
// NSP association fully controls inbound/outbound traffic.
var publicNetworkAccess = deploymentPhase == 'nsp' ? 'SecuredByPerimeter' : 'Enabled'

var networkAcls = {
  bypass: 'AzureServices,Logging,Metrics'
  defaultAction: 'Deny'
  ipRules: !empty(allowedIpPrefix) && deploymentPhase == 'builtinFirewall'
    ? [{ value: allowedIpPrefix, action: 'Allow' }]
    : []
  virtualNetworkRules: []
}

// ── Storage Account (AVM) ──────────────────────────────────────────────────────
module storageAccount 'br/public:avm/res/storage/storage-account:0.14.3' = {
  name: 'storageAccountDeploy'
  params: {
    name: storageAccountName
    location: location
    tags: tags

    // ADLS Gen2 – hierarchical namespace for analytics workloads
    kind: 'StorageV2'
    skuName: 'Standard_LRS'
    enableHierarchicalNamespace: true

    // Disable public blob access (no anonymous access)
    allowBlobPublicAccess: false

    // Allow only Azure AD-based auth (no Shared Key unless explicitly needed)
    allowSharedKeyAccess: true   // kept true so lab scripts can use SAS tokens
    defaultToOAuthAuthentication: false

    // Network posture is driven by the deployment phase
    publicNetworkAccess: publicNetworkAccess
    networkAcls: networkAcls

    // Blob service settings
    blobServices: {
      containers: [
        {
          name: 'raw-data'
          publicAccess: 'None'
          metadata: {
            purpose: 'Landing zone for raw ingested data'
          }
        }
        {
          name: 'processed-data'
          publicAccess: 'None'
          metadata: {
            purpose: 'Output of Spark transformation jobs'
          }
        }
        {
          name: 'configs'
          publicAccess: 'None'
          metadata: {
            purpose: 'Pipeline configuration files'
          }
        }
      ]
      deleteRetentionPolicy: {
        enabled: true
        days: 7
      }
    }

    // Private Endpoints – always deployed so NSP phase can use them
    privateEndpoints: [
      {
        name: '${storageAccountName}-pe-blob'
        service: 'blob'
        subnetResourceId: peSubnetId
        privateDnsZoneGroup: {
          name: 'blobDnsGroup'
          privateDnsZoneGroupConfigs: [
            {
              name: 'blob'
              privateDnsZoneResourceId: dnsZoneStorageBlobId
            }
          ]
        }
      }
      {
        name: '${storageAccountName}-pe-dfs'
        service: 'dfs'
        subnetResourceId: peSubnetId
        privateDnsZoneGroup: {
          name: 'dfsDnsGroup'
          privateDnsZoneGroupConfigs: [
            {
              name: 'dfs'
              privateDnsZoneResourceId: dnsZoneStorageDfsId
            }
          ]
        }
      }
    ]
  }
}

// ── Outputs ────────────────────────────────────────────────────────────────────
output storageAccountId string = storageAccount.outputs.resourceId
output storageAccountName string = storageAccount.outputs.name
output storageAccountPrimaryEndpointBlob string = storageAccount.outputs.primaryBlobEndpoint
