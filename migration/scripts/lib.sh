#!/usr/bin/env bash
# Shared helpers for the SonarQube migration scripts. Source it; do not execute.
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC2034  # used by the scripts that source this file
SQL_DIR="$(cd "${SCRIPT_DIR}/../sql" && pwd)"
LOG_DIR="${LOG_DIR:-${SCRIPT_DIR}/../logs}"
mkdir -p "${LOG_DIR}"
RUN_ID="${RUN_ID:-$(date -u +%Y%m%dT%H%M%SZ)}"
LOG_FILE="${LOG_DIR}/$(basename "${0%.sh}")_${RUN_ID}.log"
exec > >(tee -a "${LOG_FILE}") 2>&1

ts()   { date -u +%Y-%m-%dT%H:%M:%SZ; }
log()  { printf '%s [INFO ] %s\n' "$(ts)" "$*"; }
warn() { printf '%s [WARN ] %s\n' "$(ts)" "$*" >&2; }
die()  { printf '%s [FATAL] %s\n' "$(ts)" "$*" >&2; exit 1; }
trap 'die "line ${LINENO}: \"${BASH_COMMAND}\" failed (log: ${LOG_FILE})"' ERR

load_env() {
  local f="${MIGRATION_ENV:-${SCRIPT_DIR}/migration.env}"
  [[ -f "$f" ]] || die "missing $f (copy migration.env.example)"
  set -a
  # shellcheck disable=SC1090
  source "$f"
  set +a
}

require() { for v in "$@"; do [[ -n "${!v:-}" ]] || die "required variable $v is empty"; done; }
need_cmd() { for c in "$@"; do command -v "$c" >/dev/null || die "command not found: $c"; done; }

confirm() {
  [[ "${ASSUME_YES:-false}" == "true" ]] && return 0
  local answer
  read -r -p "$* Type 'yes' to continue: " answer
  [[ "$answer" == "yes" ]] || die "aborted by operator"
}

az_login_check() {
  need_cmd az
  az account set --subscription "${AZ_SUBSCRIPTION}"
  az account show --query '{sub:name, user:user.name}' -o tsv | sed 's/^/  az context: /'
}

kv_get() { az keyvault secret show --vault-name "${KEY_VAULT}" --name "$1" --query value -o tsv; }

# go-sqlcmd (https://github.com/microsoft/go-sqlcmd). -G = Entra auth (az login context) for MI.
sql_mi()     { sqlcmd -S "tcp:${MI_FQDN},1433" -G -N mandatory -b "$@"; }
sql_onprem() { # shellcheck disable=SC2086
               sqlcmd -S "${ONPREM_SQL}" ${ONPREM_SQL_AUTH} -b "$@"; }

user_delegation_sas() { # $1 permissions, $2 hours valid
  local expiry
  expiry="$(date -u -d "+${2} hours" +%Y-%m-%dT%H:%MZ)"
  az storage container generate-sas --account-name "${STORAGE_ACCOUNT}" --name "${CONTAINER}" \
     --permissions "$1" --expiry "${expiry}" --auth-mode login --as-user --https-only -o tsv
}

container_url() { echo "https://${STORAGE_ACCOUNT}.blob.core.windows.net/${CONTAINER}"; }
