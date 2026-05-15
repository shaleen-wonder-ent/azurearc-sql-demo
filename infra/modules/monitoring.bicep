// ============================================================================
//  Log Analytics workspace – consumed later by Defender for SQL,
//  Arc SQL Best Practices Assessment, and VM Insights.
// ============================================================================

@description('Azure region.')
param location string

@description('Workspace name. Must be globally unique within the resource group.')
param workspaceName string

@description('Retention in days (30-730). 30 keeps demo cost minimal.')
@minValue(30)
@maxValue(730)
param retentionInDays int = 30

resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: workspaceName
  location: location
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: retentionInDays
    features: {
      enableLogAccessUsingOnlyResourcePermissions: true
    }
    publicNetworkAccessForIngestion: 'Enabled'
    publicNetworkAccessForQuery: 'Enabled'
  }
}

output workspaceResourceId string = workspace.id
output workspaceCustomerId string = workspace.properties.customerId
output workspaceName string = workspace.name
