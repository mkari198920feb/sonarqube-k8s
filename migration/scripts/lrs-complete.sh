#!/usr/bin/env bash
# Option B cutover: after on-prem SonarQube is stopped and the tail-log backup (07) has been taken,
# tell LRS which file is last; MI applies it and brings the database ONLINE. Then post-restore + validation.
#   ./lrs-complete.sh --last-backup-name sonarqube_log_20261206T013000.trn
source "$(dirname "$0")/lib.sh"
load_env; require RESOURCE_GROUP MI_NAME DB_NAME KEY_VAULT MI_ADMIN_LOGIN SOURCE_DB_USER EXPECTED_COLLATION
need_cmd sqlcmd; az_login_check

[[ "${1:-}" == "--last-backup-name" && -n "${2:-}" ]] || die "usage: $0 --last-backup-name <file.trn>"
LAST="$2"

log "Waiting until LRS has picked up ${LAST}"
for _ in $(seq 1 60); do
  status="$(az sql midb log-replay show -g "${RESOURCE_GROUP}" --mi "${MI_NAME}" -n "${DB_NAME}" -o json)"
  echo "$status" | grep -q "\"${LAST}\"" && break
  log "  last restored: $(echo "$status" | grep -o '"lastRestoredFileName": *"[^"]*"' || echo n/a)"; sleep 20
done

confirm "Complete LRS with ${LAST}? The database becomes read-write on MI and no more logs can be applied."
start=$(date +%s)
az sql midb log-replay complete -g "${RESOURCE_GROUP}" --mi "${MI_NAME}" -n "${DB_NAME}" --last-backup-name "${LAST}"

until [[ "$(sql_mi -d master -h -1 -W -Q "SET NOCOUNT ON; SELECT state_desc FROM sys.databases WHERE name=N'${DB_NAME}'" | xargs)" == "ONLINE" ]]; do
  log "  waiting for ONLINE..."; sleep 15
done
log "Database ONLINE after $(( $(date +%s) - start ))s"

SONAR_DB_USER="$(kv_get sonar-db-username)"
export SonarDbPassword; SonarDbPassword="$(kv_get sonar-db-password)"
sql_mi -d master -i "${SQL_DIR}/03_post_restore.sql" \
  -v DbName="${DB_NAME}" SonarDbUser="${SONAR_DB_USER}" SourceDbUser="${SOURCE_DB_USER}" MiAdminLogin="${MI_ADMIN_LOGIN}"
unset SonarDbPassword
sql_mi -d master -i "${SQL_DIR}/05_validate_target.sql" \
  -v DbName="${DB_NAME}" SonarDbUser="${SONAR_DB_USER}" ExpectedCollation="${EXPECTED_COLLATION}"
log "LRS cutover complete. Next: ./rowcount-compare.sh"
