# AKS setup and verification (PowerShell)

Run these blocks one at a time in PowerShell after `az login`. Each block ends with a check; don't move on until it passes.

## 0. Variables

```powershell
$RG         = "cst8915_FinalProject"
$LOC        = "mexicocentral"
$AKS        = "bestbuy-aks"
$SB_NS      = "bestbuy-han00163"
$SQL_SERVER = "cst8915-final-server"
$SQL_DB     = "free-sql-db-5534839"
$SQL_RG     = "cst8915_FinalProject"   # change if the SQL server is in another resource group
```

Check: `az group show -n $RG -o table` and `az sql server show -g $SQL_RG -n $SQL_SERVER --query fullyQualifiedDomainName -o tsv`.

## 1. Cluster with workload identity

If a cluster already exists, `az aks list -o table` shows it. Turn the two features on:

```powershell
az aks update -g $RG -n $AKS --enable-oidc-issuer --enable-workload-identity
```

Otherwise create one (Standard_B2s_v2 worked in Lab 7; if it is refused, use Standard_D2s_v4, which worked in Lab 6):

```powershell
az aks create -g $RG -n $AKS -l $LOC `
  --tier free --node-count 1 --node-vm-size Standard_B2s_v2 `
  --enable-oidc-issuer --enable-workload-identity `
  --generate-ssh-keys
az aks get-credentials -g $RG -n $AKS --overwrite-existing
```

(Portal: Create Kubernetes cluster → **Security** tab → tick **Enable OIDC issuer** and **Enable Workload Identity**.)

Check:

```powershell
az aks show -g $RG -n $AKS --query "{oidc:oidcIssuerProfile.enabled, wi:securityProfile.workloadIdentity.enabled}" -o table
kubectl get nodes
kubectl get pods -n kube-system | Select-String "azure-wi-webhook"
```

Both should be `True`, the node should be `Ready`, and the `azure-wi-webhook-controller-manager` pods should be Running.

## 2. Managed identities and federated credentials

One identity per service, so each gets only the permission it needs.

```powershell
$OIDC = az aks show -g $RG -n $AKS --query oidcIssuerProfile.issuerUrl -o tsv

az identity create -g $RG -n id-order-service    -l $LOC
az identity create -g $RG -n id-makeline-service -l $LOC

az identity federated-credential create -g $RG --identity-name id-order-service `
  --name fc-order-service --issuer $OIDC `
  --subject "system:serviceaccount:default:order-service-sa" `
  --audiences "api://AzureADTokenExchange"

az identity federated-credential create -g $RG --identity-name id-makeline-service `
  --name fc-makeline-service --issuer $OIDC `
  --subject "system:serviceaccount:default:makeline-service-sa" `
  --audiences "api://AzureADTokenExchange"

$ORDER_CLIENT    = az identity show -g $RG -n id-order-service    --query clientId    -o tsv
$ORDER_PRINCIPAL = az identity show -g $RG -n id-order-service    --query principalId -o tsv
$MAKE_CLIENT     = az identity show -g $RG -n id-makeline-service --query clientId    -o tsv
$MAKE_PRINCIPAL  = az identity show -g $RG -n id-makeline-service --query principalId -o tsv
```

Check: `az identity federated-credential list -g $RG --identity-name id-makeline-service -o table` shows the subject `system:serviceaccount:default:makeline-service-sa`.

## 3. Service Bus roles (scoped to the `orders` queue)

```powershell
$SB_ID = az servicebus namespace show -g $RG -n $SB_NS --query id -o tsv

az role assignment create --assignee-object-id $ORDER_PRINCIPAL --assignee-principal-type ServicePrincipal `
  --role "Azure Service Bus Data Sender"   --scope "$SB_ID/queues/orders"

az role assignment create --assignee-object-id $MAKE_PRINCIPAL --assignee-principal-type ServicePrincipal `
  --role "Azure Service Bus Data Receiver" --scope "$SB_ID/queues/orders"
```

Check: `az role assignment list --scope "$SB_ID/queues/orders" -o table` lists both. Role assignments can take up to about 5 minutes to take effect.

## 4. Azure SQL: network and database user

**Network.** Allow only the cluster's outbound IP through the SQL firewall:

```powershell
$EGRESS_ID = az aks show -g $RG -n $AKS --query "networkProfile.loadBalancerProfile.effectiveOutboundIPs[0].id" -o tsv
$EGRESS_IP = az network public-ip show --ids $EGRESS_ID --query ipAddress -o tsv
az sql server firewall-rule create -g $SQL_RG -s $SQL_SERVER -n aks-egress `
  --start-ip-address $EGRESS_IP --end-ip-address $EGRESS_IP
```

Public network access must stay **Selected networks** (it already is, since Cloud Shell testing worked).

**Database user.** In the portal, open the database → **Query editor**, sign in with Microsoft Entra (you are the server's Entra admin), and run:

```sql
CREATE USER [id-makeline-service] FROM EXTERNAL PROVIDER;
ALTER ROLE db_datareader ADD MEMBER [id-makeline-service];
ALTER ROLE db_datawriter ADD MEMBER [id-makeline-service];

-- check
SELECT name, type_desc FROM sys.database_principals WHERE name = 'id-makeline-service';
```

order-service never touches SQL, so it gets no database user.

## 5. Deploy

```powershell
cd "Deployment Files"

# Fill in the two client IDs
(Get-Content workload-identity.yaml) -replace "<ORDER_SERVICE_CLIENT_ID>", $ORDER_CLIENT `
  -replace "<MAKELINE_SERVICE_CLIENT_ID>", $MAKE_CLIENT | Set-Content workload-identity.local.yaml

kubectl apply -f workload-identity.local.yaml
kubectl apply -f config-maps.yaml              # Azure endpoints (ConfigMap)
kubectl apply -f aps-all-in-one.yaml          # ai-service starts at 0 replicas (no OpenAI keys)
kubectl apply -f admin-tasks.yaml            # simulators start at 0 replicas
```

`workload-identity.local.yaml` contains your real client IDs, so it is git-ignored (`*.local.yaml`).

## 6. Verify

**Pods and identity injection**

```powershell
kubectl get pods
kubectl exec deploy/order-service    -- env | Select-String "AZURE_"
kubectl exec deploy/makeline-service -- env | Select-String "AZURE_"
```

All pods Running and Ready. Each service shows `AZURE_CLIENT_ID` (its own identity), `AZURE_TENANT_ID`, `AZURE_FEDERATED_TOKEN_FILE` and `AZURE_AUTHORITY_HOST`.

**Startup logs**

```powershell
kubectl logs deploy/order-service    | Select-String "Service Bus"
kubectl logs deploy/makeline-service | Select-String "Azure SQL"
```

Expect `Sending orders to Service Bus queue "orders"` and `Connected to Azure SQL database free-sql-db-5534839`.

**End to end** (makeline-service only talks to Service Bus when store-admin loads orders, so this step is what tests the Receiver role)

1. `kubectl get svc store-front store-admin` and open both external IPs.
2. Place an order in store-front.
3. Queue check: `az servicebus queue show -g $RG --namespace-name $SB_NS -n orders --query countDetails.activeMessageCount` returns 1.
4. Open **Orders** in store-admin. The order appears, and the queue count drops to 0.
5. Complete the order in store-admin.
6. In the SQL Query editor:

```sql
SELECT TOP 5 order_id, status, placed_at, fulfilled_at
FROM dbo.orders ORDER BY order_id DESC;
```

The order has `status = 2` and both timestamps set. Take screenshots of steps 2–6 for the README and video.

## 7. Common failures

| Symptom (pod log) | Cause | Fix |
| --- | --- | --- |
| `AADSTS70021: No matching federated identity record` | Service account name or namespace doesn't match the federated credential subject | Compare `kubectl get sa` with step 2's `--subject` |
| No `AZURE_CLIENT_ID` in the pod's env | Pod label `azure.workload.identity/use: "true"` missing, or workload identity not enabled on the cluster | Check step 1, then `kubectl rollout restart` the deployment |
| `Login failed for user '<token-identified principal>'` | No SQL user for the identity | Run step 4's `CREATE USER` |
| `Client with IP address ... is not allowed to access the server` | SQL firewall | Step 4 network rule; the IP in the error is the one to allow |
| Service Bus `Unauthorized` / `claim 'Send'` or `'Listen'` | Role missing or not yet propagated | Check step 3, wait 5 minutes, restart the pod |
| makeline-service restarts during startup | SQL resuming from auto-pause took longer than the probe allows | The YAML allows 180 s; check the free-offer vCore-seconds haven't run out for the month |
| ai-service CrashLoopBackOff | Scaled above 0 without OpenAI secrets | Apply your copy of `secrets.example.yaml` first, or keep it at 0 replicas |

## 8. When you stop for the day

```powershell
kubectl scale deployment virtual-customer virtual-worker --replicas=0
az aks stop -g $RG -n $AKS       # az aks start ... to resume
```

The SQL firewall rule may need updating after a stop/start if the outbound IP changes.
