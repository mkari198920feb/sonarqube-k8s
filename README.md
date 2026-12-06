# sonarqube-k8s

SonarQube Server **Data Center Edition 2026.5 LTA** on **AKS**, backed by **Azure SQL Managed Instance**.
This repo migrates it from on-prem Linux servers and SQL Server.

The step-by-step procedure (pre-checks, build, rehearsal, upgrade hops, cutover, rollback, day-2) lives in the
runbook doc: **SonarQube DCE on Azure: Build and Migration Runbook**.

## Layout

| Path | What |
| --- | --- |
| `terraform/` | Network, SQL MI, Key Vault, migration storage, AKS (new or existing) + SonarQube node pools, workload identity, alerts |
| `gitops/argocd/` | AppProject + ApplicationSet (`sonarqube-platform-<env>`, `sonarqube-dce-<env>`) |
| `gitops/platform/` | Kustomize: namespaces/PSA, SA, Key Vault SecretProviderClass + sync, StorageClass, search-node sysctl, NetworkPolicies |
| `gitops/values/` | Helm values for `sonarqube/sonarqube-dce` 2026.5.1008 |
| `migration/sql/` | Pre-check, BACKUP/RESTORE via URL, post-restore, row counts, validation gate, Log Replay Service backups |
| `migration/scripts/` | Orchestration: collect, seed Key Vault, backup, restore, LRS, compare, smoke test, upgrade hop, cutover, rollback |
| `.github/workflows/ci.yml` | Lint/validate/template on PR, plan per env, gated apply |

## Quick start

```bash
# 1. Infra (nonprod first)
cd terraform
terraform init -backend-config=environments/backend-nonprod.hcl
terraform apply -var-file=environments/nonprod.tfvars

# 2. Fill gitops overlays/values from `terraform output`, then
kubectl apply -n argocd -f gitops/argocd/

# 3. Migration
cd migration/scripts && cp migration.env.example migration.env   # fill
./backup-onprem.sh && ./restore-mi.sh && ./rowcount-compare.sh
./smoke-test.sh --url https://<direct-test-hostname>
```

## Before the first apply

- Grep for `TODO`. Every org-specific value (subscription IDs, CIDRs, group IDs, JFrog URLs, hostnames) is marked.
- `terraform validate` / `plan` and `helm template` run in the CI lint job; open a PR and check them before applying anything.
- The MI collation in the tfvars must match the on-prem server collation. It can't be changed after the instance exists.
