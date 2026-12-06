#!/usr/bin/env bash
# Triggers and follows SonarQube's database schema migration after a newer version has been deployed on
# top of an older database (each LTA hop: e.g. 9.9 -> 2025.1 -> 2026.1 -> 2026.5).
#   ./upgrade-hop.sh --url https://sonarqube-azure-direct.example.com --expect 2026.1
source "$(dirname "$0")/lib.sh"
load_env; need_cmd curl jq

URL=""; EXPECT=""
while [[ $# -gt 0 ]]; do
  case "$1" in --url) URL="${2%/}"; shift 2;; --expect) EXPECT="$2"; shift 2;; *) die "unknown arg $1";; esac
done
require URL EXPECT

log "Waiting for the new version to report status"
for _ in $(seq 1 120); do
  st="$(curl -fsS --max-time 10 "$URL/api/system/status" 2>/dev/null | jq -r .status || true)"
  [[ -n "$st" && "$st" != "STARTING" ]] && break; sleep 15
done
ver="$(curl -fsS "$URL/api/server/version")"
[[ "$ver" == "$EXPECT"* ]] || die "server reports $ver, expected $EXPECT (is the right image deployed?)"
log "Server $ver status=$st"

case "$st" in
  UP) log "No migration needed."; exit 0;;
  DB_MIGRATION_NEEDED) log "Triggering DB migration"; curl -fsS -X POST "$URL/api/system/migrate_db" | jq -c .;;
  DB_MIGRATION_RUNNING) log "Migration already running";;
  *) die "unexpected status $st";;
esac

start=$(date +%s)
while true; do
  m="$(curl -fsS "$URL/api/system/db_migration_status" | jq -r .state)"
  case "$m" in
    MIGRATION_SUCCEEDED|NO_MIGRATION) log "Migration finished ($m) in $(( ($(date +%s)-start)/60 )) min"; break;;
    MIGRATION_FAILED) die "Migration FAILED: check app-node logs (kubectl logs -n sonarqube -l sonarqube.datacenter/type=app)";;
    *) log "  $m ..."; sleep 30;;
  esac
done
log "Hop to $EXPECT done. Elasticsearch reindex continues in the background; wait for health GREEN before the next hop."
