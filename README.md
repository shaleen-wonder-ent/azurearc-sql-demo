# Azure Arc-enabled SQL Server demo lab

This repo provisions everything needed to demo **Azure Arc-enabled SQL Server**.
It builds an "on-prem-simulating" Windows Server 2022 VM with **SQL Server
2022 Developer** pre-installed, plus an Azure-side Log Analytics workspace that
will be used by Defender for SQL and the Arc Best Practices Assessment.

## What gets deployed

| Resource | Resource group | Notes |
|---|---|---|
| Windows Server 2022 + SQL Server 2022 Developer VM (`Standard_D4s_v5`, Trusted Launch, Premium SSD) | `rg-arcsql-demo-onprem` | Marketplace image `MicrosoftSQLServer/sql2022-ws2022/sqldev-gen2`. SQL Engine + tools pre-installed. |
| VNet `10.50.0.0/16` + subnet `10.50.1.0/24` | `rg-arcsql-demo-onprem` |  |
| NSG (RDP 3389 allowed only from your IP) | `rg-arcsql-demo-onprem` |  |
| Standard Static Public IP | `rg-arcsql-demo-onprem` |  |
| Log Analytics workspace `log-arcsql-demo` (PerGB2018, 30-day retention) | `rg-arcsql-demo-azure` | Used later by Defender for SQL / BPA. |

Default region: **Central India** (override with `-Location`). Resource names
are derived from `namePrefix` (default `arcsql-demo`) — change it in
`infra/main.parameters.json` or pass on the command line if you want a
different prefix.

> **Why a marketplace SQL VM (and not Custom Script Extension)?**
> The marketplace image already contains SQL Engine + SSMS, fully patched. We
> deliberately do **not** create the `Microsoft.SqlVirtualMachine` resource, so
> the VM stays a plain Windows + SQL host — exactly what we need to onboard it
> to Arc as if it were on-prem.

## Repo layout

```
.
├── deploy.ps1                       Helper for the SQL track (Step 1–2)
├── deploy-k8s.ps1                   Helper for the optional K8s track (Step 4)
└── infra/
    ├── main.bicep                   SQL track entry point (sub-scope, creates RGs)
    ├── main.parameters.json         Sample parameters for main.bicep (do not commit secrets)
    ├── k8s.bicep                    K8s track entry point (sub-scope, creates rg-arcsql-demo-k8s)
    ├── k8s.parameters.json          Sample parameters for k8s.bicep
    └── modules/
        ├── monitoring.bicep         Log Analytics workspace (shared by both tracks)
        ├── network.bicep            SQL VNet (10.50.0.0/16), NSG (RDP), Public IP
        ├── vm.bicep                 Windows Server 2022 + SQL Server 2022 Developer
        ├── k8s-network.bicep        K8s VNet (10.51.0.0/16), NSG (SSH), Public IP
        ├── k8s-vm.bicep             Ubuntu 24.04 LTS (Standard_B2s) for single-node k3s
        └── k8s-workspace-lookup.bicep  Read-only reference to log-arcsql-demo
```

> The K8s files are **fully additive**. Skipping `deploy-k8s.ps1` leaves the SQL
> track behaviour byte-identical. The K8s track uses its own RG
> (`rg-arcsql-demo-k8s`) and its own non-overlapping VNet, and only **reads**
> the shared Log Analytics workspace via Bicep's `existing` keyword.

## Prerequisites

- Azure CLI ≥ 2.55 (`az version`)
- Bicep CLI ≥ 0.27 (bundled with recent `az`; `az bicep upgrade` to be safe)
- PowerShell 7+ recommended (Windows PowerShell 5.1 also works)
- Owner or Contributor on the subscription
- Your current public IP (`(Invoke-RestMethod https://ifconfig.me/ip) + '/32'`)

## Deploy

```powershell
# From the repo root
$pwd  = Read-Host -AsSecureString "VM admin password (12+ chars, mix of cases/digits/symbols)"
$myIp = "$((Invoke-RestMethod https://ifconfig.me/ip))/32"

# Uses your currently-selected `az` subscription.
./deploy.ps1 -AllowedRdpSourceIp $myIp -AdminPassword $pwd

# Or pin a specific subscription / tenant / region:
./deploy.ps1 `
  -SubscriptionId    '<your-subscription-id>' `
  -TenantId          '<your-tenant-id>' `
  -Location          'centralindia' `
  -AllowedRdpSourceIp $myIp `
  -AdminPassword     $pwd
```

The script will:
1. Sign you in if needed and select the target subscription.
2. Register the resource providers (`Microsoft.HybridCompute`, `Microsoft.HybridConnectivity`, `Microsoft.GuestConfiguration`, `Microsoft.AzureArcData`, plus Compute / Network / OperationalInsights).
3. Accept the SQL Server 2022 marketplace terms (idempotent).
4. Run a subscription-scope Bicep deployment.
5. Print outputs (RG names, VM public IP, RDP hint, workspace IDs).

Provisioning takes ~8–12 minutes.

## Manual deploy (without the helper script)

```powershell
az login --tenant <your-tenant-id>
az account set --subscription <your-subscription-id>
az vm image terms accept --urn MicrosoftSQLServer:sql2022-ws2022:sqldev-gen2:latest

az deployment sub create `
  --name arcsql-demo-lab `
  --location centralindia `
  --template-file infra/main.bicep `
  --parameters `
      location=centralindia `
      allowedRdpSourceIp='YOUR.PUBLIC.IP.ADDR/32' `
      adminPassword='YourStrongP@ssw0rd!'
```

## After deployment – Arc onboarding (Step 2)

The lab simulates an on-prem server using an Azure VM, so onboarding takes a
couple of small workarounds. Walk through these in order.

### 2a. Generate the onboarding script (in the Azure Portal)

1. Portal → search **Azure Arc** → **Infrastructure → Machines**.
2. **+ Add** → **Add a single server** → **Generate script**.
3. Resource details:
   - Subscription: the one you deployed into
   - Resource group: **`rg-arcsql-demo-azure`**
   - Region: **Central India** (or your chosen region)
   - Operating system: **Windows**
   - Connectivity method: **Public endpoint**
4. Skip tags → **Download** the script (`OnboardingScript.ps1`).

### 2b. Run the script on the VM

1. RDP into the VM:
   ```powershell
   mstsc /v:<vmPublicIp>          # Public IP printed by the Bicep deployment
   ```
2. Copy `OnboardingScript.ps1` to the VM (e.g. `C:\Script\`).
3. Open **PowerShell as Administrator** on the VM.
4. **Set the test override** — required because the agent refuses to run on an
   Azure VM unless you opt in:
   ```powershell
   [Environment]::SetEnvironmentVariable("MSFT_ARC_TEST", "true", "Machine")
   $env:MSFT_ARC_TEST = "true"
   ```
   > `MSFT_ARC_TEST` is the documented testing override. See
   > `https://aka.ms/azcmagent-testwarning`. **Never use this on a real Azure VM
   > workload** — Arc is for non-Azure machines only.
5. Run the script:
   ```powershell
   cd C:\Script
   ./OnboardingScript.ps1
   ```

### 2c. If interactive sign-in is blocked by Conditional Access (`AADSTS530033`)

Many enterprise tenants require the device requesting the token to be
Intune-compliant. The lab VM is not enrolled, so device-code sign-in will fail
with **`AADSTS530033`** ("device requesting access to be managed").

**Workaround: onboard with a service principal** (machine-to-machine auth, not
subject to user-device CA policies).

From your laptop:

```powershell
$sub    = '<your-subscription-id>'
$tenant = '<your-tenant-id>'
$rg     = 'rg-arcsql-demo-azure'
$scope  = "/subscriptions/$sub/resourceGroups/$rg"

# Some tenants cap credential lifetime; use 7 days to be safe.
$endDate = (Get-Date).AddDays(7).ToString("yyyy-MM-ddTHH:mm:ssZ")

# Create app + SP
az ad app create --display-name "sp-arcsql-demo-onboard" -o none
$appId = az ad app list --display-name "sp-arcsql-demo-onboard" --query "[0].appId" -o tsv
az ad sp create --id $appId -o none

# Grant Arc onboarding roles, scoped to the management RG only
az role assignment create --assignee $appId --role "Azure Connected Machine Onboarding"            --scope $scope -o none
az role assignment create --assignee $appId --role "Azure Connected Machine Resource Administrator" --scope $scope -o none

# Generate a 7-day client secret
$cred = az ad app credential reset --id $appId --end-date $endDate --display-name "demo-7d" -o json | ConvertFrom-Json

Write-Host "appId : $($cred.appId)"
Write-Host "secret: $($cred.password)"   # copy these for step 2d — do NOT commit
```

### 2d. Connect with the SPN (on the VM, elevated PowerShell)

Cancel the device-code wait with **Ctrl+C** if it's still running, then:

```powershell
& 'C:\Program Files\AzureConnectedMachineAgent\azcmagent.exe' connect `
  --service-principal-id     <appId-from-2c> `
  --service-principal-secret '<secret-from-2c>' `
  --tenant-id                <your-tenant-id> `
  --subscription-id          <your-subscription-id> `
  --resource-group           rg-arcsql-demo-azure `
  --location                 centralindia `
  --resource-name            arcsqldemo01 `
  --cloud                    AzureCloud
```

You should see `Successfully Onboarded Resource to Azure` (or, if a previous
attempt got partway, `Resource is already onboarded` — both are good).

### 2e. Verify (from your laptop)

```powershell
# Arc machine
az connectedmachine show -g rg-arcsql-demo-azure -n arcsqldemo01 `
  --query "{name:name, status:properties.status, agentVersion:properties.agentVersion}" -o table

# Auto-installed extensions (expect: WindowsAgent.SqlServer, MicrosoftDefenderForSQL, AzureMonitorWindowsAgent)
az connectedmachine extension list -g rg-arcsql-demo-azure --machine-name arcsqldemo01 `
  --query "[].{name:name, state:properties.provisioningState}" -o table

# Arc-projected SQL Server instances (Engine + SSAS + SSIS) and discovered DBs
az resource list --resource-type "Microsoft.AzureArcData/SqlServerInstances"            -o table
az resource list --resource-type "Microsoft.AzureArcData/SqlServerInstances/databases"  -o table
```

> **Heads-up — portal directory**: refreshing some Arc blades can switch your
> portal session to a different tenant. If `Azure Arc → Machines` or
> `SQL servers` shows "no resources", check the **directory selector
> (top-right)** and make sure you're in the same tenant you deployed into.

---

## Step 3 — Demo flow

Once Step 2 verifies cleanly, this is a recommended ~15-minute storyline you
can walk through with stakeholders.

### Quick portal deep links

Replace `<tenant-id>` and `<subscription-id>` with your values.

- **Resource group**: `https://portal.azure.com/#@<tenant-id>/resource/subscriptions/<subscription-id>/resourceGroups/rg-arcsql-demo-azure/overview`
- **Arc machine `arcsqldemo01`**: `https://portal.azure.com/#@<tenant-id>/resource/subscriptions/<subscription-id>/resourceGroups/rg-arcsql-demo-azure/providers/Microsoft.HybridCompute/machines/arcsqldemo01/overview`
- **Arc-enabled SQL instance `arcsqldemo01`**: `https://portal.azure.com/#@<tenant-id>/resource/subscriptions/<subscription-id>/resourceGroups/rg-arcsql-demo-azure/providers/Microsoft.AzureArcData/SqlServerInstances/arcsqldemo01/overview`

### Suggested narrative

1. **Show the Arc-enabled SQL Server list** — `Azure Arc → SQL servers`. Three
   Arc resources appear: Engine (`arcsqldemo01`), SSAS, SSIS. *Talking point:
   "This SQL is not Azure SQL PaaS — it's a regular SQL Server. Arc projected
   it as a first-class Azure resource without moving the data."*
2. **Drill into `arcsqldemo01` (Engine)** → Overview, then **Databases** in the
   left nav. The four system DBs (`master / model / msdb / tempdb`) are now
   Azure children. *Talking point: "Inventory, RBAC, tags, policy — all the
   Azure-isms apply to off-Azure SQL."*
3. **Best Practices Assessment** — left nav → **Best practices assessment** →
   Configure with workspace `log-arcsql-demo` → run on demand. *Talking point:
   "Microsoft's own best-practices ruleset, results streamed to Log Analytics,
   no agents to manage."*
4. **Microsoft Defender for SQL** — left nav → **Defender for Cloud**. Enable
   the **Databases** plan at the subscription level (free 30-day trial; ~$15
   per server per month after). *Talking point: "Vulnerability assessment +
   threat detection on on-prem SQL, billed through Azure."*
5. **Migration Dashboard** — go back to `Azure Arc → SQL servers → Migration
   Dashboard`. Show the readiness assessment to Azure SQL Managed Instance /
   Azure SQL DB. *Talking point: "Arc isn't the destination — it's the on-ramp
   to PaaS when you're ready."*
6. **(Optional wow) Microsoft Entra authentication** — left nav → **Microsoft
   Entra ID**. SQL 2022 lets you sign in to on-prem SQL with Entra identities.
7. **(Optional) Automated backups** — left nav → **Backups**. One-click backup
   to Azure Blob, no T-SQL.
8. **(Optional) License & PAYG** — left nav → **License type**. Switch to
   pay-as-you-go vCore billing through Azure.

### Want a richer DB story?

System DBs alone are dry. To add a real database:

- RDP into the VM → SSMS → connect to `(local)`.
- Restore **AdventureWorks2022** sample DB or run a small `CREATE DATABASE
  ArcDemoDb;` script.
- Within ~10 min the new DB appears under **Databases** in the Arc SQL blade —
  great moment to show that on-prem changes flow into Azure automatically.

---

## Step 4 — Optional: Arc-enabled Kubernetes track

This is an **additive** track. It stands up a small Ubuntu VM, installs
single-node **k3s** on it, and projects that cluster into Azure as a
`Microsoft.Kubernetes/connectedClusters` resource — the Kubernetes counterpart
of what Step 2 did for SQL Server. It uses a separate resource group
(`rg-arcsql-demo-k8s`) and a non-overlapping VNet (`10.51.0.0/16`), so nothing
about the SQL track (Steps 1–3) is touched.

> **AKS clarification**: a managed AKS cluster doesn't *need* Arc — it's
> already an Azure resource. This track uses **k3s on a VM** to simulate
> "on-prem Kubernetes" so the demo mirrors the SQL story (something
> off-Azure, projected into Azure via Arc).

### What gets deployed

| Resource | Resource group | Notes |
|---|---|---|
| Ubuntu 24.04 LTS VM (`Standard_B2s`, Trusted Launch, StandardSSD) | `rg-arcsql-demo-k8s` | Marketplace image `Canonical/ubuntu-24_04-lts/server`. |
| VNet `10.51.0.0/16` + subnet `10.51.1.0/24` | `rg-arcsql-demo-k8s` | Non-overlapping with the SQL VNet. |
| NSG (SSH 22 allowed only from your IP) | `rg-arcsql-demo-k8s` | |
| Standard Static Public IP | `rg-arcsql-demo-k8s` | |

Reused from Step 1: the Log Analytics workspace `log-arcsql-demo` (read-only
reference; consumed later by Container Insights if you enable it).

### 4a. Deploy the K8s VM infra

You need an SSH key pair on your laptop. If you don't already have one:

```powershell
ssh-keygen -t ed25519 -f $HOME/.ssh/id_ed25519 -C "arck8s-demo"
```

Then deploy:

```powershell
$myIp = "$((Invoke-RestMethod https://ifconfig.me/ip))/32"

./deploy-k8s.ps1 `
  -AllowedSshSourceIp $myIp `
  -SshPublicKeyPath   "$HOME/.ssh/id_ed25519.pub"
```

> **On Microsoft corpnet?** Pass `-AllowedSshSourceIp CorpNetPublic` instead
> of a single IP. Microsoft's egress uses a multi-IP SNAT pool, so the address
> `ifconfig.me` returns may not match the one Azure actually sees — the
> built-in `CorpNetPublic` NSG service tag covers all corpnet egress.

The script will:
1. Sign you in if needed and select the target subscription.
2. Register `Microsoft.Kubernetes`, `Microsoft.KubernetesConfiguration`, and
   `Microsoft.ExtendedLocation`.
3. Run a sub-scope Bicep deployment that creates the new RG, VNet, NSG, and
   Ubuntu VM (~2–3 minutes).
4. Print outputs (RG name, VM public IP, SSH hint, shared workspace ID).

### 4b. SSH in and install single-node k3s

```powershell
ssh k8sadmin@<vmPublicIp>          # public IP from the deployment output
```

On the VM:

```bash
# One-line k3s install (single node, default settings ~30 seconds)
curl -sfL https://get.k3s.io | sh -

# Make the kubeconfig readable by your user (k3s writes it 600 by default)
sudo chmod 644 /etc/rancher/k3s/k3s.yaml
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

# Sanity check
kubectl get nodes
kubectl get pods -A
```

You should see one `Ready` node and the standard k3s system pods running.

### 4c. Install Azure CLI on the VM (for the Arc onboard call)

```bash
curl -sL https://aka.ms/InstallAzureCLIDeb | sudo bash
az extension add --name connectedk8s --upgrade
```

### 4d. Onboard the cluster to Azure Arc

Sign in to Azure from the VM. Same Conditional Access caveat as Step 2c
applies — if interactive sign-in is blocked by `AADSTS530033`, use a service
principal (see the snippet below).

**Option A — interactive (works in most tenants):**

```bash
az login --use-device-code --tenant <your-tenant-id>
az account set --subscription <your-subscription-id>
```

**Option B — service principal (if Conditional Access blocks Option A):**

From your laptop, create an SPN scoped to the K8s RG:

```powershell
$sub    = '<your-subscription-id>'
$tenant = '<your-tenant-id>'
$rg     = 'rg-arcsql-demo-k8s'
$scope  = "/subscriptions/$sub/resourceGroups/$rg"
$endDate = (Get-Date).AddDays(7).ToString("yyyy-MM-ddTHH:mm:ssZ")

az ad app create --display-name "sp-arcsql-demo-k8s-onboard" -o none
$appId = az ad app list --display-name "sp-arcsql-demo-k8s-onboard" --query "[0].appId" -o tsv
az ad sp create --id $appId -o none

az role assignment create --assignee $appId `
  --role "Kubernetes Cluster - Azure Arc Onboarding" `
  --scope $scope -o none

$cred = az ad app credential reset --id $appId --end-date $endDate --display-name "demo-7d" -o json | ConvertFrom-Json
Write-Host "appId : $($cred.appId)"
Write-Host "secret: $($cred.password)"   # copy for the VM — do NOT commit
```

Then on the VM:

```bash
az login --service-principal `
  --username <appId-from-above> `
  --password '<secret-from-above>' `
  --tenant   <your-tenant-id>
az account set --subscription <your-subscription-id>
```

Now connect (works for either Option A or B):

```bash
az connectedk8s connect \
  --resource-group rg-arcsql-demo-k8s \
  --name           arck8sdemo01 \
  --location       centralindia
```

`az` packages your local kubeconfig, deploys the Arc agent Helm chart into the
`azure-arc` namespace inside the cluster, and projects the cluster as a
`Microsoft.Kubernetes/connectedClusters` resource. Takes ~3–5 minutes.

### 4e. Verify (from your laptop)

```powershell
# The Arc-connected cluster
az connectedk8s show -g rg-arcsql-demo-k8s -n arck8sdemo01 `
  --query "{name:name, status:connectivityStatus, agentVersion:agentVersion, distribution:distribution}" -o table

# Arc agent pods inside the cluster (run on the VM)
# kubectl get pods -n azure-arc

# All Arc-connected clusters in the subscription
az resource list --resource-type "Microsoft.Kubernetes/connectedClusters" -o table
```

In the portal: **Azure Arc → Infrastructure → Kubernetes clusters** — you'll
see `arck8sdemo01` listed alongside `arcsqldemo01` under the **Machines** tab.

### 4f. (Optional) Add Container Insights pointing at the shared workspace

```powershell
$wsId = az monitor log-analytics workspace show `
  -g rg-arcsql-demo-azure -n log-arcsql-demo --query id -o tsv

az k8s-extension create `
  --cluster-name arck8sdemo01 `
  --cluster-type connectedClusters `
  -g rg-arcsql-demo-k8s `
  --name azuremonitor-containers `
  --extension-type Microsoft.AzureMonitor.Containers `
  --configuration-settings logAnalyticsWorkspaceResourceID=$wsId
```

This is where the shared workspace pays off — SQL telemetry (Step 3) and
container telemetry land in the same Log Analytics instance for unified KQL.

### Tear-down for the K8s track only

```powershell
# Cleanly disconnect the cluster from Azure Arc first (uninstalls the agent Helm release).
# Run on the VM:
#   az connectedk8s delete -g rg-arcsql-demo-k8s -n arck8sdemo01 --yes

# Delete the RG (removes VM, VNet, NSG, Public IP).
az group delete -n rg-arcsql-demo-k8s --yes --no-wait

# Delete the optional onboarding SPN (if Step 4d Option B was used).
$appId = az ad app list --display-name "sp-arcsql-demo-k8s-onboard" --query "[0].appId" -o tsv
if ($appId) { az ad app delete --id $appId }
```

The SQL track is unaffected — `rg-arcsql-demo-onprem` and `rg-arcsql-demo-azure`
remain intact.

---

## Cost notes

- **SQL track** — `Standard_D4s_v5` in Central India ≈ **$0.26/hr** (~$190/month if left on). SQL Server 2022 Developer Edition is **free**.
- **K8s track** (optional) — `Standard_B2s` in Central India ≈ **$0.05/hr** (~$35/month if left on). k3s itself is free.
- Log Analytics PerGB2018: first 5 GB/month free; this lab will stay well under even with both tracks running.
- **Stop / deallocate the VMs when not demoing**:
  ```powershell
  az vm deallocate -g rg-arcsql-demo-onprem -n arcsqldemo01
  az vm deallocate -g rg-arcsql-demo-k8s    -n arck8sdemo01   # only if the K8s track is deployed
  ```

## Tear down

```powershell
# Delete the Arc machine resource first (so the agent on the VM is cleanly disconnected).
az connectedmachine delete -g rg-arcsql-demo-azure -n arcsqldemo01 --yes 2>$null

# Remove the resource groups.
az group delete -n rg-arcsql-demo-onprem --yes --no-wait
az group delete -n rg-arcsql-demo-azure  --yes --no-wait

# Remove the onboarding service principal (if you used Step 2c).
$appId = az ad app list --display-name "sp-arcsql-demo-onboard" --query "[0].appId" -o tsv
if ($appId) { az ad app delete --id $appId }
```

If you forget the first step, the RG delete still works — the agent on the VM
just becomes orphaned. That's fine because the VM itself is disposable.

## Troubleshooting (the gotchas this lab actually hits)

| Symptom | Cause | Fix |
|---|---|---|
| `Cannot install Azure Connected Machine agent on an Azure Virtual Machine` | Onboarding script refuses by design — Arc is for non-Azure machines. | Set `MSFT_ARC_TEST=true` (Step 2b). |
| `AADSTS530033 — device requesting access to be managed` during interactive sign-in | Tenant Conditional Access requires Intune-compliant device; the lab VM isn't enrolled. | Use a service principal (Steps 2c + 2d). |
| `Credential lifetime exceeds the max value allowed as per assigned policy` | Tenant policy caps SP secret lifetime. | Use a shorter `--end-date` (7 days is a safe baseline). |
| `Azure Arc → Machines` / `SQL servers` shows "no resources" but CLI confirms they exist | Portal directory selector switched to a different tenant. | Top-right → **Switch directory** → the tenant you deployed into. |
| `Inventory Dashboard` tile shows `0` even after onboarding | Dashboard tile aggregates on a schedule (~15–30 min). | Use the **SQL Server instances** tab or the deep links above; they're real-time. |
| `ssh: connect to host <ip> port 22: Connection timed out` from Microsoft corpnet, even though NSG allows the IP that `ifconfig.me` returned | Microsoft corpnet uses a multi-IP SNAT pool; the egress IP Azure sees may differ from what `ifconfig.me` returned. | Re-run `deploy-k8s.ps1` with `-AllowedSshSourceIp CorpNetPublic`, or patch the rule in place:`az network nsg rule update -g rg-arcsql-demo-k8s --nsg-name nsg-arcsql-demo-k8s --name Allow-SSH-From-Operator --source-address-prefixes CorpNetPublic` |

## Security notes

- Admin password is a `@secure()` Bicep parameter and is never written to disk
  by `deploy.ps1`. Do **not** commit `main.parameters.json` with a real password
  — it's templated with a placeholder.
- RDP is restricted to the IP you pass via `-AllowedRdpSourceIp`. Update the
  NSG rule if your IP changes.
- The VM uses **Trusted Launch** (Secure Boot + vTPM).
- The onboarding **service principal** in Step 2c is scoped to a single resource
  group (`rg-arcsql-demo-azure`) with two narrow roles
  (`Azure Connected Machine Onboarding` + `…Resource Administrator`). Delete it
  after the demo (`az ad app delete --id <appId>`).
- Never check the SPN client secret into git — `.gitignore` excludes
  `*.secrets.json` files.
- For production-style demos, replace the public IP + RDP rule with **Azure
  Bastion**.