// ============================================================================
//  Read-only lookup of the shared Log Analytics workspace created by
//  main.bicep. Used only to surface its resource ID as an output for the
//  README's Container Insights step. The `existing` keyword guarantees no
//  property of the workspace is altered by the K8s deployment.
// ============================================================================

@description('Existing Log Analytics workspace name.')
param workspaceName string

resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' existing = {
  name: workspaceName
}

output workspaceResourceId string = workspace.id
