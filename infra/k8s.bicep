// ============================================================================
//  Azure Arc-enabled Kubernetes – Lab provisioning (additive track)
//  Scope: subscription. Creates a NEW resource group containing a small
//  Ubuntu VM that will host a single-node k3s cluster, which is then
//  onboarded to Azure Arc per README §3.
//
//  This template does NOT touch the SQL track:
//    - Different RG (rg-arcsql-demo-k8s)
//    - Different VNet (10.51.0.0/16) — no peering, no overlap with 10.50.x
//    - References the shared Log Analytics workspace as read-only (`existing`)
//      so Container Insights can later send data to the same workspace
//      without mutating it.
// ============================================================================
targetScope = 'subscription'

// ---------- Parameters ------------------------------------------------------

@description('Azure region for all resources.')
param location string = 'centralindia'

@description('Naming prefix used for all resources. Keep aligned with the SQL track for a consistent demo.')
param namePrefix string = 'arcsql-demo'

@description('Resource group for the K8s VM and its network. Created by this template.')
param k8sRgName string = 'rg-${namePrefix}-k8s'

@description('Resource group that already holds the shared Log Analytics workspace (created by main.bicep).')
param mgmtRgName string = 'rg-${namePrefix}-azure'

@description('Existing Log Analytics workspace name (created by main.bicep).')
param workspaceName string = 'log-${namePrefix}'

@description('Local administrator username for the Ubuntu VM.')
param adminUsername string = 'k8sadmin'

@description('SSH public key contents (e.g. contents of ~/.ssh/id_ed25519.pub).')
param sshPublicKey string

@description('Source IP/CIDR allowed to SSH into the VM (e.g. 203.0.113.5/32).')
param allowedSshSourceIp string

@description('Azure VM size for the K8s host. B2s is plenty for a single-node k3s.')
param vmSize string = 'Standard_B2s'

@description('Ubuntu VM name / hostname. Aligns with the SQL VM naming convention.')
param vmName string = 'arck8sdemo01'

@description('If true, look up the shared Log Analytics workspace from the SQL track (read-only) and emit its resource ID as an output. Set false when the SQL track is not deployed.')
param shareWorkspace bool = false

// ---------- Resource group --------------------------------------------------

resource k8sRg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: k8sRgName
  location: location
  tags: {
    workload: 'Arc-K8s-Demo'
    role: 'simulated-onprem-k8s'
  }
}

// ---------- Shared workspace (read-only reference, opt-in) ------------------
// Read-only `existing` lookup – proves the K8s deploy can't mutate the
// workspace created by main.bicep. Surfaced as an output for the README.
// Gated on `shareWorkspace` so this template runs standalone when the SQL
// track has not been deployed.

resource sharedMgmtRg 'Microsoft.Resources/resourceGroups@2024-03-01' existing = if (shareWorkspace) {
  name: mgmtRgName
}

module workspaceLookup 'modules/k8s-workspace-lookup.bicep' = if (shareWorkspace) {
  scope: sharedMgmtRg
  name: 'k8s-workspace-lookup'
  params: {
    workspaceName: workspaceName
  }
}

// ---------- Modules ---------------------------------------------------------

module network 'modules/k8s-network.bicep' = {
  scope: k8sRg
  name: 'k8s-network-deploy'
  params: {
    location: location
    namePrefix: namePrefix
    allowedSshSourceIp: allowedSshSourceIp
  }
}

module vm 'modules/k8s-vm.bicep' = {
  scope: k8sRg
  name: 'k8s-vm-deploy'
  params: {
    location: location
    vmName: vmName
    vmSize: vmSize
    adminUsername: adminUsername
    sshPublicKey: sshPublicKey
    subnetId: network.outputs.subnetId
    publicIpId: network.outputs.publicIpId
  }
}

// ---------- Outputs ---------------------------------------------------------

output k8sResourceGroup string = k8sRg.name
output vmName string = vm.outputs.vmName
output vmPublicIp string = network.outputs.publicIpAddress
output sshHint string = 'ssh ${adminUsername}@${network.outputs.publicIpAddress}'
output sharedWorkspaceResourceId string = shareWorkspace ? workspaceLookup!.outputs.workspaceResourceId : ''
