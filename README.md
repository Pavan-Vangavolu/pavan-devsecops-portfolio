# DevSecOps Portfolio Platform

My portfolio site, built as a small microservices platform instead of a
static page. The frontend has four sections (profile, skills, experience,
projects) and each one is served by its own backend service running in its
own pod. Data comes from PostgreSQL.

Live demo: _will add the URL once deployed on AKS_

## Stack

- Frontend: HTML/CSS/JS + NGINX (unprivileged image)
- Backend: FastAPI, one codebase, `SERVICE_ROLE` decides which section a
  pod serves (profile / skills / experience / projects)
- DB: PostgreSQL (StatefulSet + PVC), seeded by a Job from `seed.json`
- Kubernetes: Helm chart, NGINX Ingress, HPA, NetworkPolicies,
  Pod Security Standards (restricted)
- CI: GitHub Actions — GitLeaks, pytest, pip-Audit, SonarQube, Trivy
  (config + image), SBOM with Syft, Cosign keyless signing, images pushed
  to GHCR (and ACR when configured)
- CD: ArgoCD syncs the Helm chart from this repo; CI bumps the image tag
  in `values.yaml` after a successful build
- Admission: Kyverno policies (resource limits, non-root, no `:latest`,
  Cosign signature verification)
- Secrets: Sealed Secrets, so the DB password can live in Git encrypted
- DAST: OWASP ZAP baseline scan against the deployed URL
- Infra: Terraform for Azure — AKS, ACR, VNet/NSG, Key Vault,
  Log Analytics, budget alert

## Layout

```
frontend/     static site + nginx
backend/      FastAPI service, seed data, tests
helm/         chart for the whole app
terraform/    Azure infra
policies/     Kyverno policies
gitops/       ArgoCD application, Argo Rollouts canary example
k8s/          namespace, quotas, sealed secret notes
monitoring/   Prometheus ServiceMonitor
docs/         deployment notes and demo walkthrough
```

## Images

CI builds and pushes on every merge to `main`:

- `ghcr.io/pavan-vangavolu/portfolio-backend:<git-sha>`
- `ghcr.io/pavan-vangavolu/portfolio-frontend:<git-sha>`

Manual build:

```bash
docker build -t portfolio-backend:local ./backend
docker build -t portfolio-frontend:local ./frontend
```

## Deploy

Full steps are in [docs/DEPLOYMENT_GUIDE.md](docs/DEPLOYMENT_GUIDE.md).
Short version:

```bash
cd terraform/azure
cp terraform.tfvars.example terraform.tfvars   # set budget alert email
terraform init && terraform plan && terraform apply
az aks get-credentials -g rg-pavan-portfolio -n aks-pavan-portfolio
kubectl apply -f k8s/namespace.yaml
# create the sealed DB secret first (k8s/sealed-secret.README.md)
helm upgrade --install portfolio helm/portfolio -n portfolio
kubectl get ingress -n portfolio
```

## Notes / TODO

- Single AKS node and in-cluster Postgres to keep the demo cheap; managed
  Postgres Flexible Server is the prod choice.
- HTTP for now. Add a domain + cert-manager for TLS.
- Kyverno policies start in Audit mode, move to Enforce after checking
  PolicyReports.
