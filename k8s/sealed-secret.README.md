# Sealed Secrets — how the DB password reaches Git safely

The chart expects an existing Secret `portfolio-db` in namespace `portfolio`
with keys `POSTGRES_PASSWORD` and `DATABASE_URL`. Never commit a plaintext
Secret. Instead, encrypt it with the cluster's Sealed Secrets controller:

```bash
# 1. Install controller + kubeseal (see docs/RUNBOOK.md step 6)
# 2. Generate a strong password locally (do not paste it in chat/Git)
PW=$(openssl rand -base64 24)
kubectl create secret generic portfolio-db -n portfolio \
  --from-literal=POSTGRES_PASSWORD="$PW" \
  --from-literal=DATABASE_URL="postgresql://portfolio:${PW}@db:5432/portfolio" \
  --dry-run=client -o yaml > /tmp/portfolio-db.yaml

# 3. Seal it: only this cluster's controller can decrypt the result
kubeseal --format yaml < /tmp/portfolio-db.yaml > k8s/sealed-secret.yaml
rm /tmp/portfolio-db.yaml

# 4. Commit k8s/sealed-secret.yaml and apply it (or let ArgoCD sync it)
kubectl apply -f k8s/sealed-secret.yaml
```

The committed `sealed-secret.yaml` is ciphertext tied to this cluster;
rotating the password = repeat the steps and restart the deployments.
