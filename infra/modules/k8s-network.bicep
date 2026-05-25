// ============================================================================
//  Network for the K8s VM – VNet (10.51.0.0/16), single subnet, NSG, Public IP.
//  SSH is restricted to the operator's source IP. Address space deliberately
//  does NOT overlap the SQL VM VNet (10.50.0.0/16) so the two demos coexist.
// ============================================================================

@description('Azure region.')
param location string

@description('Naming prefix.')
param namePrefix string

@description('Source IP/CIDR allowed to SSH (e.g. 203.0.113.5/32).')
param allowedSshSourceIp string

var vnetName = 'vnet-${namePrefix}-k8s'
var subnetName = 'snet-k8s'
var nsgName = 'nsg-${namePrefix}-k8s'
var pipName = 'pip-${namePrefix}-k8s'

resource nsg 'Microsoft.Network/networkSecurityGroups@2024-01-01' = {
  name: nsgName
  location: location
  properties: {
    securityRules: [
      {
        name: 'Allow-SSH-From-Operator'
        properties: {
          description: 'Allow SSH only from the demo operator IP.'
          priority: 1000
          access: 'Allow'
          direction: 'Inbound'
          protocol: 'Tcp'
          sourceAddressPrefix: allowedSshSourceIp
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '22'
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
        '10.51.0.0/16'
      ]
    }
    subnets: [
      {
        name: subnetName
        properties: {
          addressPrefix: '10.51.1.0/24'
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
