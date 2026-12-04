# Cloud Resume on Azure

[![Back end](https://github.com/TarikGriggs96/azure-resume/actions/workflows/backend.yml/badge.svg)](https://github.com/TarikGriggs96/azure-resume/actions/workflows/backend.yml)
[![Front end](https://github.com/TarikGriggs96/azure-resume/actions/workflows/frontend.yml/badge.svg)](https://github.com/TarikGriggs96/azure-resume/actions/workflows/frontend.yml)

My resume as a live website on Azure, with a serverless visitor counter, infrastructure as code, and a CI/CD pipeline that deploys on every push.

**Live site: [www.tarikgriggs.com](https://www.tarikgriggs.com)**

Built as my take on the [Cloud Resume Challenge (Azure)](https://cloudresumechallenge.dev/docs/the-challenge/azure/).

---

## Architecture

```mermaid
flowchart LR
    visitor([Visitor's browser])

    subgraph cf[Cloudflare]
        dns[DNS + HTTPS proxy<br/>apex redirects to www]
    end

    subgraph rg[Azure resource group: rg-tgresume-prod-eus2]
        site[Storage static website<br/>sttgresumeprodeus2]
        func[Azure Function, Python 3.11<br/>func-tgresume-prod-eus2]
        cosmos[(Cosmos DB, Table API<br/>serverless, table: visitors)]
        appi[Application Insights<br/>+ Log Analytics]
    end

    subgraph gh[GitHub]
        repo[This repo]
        actions[GitHub Actions]
    end

    visitor -->|HTTPS| dns
    dns -->|HTML, CSS, JS| site
    visitor -->|GET /api/visitors| func
    func -->|read + increment count| cosmos
    func -.->|logs and metrics| appi

    repo --> actions
    actions -->|OIDC sign-in, upload site| site
    actions -->|OIDC sign-in, Bicep + code deploy| func
    actions -->|purge cache| dns
```

**How a visit works**

1. The browser asks for `www.tarikgriggs.com`. Cloudflare answers with HTTPS and serves the page from its cache or from the Azure Storage static website.
2. When the page loads, `main.js` calls the Function's `/api/visitors` endpoint.
3. The Function reads the count from the `visitors` table in Cosmos DB, adds one, saves it, and returns the new number as JSON.
4. The page shows the count. CORS on the Function only allows requests from `https://www.tarikgriggs.com`.

---

## Tech stack

| Area | What I used | Why |
|---|---|---|
| Front end | HTML, CSS, JavaScript | A plain static site is fast and costs almost nothing to host. |
| Hosting | Azure Storage static website | Serves files straight from the `$web` blob container with no server to manage. |
| HTTPS, DNS, CDN | Cloudflare (free plan) | Free TLS and caching for a custom domain. Azure CDN classic is being retired and Front Door costs about $35 a month. |
| API | Azure Functions (Python 3.11, Flex Consumption) | Serverless, so it scales to zero and I pay per request. |
| Database | Azure Cosmos DB for Table, serverless | A key/value store is enough for one counter, and serverless means no idle cost. |
| Monitoring | Application Insights + Log Analytics | Request logs, failures, and response times for the API. |
| Infrastructure as code | Bicep | Azure's native IaC language. One file rebuilds the whole back end. |
| Testing | pytest | Five unit tests for the counter logic, run before every deploy. |
| CI/CD | GitHub Actions with OIDC | Deploys on push to `main` with no Azure passwords stored in GitHub. |
| Cost control | Azure budget alert ($10/month) | Emails me before spending gets out of hand. |

---

## Repo layout

```
azure-resume/
├── frontend/              The website: index.html, styles.css, main.js (calls the API), resume PDF
├── backend/
│   ├── api/               Azure Function app: function_app.py (HTTP trigger), counter.py (logic)
│   └── tests/             pytest tests for the counter
├── infra/
│   └── main.bicep         Back-end infrastructure: Function, Cosmos DB, storage, App Insights
├── .github/workflows/
│   ├── backend.yml        Test, deploy Bicep, deploy Function, smoke test
│   └── frontend.yml       Upload site to Storage, purge Cloudflare cache, check site is up
├── setup-cosmos.sh        One-time Azure CLI setup for Cosmos DB (before Bicep took over)
└── setup-github-oidc.sh   One-time setup of the app registration and federated credential for OIDC
```

---

## CI/CD

Two workflows, each triggered only by changes to its own part of the repo.

**Back end** (`.github/workflows/backend.yml`) runs when `backend/` or `infra/` changes.

1. **Test:** installs dependencies, runs `pytest`, and checks that `main.bicep` compiles.
2. **Deploy** (only if every test passed, and never on pull requests):
   - signs in to Azure with OIDC
   - runs `az deployment group create` with `infra/main.bicep`
   - deploys the Function code
   - calls the live API as a smoke test

Pull requests only run the test job, so broken code is caught before it reaches `main`.

**Front end** (`.github/workflows/frontend.yml`) runs when `frontend/` changes.

1. Signs in to Azure with OIDC.
2. Uploads `frontend/` to the `$web` container.
3. Purges the Cloudflare cache so visitors see the change right away.
4. Checks that `https://www.tarikgriggs.com` responds.

---

## Security choices

- **No stored cloud passwords.** GitHub Actions signs in to Azure with **OpenID Connect**. GitHub issues a short-lived token, and Azure trusts it through a federated credential that only accepts the `main` branch of this repo. The GitHub secrets hold IDs (client, tenant, subscription), not a password or key.
- **Least privilege.** The deployment identity has Contributor on this one resource group and Storage Blob Data Contributor on the site's storage account, nothing at the subscription level.
- **Keys stay out of Git.** Bicep reads the Cosmos DB connection string with `listKeys()` at deploy time and puts it straight into the Function's app settings. `local.settings.json` is in `.gitignore`.
- **A real lesson:** early on I put a Cosmos DB key in an example settings file. GitHub push protection blocked the push. I removed it from the commit, **rotated the key in Azure** so the leaked value was useless, and moved to the `listKeys()` approach above.
- **Locked-down API.** CORS on the Function only allows the resume site's origin.
- **Scoped Cloudflare token.** The cache purge uses an API token limited to cache purge on one zone, with a one-year expiry.

---

## What I learned

- **Infrastructure as code pays off.** After writing `main.bicep`, I rebuilt the whole back end in a throwaway resource group to prove it worked, then deleted it. Clicking through the portal can't give you that confidence.
- **OIDC beats secrets.** Federated credentials removed the risk of a leaked service principal password, and I learned how the trust between GitHub and Microsoft Entra ID works.
- **Read the error code.** A 404 from Cloudflare's purge API turned out to be a wrong zone ID, not a bad token. Small details matter in pipelines.
- **Serverless economics.** Cosmos DB serverless plus Flex Consumption Functions keeps this project at a few cents a month, and a budget alert guards the rest.
- **CORS and caching.** Getting the browser, CDN, and API to agree taught me how HTTP headers really behave in production.
- **Agile for a solo project.** I planned the work as epics and two-week sprints, which kept each piece small enough to finish and test.

---

## Run the tests locally

```bash
cd backend
pip install -r tests/requirements.txt
python -m pytest tests -v
```

## Contact

Tarik Griggs · [www.tarikgriggs.com](https://www.tarikgriggs.com) · [GitHub](https://github.com/TarikGriggs96)
