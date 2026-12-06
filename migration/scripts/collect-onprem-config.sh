#!/usr/bin/env bash
# Run ON EACH on-prem SonarQube app node (Linux) as the sonarqube service user or root.
# Produces a tarball with: redacted sonar.properties, plugin inventory (+sha256), JVM/systemd settings and the
# settings-encryption key (sonar-secret.txt) if one is configured. Hand the tarball to the migration lead only.
#   ./collect-onprem-config.sh /opt/sonarqube
set -Eeuo pipefail
SONAR_HOME="${1:-/opt/sonarqube}"
OUT="/tmp/sonarqube-onprem-$(hostname -s)-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$OUT"; chmod 700 "$OUT"
props="${SONAR_HOME}/conf/sonar.properties"
[[ -f "$props" ]] || { echo "sonar.properties not found under ${SONAR_HOME}"; exit 1; }

# 1. Effective (non-comment) properties with every secret redacted
grep -Ev '^\s*(#|$)' "$props" \
  | sed -E 's/^([^=]*(password|passcode|secret|token|jwt)[^=]*)=.*/\1=<REDACTED>/I' > "$OUT/sonar.properties.redacted"

# 2. Version + edition
find "${SONAR_HOME}/lib" -maxdepth 1 -name 'sonar-application-*.jar' -printf '%f\n' > "$OUT/version.txt" || true

# 3. Plugin inventory (bundled vs. custom)
( cd "${SONAR_HOME}/extensions/plugins" 2>/dev/null && sha256sum ./*.jar ) > "$OUT/plugins.sha256" || echo "no custom plugins" > "$OUT/plugins.sha256"

# 4. Settings-encryption key: needed to decrypt encrypted settings (e.g. ALM/SMTP passwords) in the DB
key_path="$(grep -E '^\s*sonar\.secretKeyPath\s*=' "$props" | cut -d= -f2- | xargs || true)"
key_path="${key_path:-$HOME/.sonar/sonar-secret.txt}"
if [[ -f "$key_path" ]]; then
  install -m 600 "$key_path" "$OUT/sonar-secret.txt"
  echo "encryption key collected from $key_path"
else
  echo "no settings-encryption key found (encrypted settings not in use)" | tee "$OUT/NO_SECRET_KEY"
fi

# 5. JWT secret (optional reuse keeps user sessions valid across cutover)
grep -E '^\s*sonar\.auth\.jwtBase64Hs256Secret\s*=' "$props" | cut -d= -f2- > "$OUT/jwt-secret.txt" || true
[[ -s "$OUT/jwt-secret.txt" ]] && chmod 600 "$OUT/jwt-secret.txt" || rm -f "$OUT/jwt-secret.txt"

# 6. Service definition and JVM options for sizing comparison
systemctl cat sonarqube > "$OUT/systemd-unit.txt" 2>/dev/null || true
grep -E '^\s*sonar\.(web|ce|search)\.javaOpts' "$props" > "$OUT/jvm-opts.txt" || true

tar -C /tmp -czf "${OUT}.tgz" "$(basename "$OUT")"; chmod 600 "${OUT}.tgz"; rm -rf "$OUT"
echo "Created ${OUT}.tgz  (contains secrets if sonar-secret.txt/jwt were present: transfer securely, then shred)"
