# Demo Walkthrough (10 minutes)

## Before the interview
- Cluster running and site URL verified (never depend on venue Wi-Fi for Azure).
- Browser tabs open: live site, GitHub repo, Actions run (green), ArgoCD app, Azure portal resource group.
- Terminal ready with `kubectl get pods -n portfolio`.

## The demo flow
1. **Site (1 min):** "Each icon is a separate microservice pod." Click
   Personal → Skills → Experience → Projects. Point at *Served by pod …*.
2. **Pods (1 min):** `kubectl get pods,svc,ingress -n portfolio` — frontend,
   four backends, PostgreSQL, seed job. "Ingress routes /api/skills only to
   skills-service; backends and DB are never public."
3. **Pipeline (3 min):** open a green Actions run. Walk the gates in order:
   GitLeaks → tests + pip-Audit → SonarQube quality gate → Trivy config →
   Docker build → Trivy image scan → SBOM → Cosign keyless sign → tag bump
   commit. "A HIGH CVE or a leaked secret blocks merge/push — shift-left."
4. **GitOps (2 min):** ArgoCD app Synced/Healthy. "Git is the source of
   truth; I changed a skill in seed.json, merged, and ArgoCD rolled it out.
   Rollback is git revert." Optionally show self-heal: scale a deployment
   manually, watch ArgoCD revert it.
5. **Deployment security (2 min):** Kyverno policies + PolicyReport;
   `kubectl run bad --image=nginx:latest -n portfolio` → denied (Enforce).
   Show the sealed secret file in Git: "ciphertext only; the cluster holds
   the key." Mention NetworkPolicy default-deny and PSS restricted.
6. **Cloud (1 min):** Azure portal: AKS, ACR, VNet/NSG, Key Vault, budget
   alert — "all Terraform, one resource group, destroy stops spend."
   Close with production upgrades (managed PostgreSQL, TLS/WAF, private
   AKS) to show judgement about demo vs production.

## Questions you should expect (one-line answers)
- *Why four services for static data?* "To prove the platform pattern —
  independent deploy/scale/policy per service; data happens to be small."
- *How do secrets reach pods?* "Sealed Secrets: encrypted in Git, decrypted
  only by the in-cluster controller, injected as env from a K8s Secret."
- *How do you know the running image is the scanned image?* "Immutable SHA
  tag + Cosign signature verified by Kyverno at admission."
- *What blocks a bad release?* "Quality gates in CI, Trivy gates before
  push, Kyverno at admission, ZAP DAST after deploy, canary analysis with
  Argo Rollouts for progressive delivery."
- *Cost?* "One small node, budget alerts, terraform destroy after demo."
