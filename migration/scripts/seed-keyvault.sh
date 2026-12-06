#!/usr/bin/env bash
# Writes the on-prem settings-encryption key (and optionally the on-prem JWT secret) into Key Vault.
#   ./seed-keyvault.sh --secret-key-file ./sonar-secret.txt [--jwt-file ./jwt-secret.txt]
#   ./seed-keyvault.sh --generate-secret-key          # only if on-prem never used encrypted settings
source "$(dirname "$0")/lib.sh"
load_env; require KEY_VAULT AZ_SUBSCRIPTION
az_login_check

SECRET_KEY_FILE=""; JWT_FILE=""; GENERATE=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --secret-key-file) SECRET_KEY_FILE="$2"; shift 2;;
    --jwt-file)        JWT_FILE="$2"; shift 2;;
    --generate-secret-key) GENERATE=true; shift;;
    *) die "unknown arg $1";;
  esac
done

current="$(kv_get sonar-secret-key || true)"
if [[ -n "$SECRET_KEY_FILE" ]]; then
  [[ -s "$SECRET_KEY_FILE" ]] || die "$SECRET_KEY_FILE is empty"
  az keyvault secret set --vault-name "$KEY_VAULT" --name sonar-secret-key --file "$SECRET_KEY_FILE" --encoding utf-8 -o none
  log "sonar-secret-key set from on-prem key file"
elif $GENERATE; then
  [[ "$current" == PLACEHOLDER* ]] || die "sonar-secret-key already holds a real value; refusing to overwrite"
  # Same format SonarQube's api/settings/generate_secret_key produces (base64 AES-128 key)
  az keyvault secret set --vault-name "$KEY_VAULT" --name sonar-secret-key --value "$(openssl rand -base64 16)" -o none
  log "sonar-secret-key generated (fresh install of encryption; on-prem had none)"
else
  die "pass --secret-key-file or --generate-secret-key"
fi

if [[ -n "$JWT_FILE" ]]; then
  az keyvault secret set --vault-name "$KEY_VAULT" --name sonar-jwt-secret --file "$JWT_FILE" --encoding utf-8 -o none
  log "sonar-jwt-secret replaced with on-prem value (existing user sessions survive cutover)"
fi
log "Secrets propagate to pods within ~2 minutes (CSI rotation). Restart app pods if they are already running."
