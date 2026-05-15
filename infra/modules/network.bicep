// ============================================================================
//  Network – VNet (10.50.0.0/16), single subnet, NSG, Standard public IP.
//  RDP is restricted to the operator's source IP.
// ============================================================================

@description('Azure region.')
param location string

@description('Naming prefix.')
param namePrefix string

@description('Source IP/CIDR allowed to RDP (e.g. 203.0.113.5/32).')
param allowedRdpSourceIp string

var vnetName = 'vnet-${namePrefix}'
var subnetName = 'snet-vm'
var nsgName = 'nsg-${namePrefix}-vm'
var pipName = 'pip-${namePrefix}-vm'

resource nsg 'Microsoft.Network/networkSecurityGroups@2024-01-01' = {
  name: nsgName
  location: location
  properties: {
    securityRules: [
      {
        name: 'Allow-RDP-From-Operator'
        properties: {
          description: 'Allow RDP only from the demo operator IP.'
          priority: 1000
          access: 'Allow'
          direction: 'Inbound'
          protocol: 'Tcp'
          sourceAddressPrefix: allowedRdpSourceIp
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '3389'
        }
      }
    ]
  }
}

resource pip 'Microsoft.Network/publicIPAddresses@2024-01-01' = {
  name: pipName
  location: location
  sku: {
    name: 'Standard'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
    publicIPAddressVersion: 'IPv4'
    idleTimeoutInMinutes: 4
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2024-01-01' = {
  name: vnetName
  location: location
  properties: {
    addressSpace: {
      addressPrefixes: [
        '10.50.0.0/16'
      ]
    }
    subnets: [
      {
        name: subnetName
        properties: {
          addressPrefix: '10.50.1.0/24'
          networkSecurityGroup: {
            id: nsg.id
          }
        }
      }
    ]
  }
}

output subnetId string = '${vnet.id}/subnets/${subnetName}'
output publicIpId string = pip.id
output publicIpAddress string = pip.properties.ipAddress
output nsgId string = nsg.id
