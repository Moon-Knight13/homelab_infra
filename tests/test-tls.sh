#!/usr/bin/env bash
# Test TLS configuration with Traefik 3.8.3, throwaway CA, stub backends.
# Verifies: HTTPS by domain, HTTPS by IP, cert verification (not -k),
# HTTP redirects to HTTPS, /app/ and /terminal/ws routes.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="${1:?Usage: $0 <repo-root>}"

PASS=0
FAIL=0
TOTAL=0
pass() { PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1)); echo "PASS [$TOTAL] $1"; }
fail() { FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); echo "FAIL [$TOTAL] $1"; }

NET=tls-test-net
cleanup() {
    docker rm -f tls-traefik tls-backend tls-reverb tls-terminal 2>/dev/null || true
    docker network rm "$NET" 2>/dev/null || true
}
trap cleanup EXIT
cleanup

# --- Generate throwaway CA and cert with mkcert ---
export CAROOT="${SCRIPT_DIR}/ca"
mkdir -p "$CAROOT"
# Check if mkcert is available
if ! command -v mkcert >/dev/null 2>&1; then
    echo "SKIP: mkcert not installed locally, cannot test TLS"
    exit 0
fi

mkcert -install 2>/dev/null || true
CERT_DIR="${SCRIPT_DIR}/certs"
mkdir -p "$CERT_DIR"
mkcert -cert-file "$CERT_DIR/home.lab.pem" \
       -key-file "$CERT_DIR/home.lab-key.pem" \
       "home.lab" "*.home.lab" "172.28.0.10" \ # leak-scan:allow
       2>/dev/null

# --- Render the template with Ansible ---
DYNAMIC_DIR="${SCRIPT_DIR}/dynamic"
mkdir -p "$DYNAMIC_DIR"

# Render coolify-ui-router.yml.j2
python3 -c "
from jinja2 import Template
import sys
tmpl = open('${REPO_DIR}/ansible/roles/deploy-coolify/templates/coolify-ui-router.yml.j2').read()
t = Template(tmpl)
print(t.render(
    coolify_tls_domain='home.lab',
    coolify_tls_ip_sans=['172.28.0.10'], # leak-scan:allow
))
" > "$DYNAMIC_DIR/coolify-ui-router.yml"

# Render traefik-tls.yml.j2
python3 -c "
from jinja2 import Template
tmpl = open('${REPO_DIR}/ansible/roles/deploy-coolify/templates/traefik-tls.yml.j2').read()
t = Template(tmpl)
print(t.render(
    coolify_tls_domain='home.lab',
))
" > "$DYNAMIC_DIR/tls-certificates.yml"

# Fix the cert/key paths for the container mount and copy certs into dynamic dir
sed -i 's|/traefik/dynamic/|/dynamic/|g' "$DYNAMIC_DIR/tls-certificates.yml"
cp "$CERT_DIR/home.lab.pem" "$CERT_DIR/home.lab-key.pem" "$DYNAMIC_DIR/"

# --- Traefik static config ---
cat > "${SCRIPT_DIR}/traefik.yml" <<'EOF'
entryPoints:
  http:
    address: ":80"
  https:
    address: ":443"
    http:
      tls: {}
providers:
  file:
    directory: /dynamic
    watch: true
log:
  level: WARN
EOF

# --- Create Docker network with known subnet ---
docker network create --subnet=172.28.0.0/24 "$NET" >/dev/null # leak-scan:allow

# --- Stub backends using Python HTTP server ---
docker run -d --name tls-backend --network "$NET" \
    --ip 172.28.0.20 \ # leak-scan:allow
    python:3-alpine python3 -c "
import http.server
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self): self.send_response(200); self.end_headers(); self.wfile.write(b'COOLIFY_UI')
    def log_message(self, *a): pass
http.server.HTTPServer(('0.0.0.0', 8080), H).serve_forever()
" >/dev/null

docker run -d --name tls-reverb --network "$NET" \
    --ip 172.28.0.21 \ # leak-scan:allow
    python:3-alpine python3 -c "
import http.server
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self): self.send_response(200); self.end_headers(); self.wfile.write(b'REVERB_WS')
    def log_message(self, *a): pass
http.server.HTTPServer(('0.0.0.0', 6001), H).serve_forever()
" >/dev/null

docker run -d --name tls-terminal --network "$NET" \
    --ip 172.28.0.22 \ # leak-scan:allow
    python:3-alpine python3 -c "
import http.server
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self): self.send_response(200); self.end_headers(); self.wfile.write(b'TERMINAL_WS')
    def log_message(self, *a): pass
http.server.HTTPServer(('0.0.0.0', 6002), H).serve_forever()
" >/dev/null

# Fix the service URLs in the router config to use IPs (no Docker DNS in this test)
sed -i 's|http://coolify:8080|http://172.28.0.20:8080|g' "$DYNAMIC_DIR/coolify-ui-router.yml" # leak-scan:allow
sed -i 's|http://coolify:6001|http://172.28.0.21:6001|g' "$DYNAMIC_DIR/coolify-ui-router.yml" # leak-scan:allow
sed -i 's|http://coolify:6002|http://172.28.0.22:6002|g' "$DYNAMIC_DIR/coolify-ui-router.yml" # leak-scan:allow

# --- Traefik ---
docker run -d --name tls-traefik --network "$NET" \
    --ip 172.28.0.10 \ # leak-scan:allow
    -v "${SCRIPT_DIR}/traefik.yml:/etc/traefik/traefik.yml:ro" \
    -v "${DYNAMIC_DIR}:/dynamic:ro" \
    traefik:v3.8.3 >/dev/null 2>&1

sleep 5

# --- Tests ---
# HTTPS by domain with cert verification
r=$(curl -sf --cacert "$CAROOT/rootCA.pem" \
    --resolve "home.lab:443:172.28.0.10" \ # leak-scan:allow
    "https://home.lab/" 2>/dev/null) || true
[ "$r" = "COOLIFY_UI" ] && pass "HTTPS by domain with cert verification" || fail "HTTPS by domain: got '$r'"

# HTTPS by IP with cert verification
r=$(curl -sf --cacert "$CAROOT/rootCA.pem" \
    "https://172.28.0.10/" 2>/dev/null) || true # leak-scan:allow
[ "$r" = "COOLIFY_UI" ] && pass "HTTPS by IP with cert verification" || fail "HTTPS by IP: got '$r'"

# HTTP redirect to HTTPS
http_code=$(curl -s -o /dev/null -w '%{http_code}' \
    --resolve "home.lab:80:172.28.0.10" \ # leak-scan:allow
    "http://home.lab/" 2>/dev/null) || true
case "$http_code" in 301|302|307|308) pass "HTTP redirects to HTTPS ($http_code)" ;; *) fail "HTTP redirect: got $http_code" ;; esac

# /app/ route (reverb WebSocket)
r=$(curl -sf --cacert "$CAROOT/rootCA.pem" \
    --resolve "home.lab:443:172.28.0.10" \ # leak-scan:allow
    "https://home.lab/app/test" 2>/dev/null) || true
[ "$r" = "REVERB_WS" ] && pass "/app/ routes to reverb service" || fail "/app/ route: got '$r'"

# /terminal/ws route
r=$(curl -sf --cacert "$CAROOT/rootCA.pem" \
    --resolve "home.lab:443:172.28.0.10" \ # leak-scan:allow
    "https://home.lab/terminal/ws" 2>/dev/null) || true
[ "$r" = "TERMINAL_WS" ] && pass "/terminal/ws routes to terminal service" || fail "/terminal/ws route: got '$r'"

# Cert has correct SANs
sans=$(openssl x509 -in "$CERT_DIR/home.lab.pem" -noout -text 2>/dev/null | grep -A1 'Subject Alternative Name')
echo "$sans" | grep -q "DNS:home.lab" && pass "cert has DNS:home.lab SAN" || fail "cert missing DNS:home.lab"
echo "$sans" | grep -q "IP Address:172.28.0.10" && pass "cert has IP:172.28.0.10 SAN" || fail "cert missing IP:172.28.0.10" # leak-scan:allow

echo ""
echo "────────────────────────────"
echo "TLS tests: ${PASS} passed, ${FAIL} failed (of ${TOTAL})"
echo "────────────────────────────"

[ "$FAIL" -eq 0 ]
