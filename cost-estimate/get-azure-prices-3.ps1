# Third pass: VM prices for the AKS node and the ADX Dev cluster (engine + data management node).
# Retries if the Azure price service times out.
# Run from PowerShell:  powershell -ExecutionPolicy Bypass -File .\get-azure-prices-3.ps1

$out = Join-Path $PSScriptRoot "azure-prices-3.csv"
$base = "https://prices.azure.com/api/retail/prices?currencyCode='CAD'&`$filter="

$skus = @("Standard_B2s_v2", "Standard_D11_v2", "Standard_D1_v2", "Standard_D2_v2")

$rows = @()
foreach ($sku in $skus) {
    $filter = "serviceName eq 'Virtual Machines' and armSkuName eq '$sku' and priceType eq 'Consumption'"
    $url = $base + [uri]::EscapeDataString($filter)
    Write-Host "Fetching: $sku"
    while ($url) {
        $resp = $null
        for ($try = 1; $try -le 4 -and -not $resp; $try++) {
            try { $resp = Invoke-RestMethod -Uri $url -Method Get -TimeoutSec 60 }
            catch { Write-Host "  timeout, retrying ($try)"; Start-Sleep -Seconds 5 }
        }
        if (-not $resp) { Write-Host "  gave up on $sku"; break }
        foreach ($i in $resp.Items) {
            # Linux pay-as-you-go only, in the regions we use or nearby for comparison
            if ($i.productName -notlike "*Windows*" -and $i.skuName -notlike "*Spot*" -and $i.skuName -notlike "*Low Priority*" -and
                @("mexicocentral", "swedencentral", "canadacentral", "southcentralus") -contains $i.armRegionName) {
                $rows += [pscustomobject]@{
                    sku           = $sku
                    productName   = $i.productName
                    skuName       = $i.skuName
                    meterName     = $i.meterName
                    unitPrice     = $i.unitPrice
                    unitOfMeasure = $i.unitOfMeasure
                    region        = $i.armRegionName
                    effectiveFrom = $i.effectiveStartDate
                }
            }
        }
        $url = $resp.NextPageLink
    }
}

$rows | Export-Csv -Path $out -NoTypeInformation -Encoding UTF8
Write-Host "Saved $($rows.Count) prices to $out"
