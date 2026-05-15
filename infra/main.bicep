// ============================================================================
//  Azure Arc-enabled SQL Server – Lab provisioning
//  Scope: subscription (creates two resource groups + child resources)
//
//  Resource groups created (default names, override via namePrefix):
//    rg-arcsql-demo-onprem  -> simulated "on-prem" SQL host (VM + network)
//    rg-arcsql-demo-azure   -> Azure-side management (Log Analytics)
//                               Arc resources will project here at onboarding time.
// ============================================================================
targetScope = 'subscription'

// ---------- Parameters ------------------------------------------------------

@description('Azure region for all resources.')
param location string = 'centralindia'

@description('Naming prefix used for all resources.')
param namePrefix string = 'arcsql-demo'

@description('Resource group that simulates the on-prem environment.')
param onPremRgName string = 'rg-${namePrefix}-onprem'

@description('Resource group for Azure-side management resources (Log Analytics, Arc projections).')
param mgmtRgName string = 'rg-${namePrefix}-azure'

@description('Local administrator username for the Windows VM.')
param adminUsername string = 'sqladmin'

@description('Local administrator password for the Windows VM. Must be 12-72 chars, 3 of {upper, lower, digit, symbol}.')
@secure()
@minLength(12)
param adminPassword string

@description('Source IP/CIDR allowed to RDP into the VM (e.g. 203.0.113.5/32). Find yours at https://ifconfig.me')
param allowedRdpSourceIp string

@description('Azure VM size.')
param vmSize string = 'Standard_D4s_v5'

@description('VM name (also Windows computer name). Max 15 chars.')
@maxLength(15)
param vmName string = 'arcsqldemo01'

// ---------- Resource groups -------------------------------------------------

resource onPremRg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: onPremRgName
  location: location
  tags: {
    workload: 'Arc-SQL-Demo'
    role: 'simulated-onprem'
  }
}

resource mgmtRg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: mgmtRgName
  location: location
  tags: {
    workload: 'Arc-SQL-Demo'
    role: 'azure-management'
  }
}

// ---------- Modules ---------------------------------------------------------

module monitoring 'modules/monitoring.bicep' = {
  scope: mgmtRg
  name: 'monitoring-deploy'
  params: {
    location: location
    workspaceName: 'log-${namePrefix}'
  }
}

module network 'modules/network.bicep' = {
  scope: onPremRg
  name: 'network-deploy'
  params: {
    location: location
    namePrefix: namePrefix
    allowedRdpSourceIp: allowedRdpSourceIp
  }
}

module vm 'modules/vm.bicep' = {
  scope: onPremRg
  name: 'vm-deploy'
  params: {
    location: location
    vmName: vmName
    vmSize: vmSize
    adminUsername: adminUsername
    adminPassword: adminPassword
    subnetId: network.outputs.subnetId
    publicIpId: network.outputs.publicIpId
  }
}

// ---------- Outputs ---------------------------------------------------------

output onPremResourceGroup string = onPremRg.name
output azureManagementResourceGroup string = mgmtRg.name
output vmName string = vm.outputs.vmName
output vmPublicIp string = network.outputs.publicIpAddress
output rdpHint string = 'mstsc /v:${network.outputs.publicIpAddress}'
output logAnalyticsWorkspaceResourceId string = monitoring.outputs.workspaceResourceId
output logAnalyticsWorkspaceCustomerId string = monitoring.outputs.workspaceCustomerId
