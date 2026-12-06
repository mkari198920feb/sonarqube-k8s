#!/usr/bin/env bash
# Option A: full COPY_ONLY backup from on-prem straight to the Azure container (BACKUP TO URL), then VERIFYONLY.
#   ./backup-onprem.sh [--name sonarqube_full_<stamp>]
source "$(dirname "$0")/lib.sh"
load_env; require ONPREM_SQL DB_NAME STORAGE_ACCOUNT CONTAINER
need_cmd sqlcmd; az_login_check

BACKUP_NAME="${DB_NAME}_full_${RUN_ID}"
[[ "${1:-}" == "--name" ]] && BACKUP_NAME="$2"

log "Minting 6h user-delegation SAS (racwdl) for on-prem BACKUP TO URL"
SAS="$(user_delegation_sas racwdl 6)"

log "Backing up ${DB_NAME} on ${ONPREM_SQL} -> $(container_url)/${DB_NAME}/${BACKUP_NAME}_[1-4]of4.bak"
start=$(date +%s)
# Secrets go to sqlcmd as environment scripting variables, never on the command line (visible in ps)
export SasToken="${SAS}"
sql_onprem -d master -i "${SQL_DIR}/01_backup_to_url.sql" \
  -v DbName="${DB_NAME}" ContainerUrl="$(container_url)" BackupName="${BACKUP_NAME}"
unset SasToken SAS
log "Backup + verify finished in $(( ($(date +%s) - start) / 60 )) min"
echo "${BACKUP_NAME}" > "${LOG_DIR}/last_backup_name"
log "Backup name recorded in ${LOG_DIR}/last_backup_name"
