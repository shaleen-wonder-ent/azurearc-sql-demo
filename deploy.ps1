<#
.SYNOPSIS
  Deploys the Azure Arc-enabled SQL Server demo lab.

.DESCRIPTION
  - Selects the target subscription (signs you in if needed).
  - Registers the resource providers required for Arc + SQL Arc onboarding.
  - Accepts the marketplace terms for the SQL Server 2022 Developer image.
  - Runs a subscription-scope Bicep deployment that creates two RGs:
      rg-arcsql-demo-onprem  (VM, vnet, NSG, public IP)
      rg-arcsql-demo-azure   (Log Analytics workspace, future Arc projection)

.PARAMETER SubscriptionId
  Target Azure subscription ID. Defaults to the currently-selected subscription
  if not provided.

.PARAMETER TenantId
  Microsoft Entra tenant ID. Defaults to the tenant of the currently-selected
  subscription if not provided.

.PARAMETER Location
  Azure region. Defaults to 'centralindia'.

.PARAMETER AllowedRdpSourceIp
  Your current public IP in CIDR notation, e.g. 203.0.113.5/32.
  Find yours by running: (Invoke-RestMethod https://ifconfig.me/ip) + '/32'

.PARAMETER AdminPassword
  Local administrator password for the Windows VM (SecureString).
  Min 12 chars, must contain 3 of: upper / lower / digit / symbol.

.EXAMPLE
  $pwd = Read-Host -AsSecureString "VM admin password"
  ./deploy.ps1 -AllowedRdpSourceIp '203.0.113.5/32' -AdminPassword $pwd

.EXAMPLE
  $pwd = Read-Host -AsSecureString "VM admin password"
  ./deploy.ps1 `
    -SubscriptionId '00000000-0000-0000-0000-000000000000' `
    -TenantId       '11111111-1111-1111-1111-111111111111' `
    -Location       'eastus' `
    -AllowedRdpSourceIp '203.0.113.5/32' `
    -AdminPassword $pwd
#>

[CmdletBinding()]
param(
  [string] $SubscriptionId,
  [string] $TenantId,
  [string] $Location = 'centralindia',

  [Parameter(Mandatory = $true)]
  [string] $AllowedRdpSourceIp,

  [Parameter(Mandatory = $true)]
  [SecureString] $AdminPassword,

  [string] $DeploymentName = "arcsql-demo-$(Get-Date -Format 'yyyyMMdd-HHmm')"
)

$ErrorActionPreference = 'Stop'

# --- Verify az CLI ---------------------------------------------------------
if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
  throw "Azure CLI ('az') is not installed. Install from https://aka.ms/installazurecli"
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
$providers = @(
  'Microsoft.Compute',
  'Microsoft.Network',
  'Microsoft.OperationalInsights',
  'Microsoft.HybridCompute',          # Arc-enabled servers
  'Microsoft.HybridConnectivity',     # SSH/RDP via Arc, endpoints
  'Microsoft.GuestConfiguration',     # Arc machine policy / config
  'Microsoft.AzureArcData'            # Arc-enabled SQL Server
)
foreach ($p in $providers) {
  Write-Host "Registering provider $p ..." -ForegroundColor Cyan
  az provider register --namespace $p --wait --only-show-errors | Out-Null
}

# --- Accept marketplace terms (idempotent) --------------------------------
$urn = 'MicrosoftSQLServer:sql2022-ws2022:sqldev-gen2:latest'
Write-Host "Accepting marketplace terms for $urn ..." -ForegroundColor Cyan
az vm image terms accept --urn $urn --only-show-errors | Out-Null

# --- Resolve template path -------------------------------------------------
$templatePath = Join-Path $PSScriptRoot 'infra/main.bicep'
if (-not (Test-Path $templatePath)) {
  throw "Bicep template not found at $templatePath"
}

# --- Convert SecureString to plaintext for inline parameter passing -------
$bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($AdminPassword)
try {
  $plainPwd = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
}
finally {
  [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
}

# --- Deploy ---------------------------------------------------------------
Write-Host "`nStarting deployment '$DeploymentName' to $Location ..." -ForegroundColor Green

az deployment sub create `
  --name $DeploymentName `
  --location $Location `
  --template-file $templatePath `
  --parameters `
      location=$Location `
      allowedRdpSourceIp=$AllowedRdpSourceIp `
      adminPassword=$plainPwd `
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
