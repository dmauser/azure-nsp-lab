#Requires -Module Az.Accounts, Az.Storage, Az.KeyVault
<#
.SYNOPSIS
    Validates connectivity to Storage Account and Key Vault resources in each NSP lab phase.

.DESCRIPTION
    Runs a series of connectivity tests against the Storage Account (blob/dfs) and
    Key Vault deployed in the NSP lab. Tests are designed to be run both:
      - FROM the lab VM (via Azure Bastion terminal) – should ALWAYS succeed via private endpoint.
      - FROM your workstation / laptop / CI runner – success depends on the active phase
        and whether your IP is in the NSP allow-list.

.PARAMETER ResourceGroup
    Name of the NSP lab resource group. Default: rg-nsp-lab

.PARAMETER StorageAccountName
    Name of the Storage Account. Retrieved automatically if omitted.

.PARAMETER KeyVaultName
    Name of the Key Vault. Retrieved automatically if omitted.

.PARAMETER Phase
    Label for the current phase (informational only). Default: current

.EXAMPLE
    # Run all tests with auto-discovery
    .\scripts\test-access.ps1 -ResourceGroup rg-nsp-lab

.EXAMPLE
    # Run with explicit names
    .\scripts\test-access.ps1 -ResourceGroup rg-nsp-lab -StorageAccountName nsplabst12345 -KeyVaultName nsplab-kv-12345
#>
[CmdletBinding()]
param(
    [string]$ResourceGroup  = 'rg-nsp-lab',
    [string]$StorageAccountName = '',
    [string]$KeyVaultName       = '',
    [string]$Phase              = 'current'
)

#region Helpers
function Write-Header([string]$Text) {
    $line = '═' * ($Text.Length + 4)
    Write-Host "`n╔$line╗" -ForegroundColor Cyan
    Write-Host "║  $Text  ║" -ForegroundColor Cyan
    Write-Host "╚$line╝`n" -ForegroundColor Cyan
}
function Write-Result([string]$Test, [bool]$Success, [string]$Detail = '') {
    $icon   = if ($Success) { '✅' } else { '❌' }
    $colour = if ($Success) { 'Green' } else { 'Red' }
    $msg    = "$icon  $Test"
    if ($Detail) { $msg += " – $Detail" }
    Write-Host $msg -ForegroundColor $colour
}
#endregion

#region Prerequisites
Write-Header "NSP Lab Connectivity Tests – Phase: $Phase"

# Ensure Az.Accounts is available
if (-not (Get-Module Az.Accounts -ListAvailable)) {
    Write-Error "Az PowerShell module not found. Install: Install-Module Az -Scope CurrentUser"
    exit 1
}

# Connect if not already
$ctx = Get-AzContext -ErrorAction SilentlyContinue
if (-not $ctx) {
    Write-Host "Not logged in. Connecting..." -ForegroundColor Yellow
    Connect-AzAccount
    $ctx = Get-AzContext
}
Write-Host "Using subscription: $($ctx.Subscription.Name) ($($ctx.Subscription.Id))" -ForegroundColor Gray
#endregion

#region Auto-Discover resources
if (-not $StorageAccountName -or -not $KeyVaultName) {
    Write-Host "`nAuto-discovering resources in resource group: $ResourceGroup..." -ForegroundColor Gray

    $resources = Get-AzResource -ResourceGroupName $ResourceGroup -ErrorAction Stop

    if (-not $StorageAccountName) {
        $saResource = $resources | Where-Object { $_.ResourceType -eq 'Microsoft.Storage/storageAccounts' } | Select-Object -First 1
        if ($saResource) { $StorageAccountName = $saResource.Name }
    }
    if (-not $KeyVaultName) {
        $kvResource = $resources | Where-Object { $_.ResourceType -eq 'Microsoft.KeyVault/vaults' } | Select-Object -First 1
        if ($kvResource) { $KeyVaultName = $kvResource.Name }
    }
}

if (-not $StorageAccountName) { Write-Warning "Storage Account not found in $ResourceGroup. Skipping storage tests." }
if (-not $KeyVaultName)        { Write-Warning "Key Vault not found in $ResourceGroup. Skipping Key Vault tests." }
#endregion

#region ── STORAGE TESTS ────────────────────────────────────────────────────────
if ($StorageAccountName) {
    Write-Header "Storage Account Tests – $StorageAccountName"
    $saContext = $null

    # 1. Public HTTPS endpoint reachability
    $blobEndpoint = "https://$StorageAccountName.blob.core.windows.net/"
    try {
        $response = Invoke-WebRequest -Uri $blobEndpoint -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
        Write-Result "Public blob endpoint HTTPS reachable" $true "HTTP $($response.StatusCode)"
    } catch [System.Net.WebException] {
        $sc = [int]$_.Exception.Response.StatusCode
        if ($sc -in 400, 403, 409) {
            # 403/400 means we reached the endpoint but were denied by auth/firewall at application layer
            Write-Result "Public blob endpoint HTTPS reachable" $true "HTTP $sc (access control responded)"
        } elseif ($sc -in 0 -or $_.Exception.Status -eq 'ConnectFailure') {
            Write-Result "Public blob endpoint HTTPS reachable" $false "Connection refused/timeout – firewall or NSP is blocking"
        } else {
            Write-Result "Public blob endpoint HTTPS reachable" $false "$($_.Exception.Message)"
        }
    } catch {
        Write-Result "Public blob endpoint HTTPS reachable" $false "$($_.Exception.Message)"
    }

    # 2. Authenticate via MSI (works on the lab VM; may fail on workstation)
    try {
        $token  = (Get-AzAccessToken -ResourceUrl "https://storage.azure.com/").Token
        $saContext = New-AzStorageContext -StorageAccountName $StorageAccountName -Protocol Https -StorageAccountKey (
            (Get-AzStorageAccountKey -ResourceGroupName $ResourceGroup -Name $StorageAccountName -ErrorAction Stop)[0].Value
        ) 2>$null
        Write-Result "Authenticate to Storage (account key)" $true
    } catch {
        Write-Result "Authenticate to Storage (account key)" $false "May be blocked by firewall/NSP or RBAC: $($_.Exception.Message)"
    }

    # 3. List containers
    if ($saContext) {
        try {
            $containers = Get-AzStorageContainer -Context $saContext -ErrorAction Stop
            Write-Result "List blob containers" $true "Found $($containers.Count) container(s): $($containers.Name -join ', ')"
        } catch {
            Write-Result "List blob containers" $false $_.Exception.Message
        }

        # 4. Upload test blob
        try {
            $tempFile = [System.IO.Path]::GetTempFileName()
            "NSP Lab connectivity test $(Get-Date -Format 'o')" | Set-Content $tempFile
            Set-AzStorageBlobContent -Container 'raw-data' -File $tempFile -Blob 'nsp-test.txt' -Context $saContext -Force -ErrorAction Stop | Out-Null
            Write-Result "Upload blob to 'raw-data' container" $true
            Remove-Item $tempFile -Force
        } catch {
            Write-Result "Upload blob to 'raw-data' container" $false $_.Exception.Message
        }

        # 5. Download test blob
        try {
            $tempDl = [System.IO.Path]::GetTempFileName()
            Get-AzStorageBlobContent -Container 'raw-data' -Blob 'nsp-test.txt' -Destination $tempDl -Context $saContext -Force -ErrorAction Stop | Out-Null
            Write-Result "Download blob from 'raw-data' container" $true
            Remove-Item $tempDl -Force
        } catch {
            Write-Result "Download blob from 'raw-data' container" $false $_.Exception.Message
        }
    }
}
#endregion

#region ── KEY VAULT TESTS ──────────────────────────────────────────────────────
if ($KeyVaultName) {
    Write-Header "Key Vault Tests – $KeyVaultName"

    $kvUri = "https://$KeyVaultName.vault.azure.net/"

    # 1. Public HTTPS endpoint reachability
    try {
        $response = Invoke-WebRequest -Uri $kvUri -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
        Write-Result "Key Vault HTTPS endpoint reachable" $true "HTTP $($response.StatusCode)"
    } catch [System.Net.WebException] {
        $sc = [int]$_.Exception.Response.StatusCode
        if ($sc -in 400, 401, 403) {
            Write-Result "Key Vault HTTPS endpoint reachable" $true "HTTP $sc (auth required – endpoint is up)"
        } else {
            Write-Result "Key Vault HTTPS endpoint reachable" $false "$($_.Exception.Message)"
        }
    } catch {
        Write-Result "Key Vault HTTPS endpoint reachable" $false "$($_.Exception.Message)"
    }

    # 2. Get secrets list
    try {
        $secrets = Get-AzKeyVaultSecret -VaultName $KeyVaultName -ErrorAction Stop
        Write-Result "List Key Vault secrets" $true "Found $($secrets.Count) secret(s)"
    } catch {
        Write-Result "List Key Vault secrets" $false $_.Exception.Message
    }

    # 3. Read specific secret
    try {
        $secret = Get-AzKeyVaultSecret -VaultName $KeyVaultName -Name 'db-connection-string' -AsPlainText -ErrorAction Stop
        Write-Result "Read secret 'db-connection-string'" $true "Retrieved successfully (value hidden)"
    } catch {
        Write-Result "Read secret 'db-connection-string'" $false $_.Exception.Message
    }

    # 4. Write a test secret
    try {
        $testValue = ConvertTo-SecureString -String "nsp-test-value-$(Get-Date -Format 'yyyyMMddHHmmss')" -AsPlainText -Force
        Set-AzKeyVaultSecret -VaultName $KeyVaultName -Name 'nsp-connectivity-test' -SecretValue $testValue -ErrorAction Stop | Out-Null
        Write-Result "Write test secret to Key Vault" $true
    } catch {
        Write-Result "Write test secret to Key Vault" $false $_.Exception.Message
    }
}
#endregion

#region ── NSP Status ────────────────────────────────────────────────────────────
Write-Header "NSP Status"

try {
    $nsps = Get-AzResource -ResourceGroupName $ResourceGroup -ResourceType 'Microsoft.Network/networkSecurityPerimeters' -ErrorAction Stop
    if ($nsps) {
        foreach ($n in $nsps) {
            Write-Result "NSP deployed: $($n.Name)" $true "ID: $($n.ResourceId)"
        }

        # List associations
        foreach ($n in $nsps) {
            $assocUri = "https://management.azure.com$($n.ResourceId)/resourceAssociations?api-version=2023-08-01-preview"
            try {
                $token = (Get-AzAccessToken -ResourceUrl "https://management.azure.com/").Token
                $assocResp = Invoke-RestMethod -Uri $assocUri -Headers @{ Authorization = "Bearer $token" } -Method Get
                foreach ($a in $assocResp.value) {
                    Write-Result "  Association: $($a.name)" $true "accessMode=$($a.properties.accessMode)"
                }
            } catch {
                Write-Host "  (Could not retrieve associations: $($_.Exception.Message))" -ForegroundColor Gray
            }
        }
    } else {
        Write-Host "  ℹ️  No NSP found in $ResourceGroup (expected for Phase 1 – builtinFirewall)" -ForegroundColor Yellow
    }
} catch {
    Write-Host "  Could not query NSP: $($_.Exception.Message)" -ForegroundColor Red
}
#endregion

Write-Host "`n────────────────────────────────────────────────────────────────" -ForegroundColor DarkGray
Write-Host "Tests complete. Review results above." -ForegroundColor Cyan
Write-Host "For NSP diagnostic logs, query the 'NSPMatchedFlows' table in Log Analytics." -ForegroundColor Gray
