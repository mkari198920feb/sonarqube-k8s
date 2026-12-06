#!/usr/bin/env bash
# Guided production cutover. Each phase stops for operator confirmation and writes to the run log.
#   ./cutover.sh --option A            # offline backup/restore (downtime = backup + restore + reindex)
#   ./cutover.sh --option B            # Log Replay Service already running (downtime = tail log + reindex)
# Pre-reqs: rehearsal signed off, change approved, DNS TTL lowered to 300s >= 24h ago,
#   Azure search nodes + platform Healthy in ArgoCD, applicationNodes.replicaCount = 0 in values-prod.yaml.
source "$(dirname "$0")/lib.sh"
load_env; need_cmd ssh curl jq sqlcmd az
OPTION=""
[[ "${1:-}" == "--option" ]] && OPTION="${2:-}"
[[ "$OPTION" == "A" || "$OPTION" == "B" ]] || die "usage: $0 --option A|B"
az_login_check

phase() { echo; log "=================== $* ==================="; }

phase "0. Go/no-go"
log "Option ${OPTION}. On-prem: ${ONPREM_SONAR_URL}  ->  Azure: ${AZURE_SONAR_DIRECT_URL}"
confirm "Change approved, comms sent, rollback owner on the bridge?"

phase "1. Freeze on-prem SonarQube"
log "Stopping app nodes first (stops new analyses/CE tasks), then search nodes"
for h in ${ONPREM_APP_HOSTS}; do log "  stop sonarqube on $h"; ssh "$h" 'sudo systemctl stop sonarqube && systemctl is-active sonarqube || true'; done
for h in ${ONPREM_SEARCH_HOSTS}; do log "  stop sonarqube on $h"; ssh "$h" 'sudo systemctl stop sonarqube && systemctl is-active sonarqube || true'; done
if curl -fsS --max-time 10 "${ONPREM_SONAR_URL}/api/system/status" >/dev/null 2>&1; then
  die "on-prem SonarQube still answering; do not continue"
fi
log "On-prem is down. Active sessions to the DB:"
sql_onprem -d master -W -Q "SET NOCOUNT ON; SELECT COUNT(*) AS sonar_sessions FROM sys.dm_exec_sessions WHERE database_id = DB_ID(N'${DB_NAME}') AND session_id <> @@SPID"
confirm "Sessions should be 0 (DBA tools aside). Proceed with the final data move?"

phase "2. Final data move"
if [[ "$OPTION" == "A" ]]; then
  "${SCRIPT_DIR}/backup-onprem.sh" --name "${DB_NAME}_final_${RUN_ID}"
  "${SCRIPT_DIR}/restore-mi.sh"   --name "${DB_NAME}_final_${RUN_ID}" --replace
else
  log "Run the tail-log backup now (SQL Agent job or):"
  log "  sqlcmd -S ${ONPREM_SQL} ${ONPREM_SQL_AUTH} -d master -v DbName=${DB_NAME} LrsUrl=$(container_url)/lrs/${DB_NAME} -i ${SQL_DIR}/07_lrs_backup_log.sql"
  read -r -p "Paste the last_backup_name it printed: " LAST
  "${SCRIPT_DIR}/lrs-complete.sh" --last-backup-name "$LAST"
fi

phase "3. Data integrity gate"
"${SCRIPT_DIR}/rowcount-compare.sh"

phase "4. Start SonarQube on AKS"
log "Commit in Git:  gitops/values/values-prod.yaml  ->  applicationNodes.replicaCount: 2"
log "Then sync:      argocd app sync sonarqube-dce-prod   (prod has no auto-sync)"
confirm "Committed and synced?"
log "Waiting for app nodes to be Ready (first start rebuilds Elasticsearch indexes from the DB; this can take a while)"
"${SCRIPT_DIR}/smoke-test.sh" --url "${AZURE_SONAR_DIRECT_URL}" --expect-app-nodes 2 || {
  warn "Smoke test failed. Inspect: kubectl -n sonarqube logs -l sonarqube.datacenter/type=app --tail=200"
  confirm "Retry smoke test now (wait for reindex), or answer anything else to stop and decide on rollback."
  "${SCRIPT_DIR}/smoke-test.sh" --url "${AZURE_SONAR_DIRECT_URL}" --expect-app-nodes 2
}

phase "5. DNS cutover"
log "Point ${AZURE_SONAR_URL} at the Azure gateway (CNAME/A record change by DNS team)."
confirm "DNS changed?"
log "Waiting for ${AZURE_SONAR_URL} to resolve to the Azure gateway and serve ${TARGET_VERSION}"
for _ in $(seq 1 40); do
  v="$(curl -fsS --max-time 10 "${AZURE_SONAR_URL}/api/server/version" 2>/dev/null || true)"
  [[ "$v" == "${TARGET_VERSION}"* ]] && break; sleep 15
done
"${SCRIPT_DIR}/smoke-test.sh" --url "${AZURE_SONAR_URL}" --expect-app-nodes 2

phase "6. Post-cutover"
log "Trigger 2-3 known pipelines (one per main language) and confirm their analyses appear."
log "Leave on-prem servers STOPPED (do not start them: split-brain writes). Keep them for the rollback window."
log "Cutover complete. Log: ${LOG_FILE}"
