# Deployment Guide — Portfolio Platform on Azure AKS

Notes on how this project is wired and how to deploy it on Azure AKS, step by step.


## Part 1 — What the application is

A portfolio website where each icon is a real microservice:

| Icon clicked | Browser calls | Pod that answers | Data source |
|---|---|---|---|
| Personal | `GET /api/profile` | profile-service | PostgreSQL row `profile` |
| Skills | `GET /api/skills` | skills-service | PostgreSQL row `skills` |
| Experience | `GET /api/experience` | experience-service | PostgreSQL row `experience` |
| Projects | `GET /api/projects` | projects-service | PostgreSQL row `projects` |

- **Frontend** (`frontend/`): static HTML/CSS/JS served by unprivileged
  NGINX. It contains no portfolio data — everything is fetched live, and the
  UI shows which pod answered (`Served by pod profile-service-…`).
- **Backend** (`backend/`): one FastAPI codebase. The environment variable
  `SERVICE_ROLE` (profile/skills/experience/projects) decides which single
  endpoint that pod serves; other sections return 404 on that pod. This is
  the real microservice pattern: one image, many deployments, independent
  replicas, rollouts and resource limits per service.
- **Database**: PostgreSQL, one table `portfolio_sections(section_key,
  payload JSONB)`. A seed job (`backend/app/seed_db.py`, idempotent upsert)
  loads `backend/app/seed.json`. Edit the JSON, redeploy, site updates.
- **Health/metrics**: every backend exposes `/healthz` (liveness),
  `/readyz` (readiness, checks DB), `/metrics` (Prometheus).

## Part 2 — How the connections work (the wiring)

```
Developer ──git push──▶ GitHub repo
                          │  GitHub Actions CI (OIDC, no stored cloud keys)
                          ├─▶ GHCR images (signed with Cosign)
                          ├─▶ ACR images (optional, private, signed)
                          └─▶ commits new image tag to helm values (GitOps)
ArgoCD (in AKS) ──watches repo──▶ syncs Helm chart ──▶ AKS pods
Browser ──HTTP──▶ Azure LoadBalancer ──▶ NGINX Ingress ──▶ frontend pod
                                                      └──▶ /api/* service pods ──▶ PostgreSQL pod
Kyverno webhook ──intercepts every pod creation──▶ allow / audit / deny
Sealed Secrets controller ──decrypts committed ciphertext──▶ K8s Secret ──▶ pods (env)
Prometheus ──scrapes /metrics──▶ Grafana dashboards
OWASP ZAP (GitHub Actions) ──scans the public URL──▶ findings issue
```

Connection-by-connection:

1. **CI → registry**: GitHub Actions authenticates to GHCR with the built-in
   `GITHUB_TOKEN` (packages: write). For ACR it uses **OIDC federation**
   (`azure/login`) — Azure trusts tokens issued to this repo/branch, so no
   Azure password or service-principal secret is stored in GitHub.
2. **CI → Git (GitOps loop)**: after signing, CI commits the new image tag
   (the git SHA) into `helm/portfolio/values.yaml` with `[skip ci]` so it
   does not retrigger itself. Git is the single source of truth for what
   should run.
3. **ArgoCD → cluster**: ArgoCD compares Git vs cluster continuously;
   `automated.prune + selfHeal` means manual `kubectl` edits get reverted
   and deleted resources get removed. Rollback = `git revert`.
4. **Ingress → services**: path routing — `/` to frontend, `/api/<section>`
   to that section's Service (ClusterIP). Only the Ingress is public;
   backends and DB have no external exposure.
5. **Backends → DB**: `DATABASE_URL` injected from the `portfolio-db`
   Secret. NetworkPolicy allows only the four backends + seed job to reach
   port 5432; everything else is default-denied.
6. **Kyverno**: admission webhook — every Pod creation is checked for
   resource limits, non-root/non-privileged, immutable tags and (once
   enabled) a valid Cosign signature from this repo's workflow identity.
7. **Sealed Secrets**: you encrypt the DB password with the cluster's public
   key (`kubeseal`); the ciphertext is safe to commit. Only the controller
   inside that cluster holds the private key and creates the real Secret.

## Part 3 — Tool map: what, where, why (resume → evidence)

| Resume claim | Tool here | File | What it proves |
|---|---|---|---|
| Shift-left security | GitLeaks, SonarQube, pip-Audit | `.pre-commit-config.yaml`, `.github/workflows/ci.yml` | secrets/SAST/SCA gates before merge |
| Application security (DAST) | OWASP ZAP | `.github/workflows/dast.yml`, `.zap/rules.tsv` | dynamic scan of deployed site |
| Container security | Trivy + Cosign + SBOM (Syft) | `ci.yml` build-scan-sign job | scan → sign → verify chain |
| Deployment security | Kyverno | `policies/kyverno/policies.yaml` | admission policy enforcement |
| Secrets handling | Sealed Secrets | `k8s/sealed-secret.README.md` | encrypted secrets in Git |
| GitOps | ArgoCD + Helm | `gitops/argocd-application.yaml`, `helm/` | declarative CD, self-heal |
| Progressive delivery | Argo Rollouts canary | `gitops/argo-rollout-profile.example.yaml` | metric-based canary + rollback |
| IaC | Terraform | `terraform/azure/main.tf` | AKS/ACR/VNet/NSG/Key Vault as code |
| Kubernetes | AKS, HPA, PDB, NetworkPolicy, PSS | `helm/`, `k8s/namespace.yaml` | production-style workload config |
| Monitoring | Prometheus/Grafana + Log Analytics | `monitoring/`, backend `/metrics` | observability per pod |
| Cloud security posture | Azure Policy add-on, NSG, least-privilege AcrPull, budget alert | `terraform/azure/main.tf` | Azure-side guardrails (Wiz is the AWS-side tool on the resume; this is its Azure counterpart pattern) |
| CI/CD | GitHub Actions | `.github/workflows/` | Jenkins is on the resume as a skill; this project standardises on GitHub Actions |

## Part 4 — Prerequisites

Accounts: GitHub (repo owner), Azure free account, SonarCloud (free, optional
but recommended). Local tools:

```bash
git --version; docker --version; kubectl version --client
helm version; terraform version; az version; kubeseal --version; cosign version
```

**Cost control — read first.** AKS is not free-tier: one `Standard_B2ms`
node + standard LoadBalancer + Basic ACR + Log Analytics will consume free
credit every day the cluster exists. The Terraform includes a monthly budget
alert (default $50, emails at 50/80/100%). Rules: deploy → demo/screenshot →
`terraform destroy` the same day unless you are actively using it. Never
leave it running unattended for weeks. Check current Azure pricing for your
region before applying; do not trust any fixed number in a document.

## Part 5 — Build images and verify (no Docker Compose)

Images are built by CI and pushed to the container registry (GHCR, and
optionally private ACR). Manual equivalent on any Docker host:

```bash
docker build -t portfolio-backend:local ./backend
docker build -t portfolio-frontend:local ./frontend
docker run --rm -e SERVICE_ROLE=profile -p 8000:8000 portfolio-backend:local
curl localhost:8000/api/profile   # only on that same machine
```

Backend tests without Docker:

```bash
cd backend && python -m venv .venv && . .venv/bin/activate
pip install -r requirements-dev.txt
python -m pytest -q             # 4 tests
pip-audit -r requirements.txt --strict
```

Expected: all tests pass, `No known vulnerabilities found`. If pip-Audit
later flags a CVE, that is the SCA gate doing its job — bump the pin,
retest, commit (Dependabot also opens these PRs weekly).

## Part 6 — GitHub setup (one-time)

1. **Branch protection** on `main`: require PR, require status checks
   (GitLeaks, tests+SCA, Trivy config; Sonar once enabled), no force-push.
2. **SonarCloud**: import the repo, create the project, then in GitHub
   *Settings → Secrets and variables → Actions* set secret `SONAR_TOKEN`
   and variables `SONAR_PROJECT_KEY`, `SONAR_ORG`. The `sast` job activates
   automatically once `SONAR_PROJECT_KEY` exists; quality gate must pass.
3. **GHCR packages**: after the first CI run on `main`, open each package
   (portfolio-backend, portfolio-frontend) → *Package settings* → set
   visibility **Public** so AKS can pull without credentials — or use the
   private ACR path below and keep GHCR private.
4. **Optional ACR push from CI**: create an Entra app registration with a
   federated credential for subject
   `repo:Pavan-Vangavolu/pavan-devsecops-portfolio:ref:refs/heads/main`,
   grant it `AcrPush` on the registry only, and set repo variables
   `ACR_LOGIN_SERVER`, `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`,
   `AZURE_SUBSCRIPTION_ID`. Then point `helm/portfolio/values.yaml` images
   at the ACR login server. No secrets are stored — OIDC only.
5. **Site URL variable** (after deploy): set variable `SITE_URL` to the
   public URL so the weekly ZAP DAST scan targets it.

## Part 7 — Provision Azure with Terraform

```bash
az login
az account show                       # confirm the free-credit subscription
cd terraform/azure
cp terraform.tfvars.example terraform.tfvars   # set budget_alert_email (gitignored)
terraform init
terraform plan                        # READ the plan: 1 RG, VNet, NSG, ACR,
                                      # Log Analytics, Key Vault, AKS 1 node, budget
terraform apply                       # type yes only after reading the plan
terraform output                      # resource group, AKS name, ACR login server
az aks get-credentials -g rg-pavan-portfolio -n aks-pavan-portfolio
kubectl get nodes                     # 1 node Ready
```

What Terraform created and why: resource group (single delete = stop all
spend), VNet + AKS subnet + NSG (network isolation), ACR Basic with admin
disabled (pull via managed identity `AcrPull`, least privilege), Log
Analytics (Container Insights), Key Vault in RBAC mode (cloud secret store
of record), AKS Free tier with Azure CNI + Azure NetworkPolicy enforcement
and Azure Policy add-on, budget alert. If `Standard_B2ms` has no quota in
`centralindia`, change `node_vm_size`/`location` in tfvars and re-plan —
quota errors are normal on free accounts.

## Part 8 — Install cluster add-ons (in this order)

One small node: install core first, verify, then add the next. If pods stay
Pending, check `kubectl describe pod` — usually node CPU/memory; scale the
node pool or defer Prometheus/Argo Rollouts.

```bash
# 1) NGINX Ingress (creates the public LoadBalancer IP)
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx \
  -n ingress-nginx --create-namespace \
  --set controller.replicaCount=1 --set controller.resources.requests.cpu=100m

# 2) Sealed Secrets controller + kubeseal CLI (matching versions)
helm repo add sealed-secrets https://bitnami-labs.github.io/sealed-secrets
helm upgrade --install sealed-secrets sealed-secrets/sealed-secrets -n kube-system

# 3) Kyverno (admission policies)
helm repo add kyverno https://kyverno.github.io/kyverno/
helm upgrade --install kyverno kyverno/kyverno -n kyverno --create-namespace

# 4) ArgoCD (GitOps)
helm repo add argo https://argoproj.github.io/argo-helm
helm upgrade --install argocd argo/argo-cd -n argocd --create-namespace \
  --set server.service.type=ClusterIP   # access via port-forward, not public
```

## Part 9 — Deploy the application

```bash
# 1) Namespace with Pod Security Standards = restricted, quota, limit range
kubectl apply -f k8s/namespace.yaml

# 2) Create + seal the DB secret (full steps in k8s/sealed-secret.README.md)
PW=$(openssl rand -base64 24)
kubectl create secret generic portfolio-db -n portfolio \
  --from-literal=POSTGRES_PASSWORD="$PW" \
  --from-literal=DATABASE_URL="postgresql://portfolio:${PW}@db:5432/portfolio" \
  --dry-run=client -o yaml > /tmp/portfolio-db.yaml
kubeseal --format yaml < /tmp/portfolio-db.yaml > k8s/sealed-secret.yaml
rm /tmp/portfolio-db.yaml
kubectl apply -f k8s/sealed-secret.yaml
kubectl get secret portfolio-db -n portfolio    # controller decrypted it

# 3) Kyverno policies (Audit mode first)
kubectl apply -f policies/kyverno/policies.yaml

# 4a) First deploy with Helm directly (simplest), OR
helm upgrade --install portfolio helm/portfolio -n portfolio
# 4b) GitOps deploy: commit k8s/sealed-secret.yaml + values, then
kubectl apply -f gitops/argocd-application.yaml
#     (use ONE of 4a/4b to manage the release, not both)

# 5) Verify everything
kubectl get pods,svc,ingress -n portfolio
kubectl rollout status deployment/frontend -n portfolio
IP=$(kubectl get ingress portfolio -n portfolio -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
curl http://$IP/api/profile
curl http://$IP/api/skills
echo "Open http://$IP in a browser"
```

Success looks like: frontend ×2, profile ×2, skills/experience/projects ×1,
db ×1, seed job Completed; ingress ADDRESS populated (takes a few minutes);
each icon loads data and names its pod.

## Part 10 — Turn the security controls from Audit to Enforce

1. `kubectl get policyreport -n portfolio` — fix any violations first
   (there should be none for this chart; the DB image `postgres:16-alpine`
   is a mutable tag, so either pin its digest or accept the audit finding
   and document it).
2. Verify a signature manually:
   `cosign verify ghcr.io/pavan-vangavolu/portfolio-backend:<sha> --certificate-identity-regexp '.*pavan-devsecops-portfolio.*' --certificate-oidc-issuer https://token.actions.githubusercontent.com`
3. Flip `validationFailureAction: Audit` → `Enforce` in
   `policies/kyverno/policies.yaml`, commit, let ArgoCD sync, then prove it:
   `kubectl run bad --image=nginx:latest -n portfolio` must be **denied**.
   Screenshot this — it is strong interview evidence.
4. Run DAST: GitHub → Actions → *DAST - OWASP ZAP baseline* → Run workflow
   with `http://<IP>`. Fix header findings at the NGINX/Ingress layer.
5. Optional TLS: buy/point a domain at the IP, install cert-manager, set
   `ingress.host` + `ingress.tls: true` in values. Until then the site is
   HTTP — say so honestly; never put a login form on it.

## Part 11 — Day-2 operations

- **Update content**: edit `backend/app/seed.json` → PR → merge → CI builds,
  scans, signs, bumps tag → ArgoCD syncs → seed job upserts new data.
- **Update code**: same flow. Watch: `kubectl get pods -n portfolio -w`.
- **Rollback**: `git revert <bad-commit>` (GitOps) or
  `helm rollback portfolio -n portfolio`.
- **Logs**: `kubectl logs -n portfolio deploy/profile-service --tail=100`;
  cluster logs also flow to Log Analytics (Container Insights).
- **Metrics**: port-forward Prometheus/Grafana if installed
  (`kube-prometheus-stack`, apply `monitoring/servicemonitor.yaml`), or
  `kubectl port-forward -n portfolio svc/profile-service 8000` → `/metrics`.
- **Scaling proof**: `kubectl scale deploy/skills-service -n portfolio --replicas=3`
  then refresh the Skills icon — pod name changes across replicas. Frontend
  HPA scales 2→4 at 70% CPU (needs metrics-server, bundled with AKS).
- **Canary (optional)**: install Argo Rollouts, apply
  `gitops/argo-rollout-profile.example.yaml` with a real tag, watch
  `kubectl argo rollouts get rollout profile-service -n portfolio --watch`.

## Part 12 — Troubleshooting (the failures you will actually hit)

| Symptom | Likely cause | Fix |
|---|---|---|
| `ImagePullBackOff` | GHCR package private, or tag not pushed | make package public / use ACR + AcrPull; check CI run and values tag |
| Pods `Pending` | node full (add-ons + app on 1 node) | `kubectl describe pod`; defer Prometheus, or scale node pool/VM size |
| Backend `CrashLoopBackOff` | DB secret missing/wrong, DB not ready | `kubectl logs`; check `portfolio-db` secret exists; readiness handles slow DB |
| Ingress no ADDRESS | LoadBalancer provisioning/quota | wait 3–5 min; `kubectl describe ingress`; check Azure quota |
| Site loads, icons fail | NetworkPolicy or service name mismatch | `kubectl get networkpolicy -n portfolio`; curl each `/api/*` from a debug pod |
| Pod rejected by PSS | root/privileged/missing seccomp | chart already complies; check any hand-added manifests |
| Kyverno denies deploy | Enforce + unsigned/latest image | sign via CI, use SHA tag; check PolicyReport for the exact rule |
| Terraform quota error | free account limits in region | change region/VM size in tfvars; request quota increase |
| ArgoCD OutOfSync loop | manual kubectl edits vs selfHeal | change Git, not the cluster |

## Part 13 — Teardown (stop the spend)

```bash
cd terraform/azure && terraform destroy    # removes RG contents incl. AKS/ACR
az group list -o table                     # confirm rg-pavan-portfolio is gone
```

GitHub repo, GHCR images and this documentation remain — the project stays
demoable from the repo and a redeploy even with the cluster deleted.
Redeploying later is Parts 7–9 again (~15 minutes).

## Part 14 — Production upgrades

Azure Database for PostgreSQL Flexible Server (HA, backups) instead of
in-cluster DB; private AKS + Azure Firewall/WAF (Application Gateway);
domain + cert-manager TLS + HSTS; multi-node pools across zones with
cluster autoscaler; Defender for Containers / Microsoft Sentinel (and Wiz
on AWS) for posture; external-secrets from Key Vault; image digest pinning
in values; SLSA provenance attestations; backup/DR runbook. 
