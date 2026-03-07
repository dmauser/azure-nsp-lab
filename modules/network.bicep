/*
  Module: network.bicep
  Description: Deploys the core networking infrastructure for the NSP lab.
               Includes VNet, subnets, NSG, Bastion for secure VM access,
               and Private DNS Zones for PaaS private endpoints.
*/

@description('Azure region for all resources')
param location string

@description('Name prefix for all networking resources')
param namePrefix string

@description('Address space for the virtual network')
param vnetAddressPrefix string = '10.10.0.0/16'

@description('Address prefix for the VM subnet')
param vmSubnetPrefix string = '10.10.1.0/24'

@description('Address prefix for the Private Endpoints subnet')
param peSubnetPrefix string = '10.10.2.0/24'

@description('Address prefix for Azure Bastion subnet (must be /26 or larger)')
param bastionSubnetPrefix string = '10.10.3.0/26'

@description('Resource tags')
param tags object = {}

// ── NSG for VM Subnet ──────────────────────────────────────────────────────────
module nsgVm 'br/public:avm/res/network/network-security-group:0.5.0' = {
  name: 'nsgVmDeploy'
  params: {
    name: '${namePrefix}-nsg-vm'
    location: location
    tags: tags
    securityRules: [
      {
        name: 'AllowBastionInbound'
        properties: {
          priority: 100
          protocol: 'Tcp'
          access: 'Allow'
          direction: 'Inbound'
          sourceAddressPrefix: bastionSubnetPrefix
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRanges: ['22', '3389']
          description: 'Allow RDP/SSH from Bastion subnet'
        }
      }
      {
        name: 'DenyInternetInbound'
        properties: {
          priority: 4096
          protocol: '*'
          access: 'Deny'
          direction: 'Inbound'
          sourceAddressPrefix: 'Internet'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
          description: 'Deny all inbound internet traffic'
        }
      }
    ]
  }
}

// ── NSG for Private Endpoints Subnet ──────────────────────────────────────────
module nsgPe 'br/public:avm/res/network/network-security-group:0.5.0' = {
  name: 'nsgPeDeploy'
  params: {
    name: '${namePrefix}-nsg-pe'
    location: location
    tags: tags
    securityRules: []
  }
}

// ── Virtual Network ────────────────────────────────────────────────────────────
module vnet 'br/public:avm/res/network/virtual-network:0.5.1' = {
  name: 'vnetDeploy'
  params: {
    name: '${namePrefix}-vnet'
    location: location
    tags: tags
    addressPrefixes: [vnetAddressPrefix]
    subnets: [
      {
        name: 'snet-vms'
        addressPrefix: vmSubnetPrefix
        networkSecurityGroupResourceId: nsgVm.outputs.resourceId
      }
      {
        name: 'snet-private-endpoints'
        addressPrefix: peSubnetPrefix
        networkSecurityGroupResourceId: nsgPe.outputs.resourceId
        privateEndpointNetworkPolicies: 'Disabled'
      }
      {
        name: 'AzureBastionSubnet'
        addressPrefix: bastionSubnetPrefix
      }
    ]
  }
}

// ── Public IP for Azure Bastion ────────────────────────────────────────────────
module bastionPublicIp 'br/public:avm/res/network/public-ip-address:0.7.0' = {
  name: 'bastionPipDeploy'
  params: {
    name: '${namePrefix}-pip-bastion'
    location: location
    tags: tags
    skuName: 'Standard'
    publicIPAllocationMethod: 'Static'
    zones: []
  }
}

// ── Azure Bastion ──────────────────────────────────────────────────────────────
module bastion 'br/public:avm/res/network/bastion-host:0.6.0' = {
  name: 'bastionDeploy'
  params: {
    name: '${namePrefix}-bastion'
    location: location
    tags: tags
    virtualNetworkResourceId: vnet.outputs.resourceId
    publicIPAddressResourceId: bastionPublicIp.outputs.resourceId
    skuName: 'Basic'
  }
}

// ── Private DNS Zones ──────────────────────────────────────────────────────────
// Storage Blob
module dnsZoneStorageBlob 'br/public:avm/res/network/private-dns-zone:0.7.0' = {
  name: 'dnsZoneStorageBlobDeploy'
  params: {
    name: 'privatelink.blob.core.windows.net'
    tags: tags
    virtualNetworkLinks: [
      {
        name: '${namePrefix}-vnet-link-blob'
        virtualNetworkResourceId: vnet.outputs.resourceId
        registrationEnabled: false
      }
    ]
  }
}

// Storage DFS (Data Lake Gen2)
module dnsZoneStorageDfs 'br/public:avm/res/network/private-dns-zone:0.7.0' = {
  name: 'dnsZoneStorageDfsDeploy'
  params: {
    name: 'privatelink.dfs.core.windows.net'
    tags: tags
    virtualNetworkLinks: [
      {
        name: '${namePrefix}-vnet-link-dfs'
        virtualNetworkResourceId: vnet.outputs.resourceId
        registrationEnabled: false
      }
    ]
  }
}

// Key Vault
module dnsZoneKeyVault 'br/public:avm/res/network/private-dns-zone:0.7.0' = {
  name: 'dnsZoneKeyVaultDeploy'
  params: {
    name: 'privatelink.vaultcore.azure.net'
    tags: tags
    virtualNetworkLinks: [
      {
        name: '${namePrefix}-vnet-link-kv'
        virtualNetworkResourceId: vnet.outputs.resourceId
        registrationEnabled: false
      }
    ]
  }
}

// ── Outputs ────────────────────────────────────────────────────────────────────
output vnetId string = vnet.outputs.resourceId
output vnetName string = vnet.outputs.name
output vmSubnetId string = vnet.outputs.subnetResourceIds[0]
output peSubnetId string = vnet.outputs.subnetResourceIds[1]
output bastionSubnetId string = vnet.outputs.subnetResourceIds[2]
output dnsZoneStorageBlobId string = dnsZoneStorageBlob.outputs.resourceId
output dnsZoneStorageDfsId string = dnsZoneStorageDfs.outputs.resourceId
output dnsZoneKeyVaultId string = dnsZoneKeyVault.outputs.resourceId
