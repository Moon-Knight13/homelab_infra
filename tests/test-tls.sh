#!/usr/bin/env bash
# Test TLS configuration with Traefik 3.8.3, throwaway CA, stub backends.
# Verifies HTTPS by domain (coolify.home.lab), by wildcard parent (home.lab),
# by IP, cert verification (not -k), HTTP→HTTPS redirect, /app/ and /terminal/ws.
# Requires: mkcert, docker, python3+jinja2.  Excluded from CI.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="${1:-$(cd "$SCRIPT_DIR/.." && pwd)}"

PASS=0; FAIL=0; TOTAL=0
pass() { PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1)); echo "PASS [$TOTAL] $1"; }
fail() { FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); echo "FAIL [$TOTAL] $1"; }

# Test-network addresses — Docker bridge, not deployment reality
TRAEFIK_IP="172.28.0.10"  # leak-scan:allow
BACKEND_IP="172.28.0.20"  # leak-scan:allow
REVERB_IP="172.28.0.21"   # leak-scan:allow
TERMINAL_IP="172.28.0.22" # leak-scan:allow
SUBNET="172.28.0.0/24"    # leak-scan:allow
UI_HOST="coolify.home.lab"
WILDCARD="home.lab"
NET="tls-test-$$"

for tool in mkcert docker python3; do
    command -v "$tool" >/dev/null 2>&1 || { echo "SKIP: $tool not installed"; exit 0; }
done

WORK=$(mktemp -d)
cleanup() {
    docker rm -f "tls-traefik-$$" "tls-backend-$$" "tls-reverb-$$" "tls-terminal-$$" 2>/dev/null || true
    docker network rm "$NET" 2>/dev/null || true
}
trap cleanup EXIT
cleanup

# --- Throwaway CA (CAROOT only, never -install) ---
export CAROOT="${WORK}/ca"
mkdir -p "$CAROOT" "${WORK}/certs"
mkcert -cert-file "${WORK}/certs/cert.pem" \
       -key-file "${WORK}/certs/key.pem" \
       "$WILDCARD" "*.$WILDCARD" "$UI_HOST" "$TRAEFIK_IP" 2>/dev/null

# --- Render templates ---
DYN="${WORK}/dynamic"
mkdir -p "$DYN"

python3 -c "
from jinja2 import Template
t = Template(open('${REPO_DIR}/ansible/roles/deploy-coolify/templates/coolify-ui-router.yml.j2').read())
print(t.render(
    coolify_tls_domain='${WILDCARD}',
    coolify_tls_ui_host='${UI_HOST}',
    coolify_tls_ip_sans=['${TRAEFIK_IP}'],
))
" > "$DYN/coolify-ui-router.yml"

python3 -c "
from jinja2 import Template
t = Template(open('${REPO_DIR}/ansible/roles/deploy-coolify/templates/traefik-tls.yml.j2').read())
print(t.render(coolify_tls_domain='${WILDCARD}'))
" > "$DYN/tls-certificates.yml"

sed -i "s|/traefik/dynamic/|/dynamic/|g" "$DYN/tls-certificates.yml"
sed -i "s|http://coolify:8080|http://${BACKEND_IP}:8080|g" "$DYN/coolify-ui-router.yml"
sed -i "s|http://coolify:6001|http://${REVERB_IP}:6001|g"  "$DYN/coolify-ui-router.yml"
sed -i "s|http://coolify:6002|http://${TERMINAL_IP}:6002|g" "$DYN/coolify-ui-router.yml"
cp "${WORK}/certs/cert.pem" "$DYN/${WILDCARD}.pem"
cp "${WORK}/certs/key.pem"  "$DYN/${WILDCARD}-key.pem"

cat > "${WORK}/traefik.yml" <<'EOF'
entryPoints:
  http:  { address: ":80" }
  https: { address: ":443", http: { tls: {} } }
providers:
  file: { directory: /dynamic, watch: true }
log: { level: WARN }
EOF

# --- Containers (--rm, PID-unique names) ---
docker network create --subnet="$SUBNET" "$NET" >/dev/null

for spec in "backend:8080:${BACKEND_IP}" "reverb:6001:${REVERB_IP}" "terminal:6002:${TERMINAL_IP}"; do
    name="${spec%%:*}"; rest="${spec#*:}"; port="${rest%%:*}"; ip="${rest##*:}"
    docker run -d --rm --name "tls-${name}-$$" --network "$NET" --ip "$ip" \
        python:3-alpine python3 -c "
import http.server
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self): self.send_response(200); self.end_headers(); self.wfile.write(b'${name^^}')
    def log_message(self, *a): pass
http.server.HTTPServer(('0.0.0.0', ${port}), H).serve_forever()
" >/dev/null
done

docker run -d --rm --name "tls-traefik-$$" --network "$NET" --ip "$TRAEFIK_IP" \
    -v "${WORK}/traefik.yml:/etc/traefik/traefik.yml:ro" \
    -v "${DYN}:/dynamic:ro" \
    traefik:v3.8.3 >/dev/null 2>&1

sleep 4
CA="${CAROOT}/rootCA.pem"

# --- Assertions ---
r=$(curl -sf --cacert "$CA" --resolve "${UI_HOST}:443:${TRAEFIK_IP}" "https://${UI_HOST}/" 2>/dev/null) || true
[ "$r" = "BACKEND" ] && pass "HTTPS ${UI_HOST}" || fail "HTTPS ${UI_HOST}: got '$r'"

r=$(curl -sf --cacert "$CA" "https://${TRAEFIK_IP}/" 2>/dev/null) || true
[ "$r" = "BACKEND" ] && pass "HTTPS by IP" || fail "HTTPS by IP: got '$r'"

r=$(curl -sf --cacert "$CA" --resolve "${WILDCARD}:443:${TRAEFIK_IP}" "https://${WILDCARD}/" 2>/dev/null) || true
[ "$r" = "BACKEND" ] && pass "HTTPS ${WILDCARD}" || fail "HTTPS ${WILDCARD}: got '$r'"

http_code=$(curl -s -o /dev/null -w '%{http_code}' --resolve "${UI_HOST}:80:${TRAEFIK_IP}" "http://${UI_HOST}/" 2>/dev/null) || true
case "$http_code" in 301|302|307|308) pass "HTTP→HTTPS redirect ($http_code)" ;; *) fail "HTTP redirect: $http_code" ;; esac

r=$(curl -sf --cacert "$CA" --resolve "${UI_HOST}:443:${TRAEFIK_IP}" "https://${UI_HOST}/app/test" 2>/dev/null) || true
[ "$r" = "REVERB" ] && pass "/app/ → reverb" || fail "/app/: got '$r'"

r=$(curl -sf --cacert "$CA" --resolve "${UI_HOST}:443:${TRAEFIK_IP}" "https://${UI_HOST}/terminal/ws" 2>/dev/null) || true
[ "$r" = "TERMINAL" ] && pass "/terminal/ws → terminal" || fail "/terminal/ws: got '$r'"

sans=$(openssl x509 -in "${WORK}/certs/cert.pem" -noout -text 2>/dev/null | grep -A1 'Subject Alternative Name')
echo "$sans" | grep -q "DNS:${UI_HOST}"          && pass "cert SAN DNS:${UI_HOST}" || fail "missing DNS:${UI_HOST}"
echo "$sans" | grep -q "IP Address:${TRAEFIK_IP}" && pass "cert SAN IP:${TRAEFIK_IP}" || fail "missing IP:${TRAEFIK_IP}"

echo ""
echo "────────────────────────────"
echo "TLS tests: ${PASS} passed, ${FAIL} failed (of ${TOTAL})"
echo "────────────────────────────"
[ "$FAIL" -eq 0 ]
