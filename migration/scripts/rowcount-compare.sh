#!/usr/bin/env bash
# Exact per-table row counts on source (frozen) vs target. Any difference fails the cutover gate.
#   ./rowcount-compare.sh
source "$(dirname "$0")/lib.sh"
load_env; require ONPREM_SQL MI_FQDN DB_NAME
need_cmd sqlcmd diff; az_login_check

src="${LOG_DIR}/rowcounts_source_${RUN_ID}.txt"; dst="${LOG_DIR}/rowcounts_target_${RUN_ID}.txt"
log "Counting rows on source ${ONPREM_SQL}"
sql_onprem -d "${DB_NAME}" -h -1 -W -s'|' -i "${SQL_DIR}/04_rowcounts.sql" | sed '/^$/d' > "$src"
log "Counting rows on target ${MI_FQDN}"
sql_mi -d "${DB_NAME}" -h -1 -W -s'|' -i "${SQL_DIR}/04_rowcounts.sql" | sed '/^$/d' > "$dst"

log "Tables: source=$(wc -l < "$src") target=$(wc -l < "$dst")"
if diff -u "$src" "$dst" > "${LOG_DIR}/rowcounts_diff_${RUN_ID}.txt"; then
  log "PASS: every table matches exactly"
else
  cat "${LOG_DIR}/rowcounts_diff_${RUN_ID}.txt"
  die "FAIL: row counts differ (was SonarQube fully stopped on-prem before the final backup?)"
fi
