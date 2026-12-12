# Collects Azure list prices (CAD, pay-as-you-go) for the Best Buy final project
# from the official Azure Retail Prices API (https://prices.azure.com/api/retail/prices),
# and saves them to azure-prices.csv next to this script.
# Run from PowerShell:  powershell -ExecutionPolicy Bypass -File .\get-azure-prices.ps1

$ErrorActionPreference = "Stop"
$out = Join-Path $PSScriptRoot "azure-prices.csv"
$base = "https://prices.azure.com/api/retail/prices?currencyCode='CAD'&`$filter="

# label | OData filter | local filter on productName/meterName (PowerShell -like, * = anything)
$queries = @(
    @("AKS node VM",          "serviceName eq 'Virtual Machines' and armRegionName eq 'mexicocentral' and armSkuName eq 'Standard_B2s_v2' and priceType eq 'Consumption'", "*"),
    @("AKS control plane",    "serviceName eq 'Azure Kubernetes Service' and armRegionName eq 'mexicocentral' and priceType eq 'Consumption'", "*"),
    @("Managed disk P10",     "serviceName eq 'Storage' and armRegionName eq 'mexicocentral' and skuName eq 'P10 LRS' and priceType eq 'Consumption'", "*"),
    @("Load Balancer",        "serviceName eq 'Load Balancer' and armRegionName eq 'mexicocentral' and priceType eq 'Consumption'", "*"),
    @("Public IP",            "serviceName eq 'Virtual Network' and armRegionName eq 'mexicocentral' and priceType eq 'Consumption'", "*Public IP*"),
    @("Service Bus",          "serviceName eq 'Service Bus' and armRegionName eq 'mexicocentral' and priceType eq 'Consumption'", "*"),
    @("Azure SQL serverless", "serviceName eq 'SQL Database' and armRegionName eq 'swedencentral' and priceType eq 'Consumption'", "*General Purpose*Serverless*"),
    @("Azure SQL storage",    "serviceName eq 'SQL Database' and armRegionName eq 'swedencentral' and priceType eq 'Consumption'", "*General Purpose*Storage*"),
    @("Azure SQL provisioned","serviceName eq 'SQL Database' and armRegionName eq 'swedencentral' and priceType eq 'Consumption'", "*General Purpose*Compute Gen5*"),
    @("ADX",                  "serviceName eq 'Azure Data Explorer' and armRegionName eq 'mexicocentral' and priceType eq 'Consumption'", "*"),
    @("ADX Dev VM",           "serviceName eq 'Virtual Machines' and armRegionName eq 'mexicocentral' and armSkuName eq 'Standard_E2a_v4' and priceType eq 'Consumption'", "*"),
    @("ADX Dev VM v5",        "serviceName eq 'Virtual Machines' and armRegionName eq 'mexicocentral' and armSkuName eq 'Standard_E2ads_v5' and priceType eq 'Consumption'", "*")
)

$rows = @()
foreach ($q in $queries) {
    $label, $filter, $like = $q
    Write-Host "Fetching: $label"
    $url = $base + [uri]::EscapeDataString($filter)
    while ($url) {
        $resp = Invoke-RestMethod -Uri $url -Method Get
        foreach ($i in $resp.Items) {
            if (($i.productName -like $like) -or ($i.meterName -like $like) -or ($like -eq "*")) {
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

# The ADX cluster's actual VM size, so the estimate uses the right one
az kusto cluster show -g cst8915_FinalProject -n bestbuyadx --query "sku" -o json 2>$null |
    Out-File (Join-Path $PSScriptRoot "adx-sku.json") -Encoding utf8
