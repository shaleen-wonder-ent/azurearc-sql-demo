<#
.SYNOPSIS
  Deploys the Azure Arc-enabled Kubernetes (k3s) demo lab.

.DESCRIPTION
  Optional, additive companion to deploy.ps1. Stands up:
    rg-arcsql-demo-k8s  (a small Ubuntu 24.04 VM, VNet 10.51.0.0/16, NSG)

  Does NOT touch:
    rg-arcsql-demo-onprem  (SQL VM)
    rg-arcsql-demo-azure   (Log Analytics workspace – referenced read-only only)

  After this script finishes, follow README §3 to:
    - SSH into the VM
    - Install single-node k3s
    - (Optionally) sign in as the onboarding SPN
    - Run `az connectedk8s connect` to project the cluster to Azure Arc

.PARAMETER SubscriptionId
  Target Azure subscription ID. Defaults to the currently-selected subscription.

.PARAMETER TenantId
  Microsoft Entra tenant ID. Defaults to the tenant of the currently-selected
  subscription.

.PARAMETER Location
  Azure region. Defaults to 'centralindia'. Best kept in the same region as
  the SQL track so the shared Log Analytics workspace co-locates.

.PARAMETER AllowedSshSourceIp
  Your current public IP in CIDR notation, e.g. 203.0.113.5/32.

.PARAMETER SshPublicKeyPath
  Path to your SSH public key file (e.g. ~/.ssh/id_ed25519.pub). The contents
  are read locally and passed to Bicep as a parameter; the file itself is not
  uploaded anywhere else.

.EXAMPLE
  $myIp = "$((Invoke-RestMethod https://ifconfig.me/ip))/32"
  ./deploy-k8s.ps1 -AllowedSshSourceIp $myIp -SshPublicKeyPath "$HOME/.ssh/id_ed25519.pub"

.EXAMPLE
  ./deploy-k8s.ps1 `
    -SubscriptionId    '00000000-0000-0000-0000-000000000000' `
    -TenantId          '11111111-1111-1111-1111-111111111111' `
    -Location          'centralindia' `
    -AllowedSshSourceIp '203.0.113.5/32' `
    -SshPublicKeyPath  "$HOME/.ssh/id_ed25519.pub"
#>

[CmdletBinding()]
param(
  [string] $SubscriptionId,
  [string] $TenantId,
  [string] $Location = 'centralindia',

  [Parameter(Mandatory = $true)]
  [string] $AllowedSshSourceIp,

  [Parameter(Mandatory = $true)]
  [string] $SshPublicKeyPath,

  [string] $DeploymentName = "arcsql-demo-k8s-$(Get-Date -Format 'yyyyMMdd-HHmm')"
)

$ErrorActionPreference = 'Stop'

# --- Verify az CLI ---------------------------------------------------------
if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
  throw "Azure CLI ('az') is not installed. Install from https://aka.ms/installazurecli"
}

# --- Read SSH public key ---------------------------------------------------
if (-not (Test-Path $SshPublicKeyPath)) {
  throw "SSH public key file not found: $SshPublicKeyPath. Create one with: ssh-keygen -t ed25519"
}
$sshPublicKey = (Get-Content -Raw -Path $SshPublicKeyPath).Trim()
if ([string]::IsNullOrWhiteSpace($sshPublicKey) -or $sshPublicKey -notmatch '^(ssh-(ed25519|rsa)|ecdsa-sha2-)') {
  throw "File at $SshPublicKeyPath does not look like an SSH public key (expected to start with 'ssh-ed25519', 'ssh-rsa', or 'ecdsa-sha2-')."
}

# --- Resolve / select subscription ----------------------------------------
$account = az account show --output json 2>$null | ConvertFrom-Json
if (-not $account) {
  Write-Host "Signing in to Azure ..." -ForegroundColor Cyan
  if ($TenantId) { az login --tenant $TenantId --output none } else { az login --output none }
  $account = az account show --output json | ConvertFrom-Json
}
if (-not $SubscriptionId) { $SubscriptionId = $account.id }
if (-not $TenantId)       { $TenantId       = $account.tenantId }
if ($account.tenantId -ne $TenantId) {
  Write-Host "Switching to tenant $TenantId ..." -ForegroundColor Cyan
  az login --tenant $TenantId --output none
}
Write-Host "Setting subscription $SubscriptionId ..." -ForegroundColor Cyan
az account set --subscription $SubscriptionId

# --- Register required resource providers ---------------------------------
# Compute/Network are typically already registered from the SQL track; listing
# them here keeps deploy-k8s.ps1 self-contained (re-registration is idempotent).
$providers = @(
  'Microsoft.Compute',
  'Microsoft.Network',
  'Microsoft.Kubernetes',              # Arc-enabled Kubernetes (connectedClusters)
  'Microsoft.KubernetesConfiguration', # Arc cluster extensions (Flux, monitoring, ...)
  'Microsoft.ExtendedLocation'         # Custom locations used by some Arc extensions
)
foreach ($p in $providers) {
  Write-Host "Registering provider $p ..." -ForegroundColor Cyan
  az provider register --namespace $p --wait --only-show-errors | Out-Null
}

# --- Resolve template path -------------------------------------------------
$templatePath = Join-Path $PSScriptRoot 'infra/k8s.bicep'
if (-not (Test-Path $templatePath)) {
  throw "Bicep template not found at $templatePath"
}

# --- Detect whether the SQL track's shared workspace exists ---------------
# If rg-arcsql-demo-azure (created by main.bicep) is present, opt in to the
# read-only workspace reference so its resource ID is emitted as an output.
# If not, run standalone — the K8s track has no hard dependency on the SQL track.
$mgmtRg = 'rg-arcsql-demo-azure'
$shareWorkspace = $false
if ((az group exists --name $mgmtRg) -eq 'true') {
  $shareWorkspace = $true
  Write-Host "Detected SQL-track RG '$mgmtRg' — will reference its Log Analytics workspace as a read-only output." -ForegroundColor Cyan
} else {
  Write-Host "SQL-track RG '$mgmtRg' not found — deploying K8s track standalone (no workspace share)." -ForegroundColor Cyan
}

# --- Deploy ---------------------------------------------------------------
Write-Host "`nStarting deployment '$DeploymentName' to $Location ..." -ForegroundColor Green

az deployment sub create `
  --name $DeploymentName `
  --location $Location `
  --template-file $templatePath `
  --parameters `
      location=$Location `
      allowedSshSourceIp=$AllowedSshSourceIp `
      sshPublicKey="$sshPublicKey" `
      shareWorkspace=$shareWorkspace `
  --output table

if ($LASTEXITCODE -ne 0) {
  throw "Deployment failed (exit code $LASTEXITCODE)."
}

# --- Show outputs ---------------------------------------------------------
Write-Host "`nDeployment complete. Outputs:" -ForegroundColor Green
az deployment sub show `
  --name $DeploymentName `
  --query properties.outputs `
  --output jsonc

Write-Host "`nNext: follow README section 4 ('Optional: Arc-enabled Kubernetes track') to" -ForegroundColor Yellow
Write-Host "  4b) SSH in and install k3s" -ForegroundColor Yellow
Write-Host "  4c) Install azure-cli on the VM" -ForegroundColor Yellow
Write-Host "  4d) Run 'az connectedk8s connect' from the VM" -ForegroundColor Yellow
Write-Host "  4e) Verify from your laptop" -ForegroundColor Yellow
