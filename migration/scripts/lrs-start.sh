#!/usr/bin/env bash
# Option B (Log Replay Service): start continuous restore on MI from the LRS folder.
# Prereq: 06_lrs_backup_full.sql has run and 07_lrs_backup_log.sql is scheduled every 15 min on-prem.
#   ./lrs-start.sh
source "$(dirname "$0")/lib.sh"
load_env; require RESOURCE_GROUP MI_NAME DB_NAME STORAGE_ACCOUNT CONTAINER
az_login_check

LRS_URI="$(container_url)/lrs/${DB_NAME}"
log "Starting LRS (continuous mode) for ${DB_NAME} from ${LRS_URI} using the MI managed identity"
az sql midb log-replay start \
  --resource-group "${RESOURCE_GROUP}" --managed-instance "${MI_NAME}" --name "${DB_NAME}" \
  --storage-uri "${LRS_URI}" --storage-identity ManagedIdentity --no-wait

log "Check progress with: az sql midb log-replay show -g ${RESOURCE_GROUP} --mi ${MI_NAME} -n ${DB_NAME} -o table"
log "The database stays in RESTORING state (read-only for nobody) until lrs-complete.sh is run at cutover."
