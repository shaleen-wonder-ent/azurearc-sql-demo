// ============================================================================
//  Windows VM – Marketplace image: SQL Server 2022 Developer on Windows
//  Server 2022 (publisher MicrosoftSQLServer / offer sql2022-ws2022 /
//  sku sqldev-gen2). SQL Engine + tools are pre-installed.
//
//  IMPORTANT for the Arc demo:
//  We deliberately do NOT create the Microsoft.SqlVirtualMachine resource,
//  so this VM stays a "plain" Windows + SQL host. We will onboard it to
//  Azure Arc as if it were on-prem, using the Connected Machine Agent.
// ============================================================================

@description('Azure region.')
param location string

@description('VM / computer name.')
param vmName string

@description('VM size.')
param vmSize string

@description('Local admin username.')
param adminUsername string

@description('Local admin password.')
@secure()
param adminPassword string

@description('Subnet resource ID.')
param subnetId string

@description('Public IP resource ID.')
param publicIpId string

var nicName = 'nic-${vmName}'
var osDiskName = 'osdisk-${vmName}'

resource nic 'Microsoft.Network/networkInterfaces@2024-01-01' = {
  name: nicName
  location: location
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Dynamic'
          subnet: {
            id: subnetId
          }
          publicIPAddress: {
            id: publicIpId
          }
        }
      }
    ]
  }
}

resource vm 'Microsoft.Compute/virtualMachines@2024-07-01' = {
  name: vmName
  location: location
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    osProfile: {
      computerName: vmName
      adminUsername: adminUsername
      adminPassword: adminPassword
      windowsConfiguration: {
        provisionVMAgent: true
        enableAutomaticUpdates: true
        patchSettings: {
          patchMode: 'AutomaticByOS'
          assessmentMode: 'ImageDefault'
        }
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'MicrosoftSQLServer'
        offer: 'sql2022-ws2022'
        sku: 'sqldev-gen2'
        version: 'latest'
      }
      osDisk: {
        name: osDiskName
        createOption: 'FromImage'
        caching: 'ReadWrite'
        managedDisk: {
          storageAccountType: 'Premium_LRS'
        }
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
        }
      ]
    }
    securityProfile: {
      securityType: 'TrustedLaunch'
      uefiSettings: {
        secureBootEnabled: true
        vTpmEnabled: true
      }
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true
      }
    }
  }
}

output vmName string = vm.name
output vmId string = vm.id
output nicId string = nic.id
