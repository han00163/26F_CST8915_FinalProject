# Second pass: the AKS node VM, the Load Balancer and the ADX cluster size.
# Run from PowerShell:  powershell -ExecutionPolicy Bypass -File .\get-azure-prices-2.ps1

$out = Join-Path $PSScriptRoot "azure-prices-2.csv"
$base = "https://prices.azure.com/api/retail/prices?currencyCode='CAD'&`$filter="

# label | OData filter | local filter (PowerShell -like on productName, skuName, meterName or region)
$queries = @(
    @("AKS node VM",   "serviceName eq 'Virtual Machines' and armRegionName eq 'mexicocentral' and skuName eq 'B2s v2' and priceType eq 'Consumption'", "*"),
    @("AKS node VM 2", "serviceName eq 'Virtual Machines' and armRegionName eq 'mexicocentral' and productName eq 'Virtual Machines Bsv2 Series' and priceType eq 'Consumption'", "B2*"),
    @("Load Balancer", "serviceName eq 'Load Balancer' and priceType eq 'Consumption'", "*")
)

$rows = @()
foreach ($q in $queries) {
    $label, $filter, $like = $q
    Write-Host "Fetching: $label"
    $url = $base + [uri]::EscapeDataString($filter)
    while ($url) {
        $resp = Invoke-RestMethod -Uri $url -Method Get
        foreach ($i in $resp.Items) {
            $keep = ($like -eq "*") -or ($i.skuName -like $like)
            if ($label -eq "Load Balancer") {
                # keep only Mexico Central and region-independent prices
                $keep = ($i.armRegionName -eq "mexicocentral") -or ($i.armRegionName -eq "") -or ($i.armRegionName -like "Zone*") -or ($i.armRegionName -eq "Global")
            }
            if ($keep) {
                $rows += [pscustomobject]@{
                    query         = $label
                    serviceName   = $i.serviceName
                    productName   = $i.productName
                    skuName       = $i.skuName
                    meterName     = $i.meterName
                    armSkuName    = $i.armSkuName
                    unitPrice     = $i.unitPrice
                    unitOfMeasure = $i.unitOfMeasure
                    tierMinimum   = $i.tierMinimumUnits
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

# The ADX cluster's VM size (the warning from the experimental kusto commands is ignored)
$ErrorActionPreference = "Continue"
$sku = az kusto cluster show -g cst8915_FinalProject -n bestbuyadx --query "sku" -o json 2>$null
$sku | Out-File (Join-Path $PSScriptRoot "adx-sku.json") -Encoding utf8
Write-Host "ADX SKU: $sku"
