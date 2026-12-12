# Best Buy Cloud-Native Store on AKS

CST8915 Full-stack Cloud-native Development — Final Project · David Han (GitHub `han00163`)

A working prototype for Best Buy: customers order electronics in **store-front**, employees fulfil the orders in **store-admin**, and the store manager gets an answer to a business question from the order data. The application runs on **Azure Kubernetes Service (AKS)** and uses three Azure-managed services:

| Need in the brief | Azure service used |
| --- | --- |
| Message broker | Azure Service Bus (queue `orders`) |
| Database for orders and their status | Azure SQL Database |
| Analytics service | Azure Data Explorer (ADX) |

**Manager pitch video:** _TODO: YouTube link_

## Contents

1. [Architecture](#architecture)
2. [Components](#components)
3. [How an order moves through the system](#how-an-order-moves-through-the-system)
4. [Business analytics](#business-analytics)
5. [Design rationale and trade-offs](#design-rationale-and-trade-offs)
6. [Cost estimate](#cost-estimate)
7. [Deployment](#deployment)
8. [CI/CD](#cicd)
9. [Starter code and what I changed](#starter-code-and-what-i-changed)
10. [Troubleshooting log](#troubleshooting-log)
11. [Use of generative AI](#use-of-generative-ai)

## Architecture

![Best Buy store on AKS: infrastructure view](assets/bestbuy-architecture.svg)

- **Customers** use store-front and **employees** use store-admin. Both are pods in the AKS cluster `bestbuy-aks` (Mexico Central), exposed through LoadBalancer services.
- **order-service** puts each order on the Azure Service Bus queue `orders`. **makeline-service** takes orders off the queue and stores them in Azure SQL Database (Sweden Central), recording when each order was placed and fulfilled.
- **Azure Data Explorer** reads the orders from Azure SQL with the `sql_request` plugin and answers the manager's question.
- **Microsoft Entra ID workload identity** gives order-service and makeline-service their own managed identities, so no passwords or connection strings are stored anywhere.
- **GitHub Actions** builds each component's image, pushes it to Docker Hub and deploys it to AKS.
- Dashed boxes in the diagram are optional or switched off: the two order simulators, ai-service (0 replicas) and the OpenAI API.

## Components

| Component | What it does | Source code | Docker Hub image | Successful GitHub Actions run |
| --- | --- | --- | --- | --- |
| store-front (Vue.js) | Customers browse the 10 products and place orders | [store-front-finalproject](https://github.com/han00163/store-front-finalproject) | [`w20952/bestbuy-store-front:v1`](https://hub.docker.com/r/w20952/bestbuy-store-front) | [run 48926676821](https://github.com/han00163/store-front-finalproject/actions/runs/48926676821) |
| store-admin (Vue.js) | Employees see and complete orders | [store-admin-finalproject](https://github.com/han00163/store-admin-finalproject) | [`w20952/bestbuy-store-admin:v1`](https://hub.docker.com/r/w20952/bestbuy-store-admin) | [run 48926555798](https://github.com/han00163/store-admin-finalproject/actions/runs/48926555798) |
| product-service (Rust) | Serves the Best Buy product catalogue | [product-service-finalproject](https://github.com/han00163/product-service-finalproject) | [`w20952/bestbuy-product-service:v1`](https://hub.docker.com/r/w20952/bestbuy-product-service) | [run 48922237469](https://github.com/han00163/product-service-finalproject/actions/runs/48922237469) |
| order-service (Node.js) | Stamps `placedAt` and sends each order to Service Bus | [order-service-L8](https://github.com/han00163/order-service-L8) | [`w20952/order-service:v1`](https://hub.docker.com/r/w20952/order-service) | [run 48445662199](https://github.com/han00163/order-service-L8/actions/runs/48445662199) |
| makeline-service (Go) | Moves orders from Service Bus into Azure SQL and marks them Complete | [makeline-service-L8](https://github.com/han00163/makeline-service-L8) | [`w20952/makeline-service:v1`](https://hub.docker.com/r/w20952/makeline-service) | [run 48387458082](https://github.com/han00163/makeline-service-L8/actions/runs/48387458082) |
| virtual-customer (Rust) | Simulator: places orders for test data | Lab 8 starter, unchanged | [`ramymohamed/virtual-customer:lab8`](https://hub.docker.com/r/ramymohamed/virtual-customer) | No pipeline (not modified) |
| virtual-worker (Rust) | Simulator: completes orders for test data | Lab 8 starter, unchanged | [`ramymohamed/virtual-worker:lab8`](https://hub.docker.com/r/ramymohamed/virtual-worker) | No pipeline (not modified) |
| ai-service (Python) | Generates product descriptions with OpenAI; not used by ordering or analytics | Lab 8 starter, unchanged | [`ramymohamed/ai-service:lab8`](https://hub.docker.com/r/ramymohamed/ai-service) | No pipeline (not modified); runs at 0 replicas |

Azure resources (resource group `cst8915_FinalProject`):

| Resource | Name | Tier / size | Region |
| --- | --- | --- | --- |
| AKS cluster | `bestbuy-aks` | Free tier, 1 node `Standard_B2s_v2` | Mexico Central |
| Service Bus namespace | `bestbuy-han00163`, queue `orders` | Basic | Mexico Central |
| Azure SQL Database | server `cst8915-final-server`, database `free-sql-db-5534839` | General Purpose serverless (free offer) | Sweden Central |
| Azure Data Explorer | cluster `bestbuyadx`, database `bestbuy` | Dev (No SLA) | Mexico Central |
| Managed identities | `id-order-service`, `id-makeline-service` | — | Mexico Central |

The product catalogue is deliberately kept as a hard-coded list in product-service (`src/data.rs`). The brief requires the managed database for **orders and their status**, so only orders go into Azure SQL; keeping products in code kept the scope focused on the order workflow.

## How an order moves through the system

1. A customer places an order in **store-front**, which sends it to **order-service**.
2. order-service stamps `placedAt` (UTC) and sends the order to the Service Bus queue `orders`, signing in with its managed identity (role: Azure Service Bus Data Sender on the queue).
3. When an employee opens **Orders** in store-admin, **makeline-service** receives waiting orders from the queue (role: Data Receiver), saves each order and its items in Azure SQL in one transaction, and only then removes the message from the queue. If saving fails, the message stays in the queue and is delivered again, so no order is lost.
4. The employee completes the order in store-admin. makeline-service sets `status = 2` (Complete), and Azure SQL records `fulfilled_at` with its own clock.

Database schema: [`database/schema.sql`](database/schema.sql) (`dbo.orders` and `dbo.order_items`).

_TODO: screenshot of store-front with the Best Buy products (`screenshots/01-store-front.png`)._

Order 7 in store-admin (a Samsung 65" TV, still Pending, before it was completed):

![Order 7 in store-admin](screenshots/02-store-admin-order.png)

The same order in Azure SQL after it was completed: `status = 2`, placed 12:33:42 UTC, fulfilled 12:35:43 UTC:

![Order 7 in Azure SQL](screenshots/03-sql-order.png)

## Business analytics

**The manager's question:** *What is the average time from an order being placed to it being fulfilled?*

How long customers wait is a direct measure of service quality, and it shows whether the store has enough fulfilment capacity.

- **Placed** = when order-service accepts the order, before it goes on the queue (`placed_at`).
- **Fulfilled** = when the order's status changes to Complete (`fulfilled_at`).
- **Metric** = average of `fulfilled_at − placed_at`, counting only completed orders. Both timestamps are UTC.

**Test data.** The two Lab 8 simulators ran on 12 Dec 2026 from 13:15 to 14:50 UTC: virtual-customer placed 60 orders an hour and virtual-worker completed 50 an hour, so a backlog built up, as it would in a busy store. About 20 orders were still pending when the run ended; they are not counted because they were never fulfilled. (virtual-customer picks product IDs 1–9 and sends random prices; neither affects this time-based metric.)

**Result** ([`analytics/average-fulfillment.kql`](analytics/average-fulfillment.kql), run in ADX):

| Completed orders | Average | Fastest | Slowest |
| --- | --- | --- | --- |
| 66 | **18.79 minutes** | 0.21 minutes | 27.22 minutes |

**How I know the result is correct.** The same calculation run directly on Azure SQL ([`analytics/average-fulfillment.sql`](analytics/average-fulfillment.sql), in the portal's Query editor) returns exactly the same four numbers. ADX reads the rows from Azure SQL at query time, so both answers come from the same data by two independent routes.

ADX result:

![ADX result](screenshots/04-adx-result.png)

The same calculation on Azure SQL:

![SQL check](screenshots/05-sql-check.png)

**What it tells the manager.** Query 2 shows the average per 15-minute period. Waiting time rose from under a minute to about 27 minutes within an hour, because orders arrived faster (60/h) than they were completed (50/h). When orders outpace fulfilment capacity, waits grow quickly, so the store should add capacity at busy times.

![Average minutes from placed to fulfilled, per 15 minutes (UTC)](screenshots/06-adx-chart.png)

## Design rationale and trade-offs

**Azure Kubernetes Service.** Required by the brief. One `Standard_B2s_v2` node on the Free tier is enough for a prototype. Trade-off: a single node has no redundancy; production would use at least two nodes and the Standard tier.

**Azure Service Bus (Basic) instead of RabbitMQ.** A managed queue with no broker pod to run, patch or back up, and access controlled by Entra ID roles instead of a username and password. Peek-lock delivery lets makeline-service remove a message only after the order is saved. Trade-off: the Basic tier has queues but no topics; that is enough for one sender and one receiver, and Standard would be needed if several services had to react to each order.

**Azure SQL Database (serverless, free offer) instead of MongoDB.** Orders and their items are relational data, and one transaction keeps an order and its items consistent. SQL also gives `fulfilled_at` a single trusted clock. Serverless auto-pauses when idle, which keeps cost low. Trade-offs: the first connection after a pause waits about a minute (see troubleshooting entry 7), and the server is in Sweden Central because the student subscription doesn't allow SQL servers in Mexico Central, which adds cross-region latency.

**Azure Data Explorer instead of Microsoft Fabric.** Fabric was the first choice but is blocked by the college's tenant settings (troubleshooting entry 1). ADX can query Azure SQL directly with `sql_request`, so no data pipeline or copy is needed and the result is always current. Trade-offs: the Dev cluster has no SLA and is billed while it runs, so it is stopped between uses; at larger scale the orders would be ingested into ADX instead of queried on demand.

**Workload identity instead of connection strings.** order-service and makeline-service each have their own managed identity with only the permissions they need: order-service can only send to the queue, and makeline-service can only receive from it and read and write orders. Nothing secret is stored in the YAML, the repos or GitHub.

**Configuration.** The Azure endpoints (Service Bus host and queue, SQL server and database) are in the ConfigMap `bestbuy-azure-config` ([`Deployment Files/config-maps.yaml`](Deployment%20Files/config-maps.yaml)). Because of workload identity there are no passwords to put in Secrets; the one Secret in the project is ai-service's OpenAI key ([`secrets.example.yaml`](Deployment%20Files/secrets.example.yaml)), and ai-service is switched off.

**Regions.** Everything is in Mexico Central except Azure SQL (Sweden Central), for the reason above.

## Cost estimate

**Estimated total: about CAD 351 per month at 10,000 orders per month**, or about 3.5 cents per order.

**Assumptions**

- **Prices:** Azure pay-as-you-go list prices in CAD, before student credits and free offers, retrieved on 12 Dec 2026 from the official [Azure Retail Prices API](https://learn.microsoft.com/rest/api/cost-management/retail-prices/azure-retail-prices). The scripts and the raw price lists are in [`cost-estimate/`](cost-estimate/).
- **Regions and tiers:** as deployed (see [Components](#components)): Mexico Central, except Azure SQL in Sweden Central. Azure doesn't list a Mexico Central price for the `B2s v2` VM, so the Canada Central rate is used for the AKS node.
- **Hours:** a month is 730 hours. The AKS cluster runs all month. The store is staffed 12 hours a day, so Azure SQL is online about 13 hours a day (12 hours plus the 1-hour auto-pause delay). The manager runs the analytics for 2 hours on 22 business days, and the ADX cluster is stopped the rest of the time.
- **Workload:** 10,000 orders per month. Each order is 3 Service Bus operations (send, receive, complete), plus about 36,500 fetches a month. About 100 GB a month of web traffic through the load balancer.
- **Not included** because they are negligible at this scale or free: managed identities and Entra ID, cross-region data transfer between Mexico Central and Sweden Central (a few MB of order data), ADX storage, GitHub Actions and Docker Hub for public repositories.

| Service | Assumption | Unit price (CAD) | Monthly cost (CAD) |
| --- | --- | --- | --- |
| AKS control plane | Free tier | $0 | 0.00 |
| AKS node VM | 1 × `B2s v2` Linux, 730 h | $0.1328 / hour | 96.94 |
| AKS node OS disk | 1 × Premium SSD P10, 128 GB | $31.0364 / month | 31.04 |
| Public IP addresses | 3 × Standard static IPv4 (outbound, store-front, store-admin), 730 h | $0.0072 / hour each | 15.77 |
| Load Balancer | Standard, up to 5 rules, 730 h + 100 GB processed | $0.0358 / hour + $0.0072 / GB | 26.85 |
| Azure Service Bus | Basic, 66,500 operations | $0.0787 / million operations | 0.01 |
| Azure SQL Database compute | General Purpose serverless Gen5, 0.5 vCore minimum, 390 h online | $0.8216 / vCore-hour | 160.21 |
| Azure SQL Database storage | 32 GB maximum size | $0.1959 / GB-month | 6.27 |
| Azure Data Explorer | Dev cluster: engine `D11 v2` + data management `D1 v2`, 44 h; no ADX markup on Dev clusters | $0.2262 + $0.0898 / hour | 13.90 |
| **Total** | | | **350.99** |

**What drives the cost.** Almost all of it is fixed: the AKS node and its networking (about CAD 170) and the hours Azure SQL is online (about CAD 160). The orders themselves cost almost nothing: 10,000 orders add about one cent of Service Bus operations and a few dollars of storage and traffic. The same setup could handle many times more orders before anything needs to grow.

**Trade-offs considered**

| Choice made | Alternative | Monthly cost of the alternative (CAD) | Why |
| --- | --- | --- | --- |
| AKS Free tier | Standard tier, with an uptime SLA | + 104.46 | A prototype doesn't need an SLA; production would |
| Azure SQL serverless, pausing when the store is closed | Serverless online all month | 299.88 compute instead of 160.21 | The database is only needed while staff are working |
| ADX started only for analytics | ADX running all month | 230.68 instead of 13.90 | The manager's question doesn't need a live dashboard |
| Service Bus Basic | Standard (topics) | about + 15.48 base charge | One sender and one receiver don't need topics |

Pricing pages: [AKS](https://azure.microsoft.com/en-ca/pricing/details/kubernetes-service/) · [Linux VMs](https://azure.microsoft.com/en-ca/pricing/details/virtual-machines/linux/) · [Managed disks](https://azure.microsoft.com/en-ca/pricing/details/managed-disks/) · [IP addresses](https://azure.microsoft.com/en-ca/pricing/details/ip-addresses/) · [Load Balancer](https://azure.microsoft.com/en-ca/pricing/details/load-balancer/) · [Service Bus](https://azure.microsoft.com/en-ca/pricing/details/service-bus/) · [Azure SQL Database](https://azure.microsoft.com/en-ca/pricing/details/azure-sql-database/single/) · [Azure Data Explorer](https://azure.microsoft.com/en-ca/pricing/details/data-explorer/) and its [pricing guide](https://learn.microsoft.com/azure/data-explorer/pricing-calculator) (no markup on Dev clusters).

## Deployment

All Kubernetes manifests are in [`Deployment Files/`](Deployment%20Files/):

| File | Contents |
| --- | --- |
| `config-maps.yaml` | ConfigMap `bestbuy-azure-config` with the Azure endpoints |
| `workload-identity.yaml` | Service accounts linked to the two managed identities (client IDs filled in at deploy time) |
| `aps-all-in-one.yaml` | Deployments and services for all application components |
| `admin-tasks.yaml` | The two order simulators (0 replicas until test data is needed) |
| `secrets.example.yaml` | Template for ai-service's OpenAI Secret |

The full step-by-step guide, with a check after each step, is [`Deployment Files/AKS-SETUP.md`](Deployment%20Files/AKS-SETUP.md). In short:

1. Create the AKS cluster with the OIDC issuer and workload identity enabled.
2. Create the managed identities `id-order-service` and `id-makeline-service`, and federated credentials that link them to the service accounts `order-service-sa` and `makeline-service-sa`.
3. Give `id-order-service` the Azure Service Bus Data Sender role and `id-makeline-service` the Data Receiver role on the queue `orders`.
4. Allow the cluster's outbound IP through the Azure SQL firewall, and create a database user for `id-makeline-service` with db_datareader and db_datawriter.
5. Apply the manifests: `workload-identity.yaml` (with the client IDs), `config-maps.yaml`, `aps-all-in-one.yaml`, `admin-tasks.yaml`.
6. Verify: all pods Ready, each pod has its own `AZURE_CLIENT_ID`, and a test order goes from store-front to the queue, into SQL, and to Complete.

To generate test data: `kubectl scale deployment virtual-customer virtual-worker --replicas=1`, and back to `0` afterwards.

## CI/CD

Each component I built or changed has its own repository and GitHub Actions pipeline with four jobs:

1. **Build** — builds the Docker image and pushes it with a test tag.
2. **Test** — placeholder for integration tests.
3. **Release** — tags the tested image as `v1` and pushes it to Docker Hub.
4. **Deploy** — runs `kubectl set image` and a rollout on `bestbuy-aks`, then checks the rollout.

The pipelines use the secrets `DOCKER_USERNAME`, `DOCKER_PASSWORD` (a Docker Hub access token) and `KUBE_CONFIG_DATA`, and the variables `DOCKER_IMAGE_NAME`, `DEPLOYMENT_NAME` and `CONTAINER_NAME`. Links to a successful run of each pipeline are in the [component table](#components).

## Starter code and what I changed

The starting point was the course's Lab 8 **Algonquin Pet Store (On Steroids)**, based on Microsoft's AKS Store Demo.

| Component | Changes |
| --- | --- |
| makeline-service | New Azure SQL repository (`sqldb.go`, one transaction per order); new Service Bus receiver (`servicebus.go`, saves before completing a message, dead-letters unreadable messages, opens a fresh connection per fetch); timestamps; RabbitMQ and MongoDB code paths no longer used |
| order-service | Sends to Service Bus with workload identity instead of RabbitMQ; stamps `placedAt` on the server |
| product-service | Pet products replaced with 10 Best Buy Canada electronics (prices in CAD from bestbuy.ca, 11 Dec 2026; descriptions written by me) |
| store-front, store-admin | Best Buy branding: logo, navy colours, page titles, product illustrations; store-front background |
| All pipelines | First build works without a cached image (`docker pull ... \|\| echo ...`) |
| Deployment Files | RabbitMQ and MongoDB removed; ConfigMap, workload identity service accounts, longer makeline-service startup probe; ai-service and simulators at 0 replicas |
| New | `database/schema.sql`, `analytics/` queries, `assets/` architecture diagram, `AKS-SETUP.md` |

Unchanged starter components: virtual-customer, virtual-worker and ai-service.

The product illustrations and the "BEST BUY" logo are simple drawings made for this prototype; they are not Best Buy's own logo or product photos.

## Troubleshooting log

| # | Problem | What I tried | What the results told me / outcome |
| --- | --- | --- | --- |
| 1 | Microsoft Fabric unavailable | Free trial, a new workspace, then an F2 capacity assigned to My workspace | Fabric items (Lakehouse, Mirrored Azure SQL Database) stayed blocked by tenant settings; switched analytics to Azure Data Explorer |
| 2 | SQL server not allowed in Mexico Central | Tried to create it there | Created it in Sweden Central and kept the other services in Mexico Central |
| 3 | Windows Application Control blocked `go run` | Running makeline-service locally | Unsigned Go binaries can't run on my PC; tested makeline-service in Azure Cloud Shell |
| 4 | Cloud Shell timeouts and lost files | Re-running after restarts | The session had no storage account; re-cloned from GitHub and kept variables in `env.sh` |
| 5 | Cloud Shell's built-in identity couldn't get Service Bus tokens | Local test of makeline-service | Set `AZURE_TOKEN_CREDENTIALS=AzureCLICredential` so local runs use `az login`; left unset in AKS |
| 6 | `Standard_D2s_v3` refused for the AKS node | Creating the cluster | The student subscription doesn't allow it in Mexico Central; used `Standard_B2s_v2` |
| 7 | makeline-service not ready after start-up | Read its logs | Azure SQL returned error 40613 for about 55 s while the serverless database resumed; the retry loop handled it, and the startup probe was raised to 180 s |
| 8 | Images tagged `v1`, not `lab8` | Checked Docker Hub | The pipelines push `v1`, so the YAML uses that tag |
| 9 | First pipeline run of a new image name would fail | Read the workflow | The Build job pulls the previous image as a cache, which didn't exist yet; made the pull optional |
| 10 | Deploy job failed with "no such host" | Read the job log | The cluster was stopped, so its API server address didn't resolve; re-ran Deploy after starting it |
| 11 | Simulator orders stuck in the queue with no error | Compared virtual-worker, makeline-service and queue counts | makeline-service reused one Service Bus connection, which Service Bus drops after about 10 idle minutes, and reconnecting didn't fit in the 3-second receive window. Changed makeline-service to open a fresh connection per fetch; orders flowed again, and a test after 30 idle minutes passed. One message reached the dead-letter queue from the repeated timed-out deliveries. |

## Use of generative AI

_TODO: check the course policy and adjust this section._

I used Claude (Anthropic) as an assistant during this project: to plan the work, explain Azure and Kubernetes concepts, draft and review code changes (makeline-service, order-service), the Kubernetes manifests, the analytics queries, the deployment guide and this README, and to draw the architecture diagram and product illustrations. I reviewed, ran and tested all of it myself on my own Azure subscription, and the decisions, testing and troubleshooting are my own.

Citation: Anthropic. (2026). *Claude* [Large language model]. https://claude.ai
