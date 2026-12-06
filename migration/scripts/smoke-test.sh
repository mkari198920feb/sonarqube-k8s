#!/usr/bin/env bash
# Functional gate for a SonarQube DCE endpoint.
#   ./smoke-test.sh --url https://sonarqube-azure-direct.example.com [--expect-app-nodes 2]
#   ./smoke-test.sh --url https://sonarqube.example.com --baseline   # capture on-prem baseline before freeze
# Optional: export SONAR_TOKEN=<user token with Browse on all projects> for content checks.
# Optional: export SONAR_PASSCODE=... (otherwise read from Key Vault sonar-monitoring-passcode).
source "$(dirname "$0")/lib.sh"
load_env; need_cmd curl jq

URL=""; EXPECT_APP=2; BASELINE=false
while [[ $# -gt 0 ]]; do
  case "$1" in --url) URL="${2%/}"; shift 2;; --expect-app-nodes) EXPECT_APP="$2"; shift 2;; --baseline) BASELINE=true; shift;; *) die "unknown arg $1";; esac
done
require URL
BASEFILE="${LOG_DIR}/baseline_counts.json"
fail=0; pass() { log "PASS  $*"; }; bad() { warn "FAIL  $*"; fail=$((fail+1)); }
api() { curl -fsS --max-time 30 ${SONAR_TOKEN:+-u "${SONAR_TOKEN}:"} "$URL$1"; }

counts() {
  jq -n --argjson p "$(api '/api/projects/search?ps=1' | jq '.paging.total')" \
        --argjson u "$(api '/api/users/search?ps=1' | jq '.paging.total')" \
        --argjson q "$(api '/api/qualitygates/list' | jq '.qualitygates | length')" \
        --argjson r "$(api '/api/qualityprofiles/search' | jq '.profiles | length')" \
        '{projects:$p, users:$u, quality_gates:$q, quality_profiles:$r}'
}

if $BASELINE; then
  require SONAR_TOKEN
  counts | tee "$BASEFILE"; log "Baseline saved to $BASEFILE"; exit 0
fi

status="$(api /api/system/status | jq -r .status)"
[[ "$status" == "UP" ]] && pass "system status UP" || bad "system status = $status (DB_MIGRATION_NEEDED => run upgrade-hop.sh)"

ver="$(api /api/server/version)"
[[ "$ver" == "${TARGET_VERSION}"* ]] && pass "version $ver" || bad "version $ver != ${TARGET_VERSION}"

PASSCODE="${SONAR_PASSCODE:-}"
if [[ -z "$PASSCODE" ]]; then az_login_check >/dev/null; PASSCODE="$(kv_get sonar-monitoring-passcode)"; fi
health="$(curl -fsS --max-time 30 -H "X-Sonar-Passcode: ${PASSCODE}" "$URL/api/system/health")"
[[ "$(jq -r .health <<<"$health")" == "GREEN" ]] && pass "cluster health GREEN" || bad "cluster health $(jq -c '{health,causes}' <<<"$health")"
apps="$(jq '[.nodes[]? | select(.type=="APPLICATION")] | length' <<<"$health")"
search="$(jq '[.nodes[]? | select(.type=="SEARCH")] | length' <<<"$health")"
[[ "$apps" -ge "$EXPECT_APP" ]] && pass "application nodes: $apps" || bad "application nodes: $apps (< $EXPECT_APP)"
[[ "$search" -eq 3 ]] && pass "search nodes: 3" || bad "search nodes: $search (DCE needs 3)"

if [[ -n "${SONAR_TOKEN:-}" ]]; then
  [[ "$(api /api/authentication/validate | jq -r .valid)" == "true" ]] && pass "existing token authenticates (DB tokens migrated)" || bad "token rejected"
  ce="$(api /api/ce/activity_status)"
  pass "compute engine queue: $(jq -c . <<<"$ce")"
  [[ "$(jq '.failing' <<<"$ce")" -eq 0 ]] || warn "CE has failing tasks (check after first scans)"
  now="$(counts)"; log "current counts: $(jq -c . <<<"$now")"
  if [[ -f "$BASEFILE" ]]; then
    if [[ "$(jq -S . "$BASEFILE")" == "$(jq -S . <<<"$now")" ]]; then pass "content counts match on-prem baseline"
    else bad "counts differ from baseline $(jq -c . "$BASEFILE")"; fi
  fi
else
  warn "SONAR_TOKEN not set: skipped authentication/content checks"
fi

[[ $fail -eq 0 ]] && log "SMOKE TEST PASSED" || die "SMOKE TEST FAILED ($fail check(s))"
