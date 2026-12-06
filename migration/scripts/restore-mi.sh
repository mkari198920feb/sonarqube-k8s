#!/usr/bin/env bash
# Option A: restore the striped backup on SQL MI, wait for completion, then run post-restore + validation gates.
#   ./restore-mi.sh [--name <backup name>] [--replace]
#   --replace drops an existing database on MI first (rehearsals only; asks for confirmation)
source "$(dirname "$0")/lib.sh"
load_env; require MI_FQDN DB_NAME KEY_VAULT MI_ADMIN_LOGIN SOURCE_DB_USER EXPECTED_COLLATION
need_cmd sqlcmd; az_login_check

BACKUP_NAME="$(cat "${LOG_DIR}/last_backup_name" 2>/dev/null || true)"; REPLACE=false
while [[ $# -gt 0 ]]; do
  case "$1" in --name) BACKUP_NAME="$2"; shift 2;; --replace) REPLACE=true; shift;; *) die "unknown arg $1";; esac
done
require BACKUP_NAME

exists="$(sql_mi -d master -h -1 -W -Q "SET NOCOUNT ON; SELECT COUNT(*) FROM sys.databases WHERE name=N'${DB_NAME}'" | tr -d '[:space:]')"
if [[ "$exists" == "1" ]]; then
  $REPLACE || die "${DB_NAME} already exists on ${MI_FQDN}. Use --replace for a rehearsal re-run."
  confirm "DROP database ${DB_NAME} on ${MI_FQDN}?"
  sql_mi -d master -Q "DROP DATABASE [${DB_NAME}]"
  log "Dropped existing ${DB_NAME}"
fi

log "Submitting restore of ${BACKUP_NAME}"
start=$(date +%s)
sql_mi -d master -i "${SQL_DIR}/02_restore_on_mi.sql" \
  -v DbName="${DB_NAME}" ContainerUrl="$(container_url)" BackupName="${BACKUP_NAME}"

log "Polling restore progress (sys.dm_operation_status)"
while true; do
  row="$(sql_mi -d master -h -1 -W -s'|' -Q "SET NOCOUNT ON;
    SELECT TOP 1 state_desc, percent_complete, ISNULL(error_desc,'') FROM sys.dm_operation_status
    WHERE major_resource_id = N'${DB_NAME}' AND operation = N'DATABASE RESTORE' ORDER BY start_time DESC")"
  state="$(cut -d'|' -f1 <<<"$row" | xargs)"; pct="$(cut -d'|' -f2 <<<"$row" | xargs)"
  case "$state" in
    COMPLETED) log "Restore COMPLETED in $(( ($(date +%s) - start) / 60 )) min"; break;;
    FAILED|CANCELLED) die "Restore ${state}: $(cut -d'|' -f3 <<<"$row")";;
    *) log "  state=${state:-PENDING} ${pct:-0}%"; sleep 30;;
  esac
done

log "Running post-restore (login, user mapping, RCSI, ownership, stats)"
SONAR_DB_USER="$(kv_get sonar-db-username)"
export SonarDbPassword; SonarDbPassword="$(kv_get sonar-db-password)"   # env scripting variable, not argv
sql_mi -d master -i "${SQL_DIR}/03_post_restore.sql" \
  -v DbName="${DB_NAME}" SonarDbUser="${SONAR_DB_USER}" SourceDbUser="${SOURCE_DB_USER}" MiAdminLogin="${MI_ADMIN_LOGIN}"
unset SonarDbPassword

log "Validation gate"
sql_mi -d master -i "${SQL_DIR}/05_validate_target.sql" \
  -v DbName="${DB_NAME}" SonarDbUser="${SONAR_DB_USER}" ExpectedCollation="${EXPECTED_COLLATION}"
log "Restore pipeline finished. Next: ./rowcount-compare.sh"
