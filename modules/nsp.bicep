/*
  Module: nsp.bicep
  Description: Deploys an Azure Network Security Perimeter (NSP) and
               associates it with the Storage Account and Key Vault.

  NSP Concepts Demonstrated
  ═════════════════════════
  ┌─────────────────────────────────────────────────────────────────┐
  │  Network Security Perimeter                                      │
  │  ┌──────────────────────────────────────────────────────────┐   │
  │  │  Profile                                                  │   │
  │  │  ┌─────────────────────┐  ┌────────────────────────────┐ │   │
  │  │  │  Inbound Rules       │  │  Outbound Rules             │ │   │
  │  │  │  • Corporate IP/CIDR │  │  • Azure Monitor FQDN       │ │   │
  │  │  │  • Subscription ID   │  │  • Microsoft Entra FQDN     │ │   │
  │  │  └─────────────────────┘  └────────────────────────────┘ │   │
  │  └──────────────────────────────────────────────────────────┘   │
  │  Resource Associations                                            │
  │    • Storage Account  →  Profile  (accessMode: Learning/Enforced)│
  │    • Key Vault        →  Profile  (accessMode: Learning/Enforced)│
  └─────────────────────────────────────────────────────────────────┘

  Access Modes
  ─────────────
  Learning  – NSP logs what traffic would be affected; nothing is blocked yet.
              Use this during the discovery / migration phase.
  Audit     – NSP evaluates rules and logs denials but still allows all traffic.
  Enforced  – NSP rules are active; non-matching traffic is denied.

  Real-World Migration Path
  ──────────────────────────
  1. Deploy NSP with associations in Learning mode alongside existing firewall.
  2. Review NSP Diagnostic Logs to identify legitimate traffic patterns.
  3. Add appropriate access rules (IP, subscription, NSP peering).
  4. Switch association access mode to Enforced.
  5. Remove / relax legacy firewall rules on Storage and Key Vault.
*/

@description('Azure region for all resources')
param location string

@description('Name for the Network Security Perimeter')
param nspName string

@description('Resource ID of the Storage Account to associate with the NSP')
param storageAccountId string

@description('Resource ID of the Key Vault to associate with the NSP')
param keyVaultId string

@description('''
NSP association access mode for both resources:
  Learning  – observes traffic, blocks nothing (use during discovery).
  Audit     – evaluates rules and logs denials; still allows all traffic.
  Enforced  – enforces rules; non-matching traffic is denied.
''')
@allowed(['Learning', 'Audit', 'Enforced'])
param accessMode string = 'Learning'

@description('Corporate / on-premises IP prefixes (CIDR) to allow inbound in NSP profile')
param inboundAllowedIpPrefixes array = []

@description('Azure Subscription ID(s) whose resources may access the PaaS services via NSP')
param inboundAllowedSubscriptionIds array = []

@description('Outbound FQDNs the PaaS resources are permitted to reach (e.g. Azure Monitor)')
param outboundAllowedFqdns array = [
  '*.monitor.azure.com'
  '*.ods.opinsights.azure.com'
  '*.oms.opinsights.azure.com'
  'login.microsoftonline.com'
]

@description('Resource tags')
param tags object = {}

// ── Network Security Perimeter ─────────────────────────────────────────────────
resource nsp 'Microsoft.Network/networkSecurityPerimeters@2023-08-01-preview' = {
  name: nspName
  location: location
  tags: tags
  properties: {}
}

// ── NSP Profile ────────────────────────────────────────────────────────────────
resource nspProfile 'Microsoft.Network/networkSecurityPerimeters/profiles@2023-08-01-preview' = {
  parent: nsp
  name: 'default-profile'
  location: location
  properties: {}
}

// ── Inbound Rule: Corporate / On-Premises IP Ranges ────────────────────────────
resource inboundRuleIp 'Microsoft.Network/networkSecurityPerimeters/profiles/accessRules@2023-08-01-preview' = if (!empty(inboundAllowedIpPrefixes)) {
  parent: nspProfile
  name: 'inbound-corporate-ip'
  properties: {
    direction: 'Inbound'
    addressPrefixes: inboundAllowedIpPrefixes
  }
}

// ── Inbound Rule: Azure Subscriptions ─────────────────────────────────────────
resource inboundRuleSubscriptions 'Microsoft.Network/networkSecurityPerimeters/profiles/accessRules@2023-08-01-preview' = if (!empty(inboundAllowedSubscriptionIds)) {
  parent: nspProfile
  name: 'inbound-azure-subscriptions'
  properties: {
    direction: 'Inbound'
    subscriptions: [for subId in inboundAllowedSubscriptionIds: {
      id: '/subscriptions/${subId}'
    }]
  }
}

// ── Outbound Rule: Azure Monitor, Entra ID, and partner telemetry ───────────────
resource outboundRuleFqdns 'Microsoft.Network/networkSecurityPerimeters/profiles/accessRules@2023-08-01-preview' = {
  parent: nspProfile
  name: 'outbound-azure-services'
  properties: {
    direction: 'Outbound'
    fullyQualifiedDomainNames: outboundAllowedFqdns
  }
}

// ── Resource Association: Storage Account ─────────────────────────────────────
// Association name must be unique within the NSP and contain only
// alphanumeric characters and hyphens.
resource storageAssociation 'Microsoft.Network/networkSecurityPerimeters/resourceAssociations@2023-08-01-preview' = {
  parent: nsp
  name: 'assoc-storage'
  location: location
  properties: {
    privateLinkResource: {
      id: storageAccountId
    }
    profile: {
      id: nspProfile.id
    }
    accessMode: accessMode
  }
}

// ── Resource Association: Key Vault ───────────────────────────────────────────
resource keyVaultAssociation 'Microsoft.Network/networkSecurityPerimeters/resourceAssociations@2023-08-01-preview' = {
  parent: nsp
  name: 'assoc-keyvault'
  location: location
  properties: {
    privateLinkResource: {
      id: keyVaultId
    }
    profile: {
      id: nspProfile.id
    }
    accessMode: accessMode
  }
}

// ── Outputs ────────────────────────────────────────────────────────────────────
output nspId string = nsp.id
output nspName string = nsp.name
output nspProfileId string = nspProfile.id
output storageAssociationId string = storageAssociation.id
output keyVaultAssociationId string = keyVaultAssociation.id
