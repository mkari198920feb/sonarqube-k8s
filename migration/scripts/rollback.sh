#!/usr/bin/env bash
# Roll back to on-prem. Valid until the rollback window closes. Data written in Azure after cutover
# is NOT carried back (analyses can be re-run by CI); decide with the service owner before running.
#   ./rollback.sh
source "$(dirname "$0")/lib.sh"
load_env; need_cmd ssh curl jq

log "Rollback: Azure -> on-prem (${ONPREM_SONAR_URL})"
confirm "Rollback approved by the change owner? Analyses submitted to Azure since cutover will be lost."

log "1. Stop Azure app nodes: set applicationNodes.replicaCount: 0 in gitops/values/values-prod.yaml, commit, then:"
log "     argocd app sync sonarqube-dce-prod"
confirm "Azure app nodes scaled to 0 (kubectl -n sonarqube get deploy shows 0/0)?"

log "2. Start on-prem: search nodes first, then app nodes"
for h in ${ONPREM_SEARCH_HOSTS}; do log "  start on $h"; ssh "$h" 'sudo systemctl start sonarqube'; done
sleep 60
for h in ${ONPREM_APP_HOSTS}; do log "  start on $h"; ssh "$h" 'sudo systemctl start sonarqube'; done

log "3. Waiting for on-prem to report UP"
for _ in $(seq 1 80); do
  st="$(curl -fsS --max-time 10 "${ONPREM_SONAR_URL%/}/api/system/status" 2>/dev/null | jq -r .status || true)"
  [[ "$st" == "UP" ]] && break; sleep 15
done
[[ "$st" == "UP" ]] || die "on-prem did not come UP (status=${st:-none}); check /opt/sonarqube/logs on app nodes"
log "On-prem UP"

log "4. Revert DNS for ${AZURE_SONAR_URL} to the on-prem load balancer (DNS team). TTL is 300s."
log "5. If LRS (Option B) was used, the on-prem log chain continues as normal; re-enable the regular DBA log backup job."
log "Rollback complete. Record the reason and timeline in the change ticket."
