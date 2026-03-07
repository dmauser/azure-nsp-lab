/*
  Module: vm.bicep
  Description: Deploys a Linux test VM used to validate connectivity to
               Storage Account and Key Vault in each lab phase.

  The VM deliberately has no public IP – access is exclusively via Azure
  Bastion. A system-assigned managed identity is enabled so the VM can
  authenticate to Storage and Key Vault using MSI (no secrets stored on disk).
*/

@description('Azure region for all resources')
param location string

@description('Name prefix for the VM and its companion resources')
param namePrefix string

@description('Subnet resource ID where the VM NIC is placed')
param vmSubnetId string

@description('VM administrator username')
param adminUsername string

@description('VM administrator password (used only for Bastion / console access)')
@secure()
param adminPassword string

@description('VM SKU size')
param vmSize string = 'Standard_B2s'

@description('Resource tags')
param tags object = {}

// ── Network Interface ──────────────────────────────────────────────────────────
module nic 'br/public:avm/res/network/network-interface:0.4.0' = {
  name: 'nicDeploy'
  params: {
    name: '${namePrefix}-vm-nic'
    location: location
    tags: tags
    ipConfigurations: [
      {
        name: 'ipconfig1'
        subnetResourceId: vmSubnetId
        privateIPAllocationMethod: 'Dynamic'
      }
    ]
    enableAcceleratedNetworking: false
  }
}

// ── Virtual Machine (AVM) ──────────────────────────────────────────────────────
module vm 'br/public:avm/res/compute/virtual-machine:0.17.2' = {
  name: 'vmDeploy'
  params: {
    name: '${namePrefix}-vm'
    location: location
    tags: tags

    adminUsername: adminUsername
    adminPassword: adminPassword
    vmSize: vmSize

    imageReference: {
      publisher: 'Canonical'
      offer: '0001-com-ubuntu-server-jammy'
      sku: '22_04-lts-gen2'
      version: 'latest'
    }

    osDisk: {
      createOption: 'FromImage'
      managedDisk: {
        storageAccountType: 'Standard_LRS'
      }
      diskSizeGB: 64
      deleteOption: 'Delete'
    }

    osType: 'Linux'
    nicConfigurations: [
      {
        nicSuffix: '-nic'
        deleteOption: 'Delete'
        networkInterfaceResourceId: nic.outputs.resourceId
      }
    ]

    // No public IP – access only via Bastion
    disablePasswordAuthentication: false

    // System-assigned managed identity for MSI-based access to Storage / KV
    managedIdentities: {
      systemAssigned: true
    }

    // Custom data script installs Azure CLI + curl for connectivity tests
    customData: base64('''
#!/bin/bash
set -e
apt-get update -y
apt-get install -y curl jq unzip

# Install Azure CLI
curl -sL https://aka.ms/InstallAzureCLIDeb | bash

echo "NSP Lab VM ready – run /home/${USER}/test-access.sh to validate connectivity" >> /etc/motd
''')
  }
}

// ── Outputs ────────────────────────────────────────────────────────────────────
output vmId string = vm.outputs.resourceId
output vmName string = vm.outputs.name
output vmPrincipalId string = vm.outputs.systemAssignedMIPrincipalId
