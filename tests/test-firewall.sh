#!/usr/bin/env bash
# Test nftables docker_filter rules in a disposable privileged container.
# Renders the real Jinja2 template through Ansible, then proves:
#   - old dport rules fail after DNAT
#   - new ct original proto-dst rules allow/drop correctly
#   - fresh load (boot) behaves the same
# Requires: docker, python3+jinja2.  Excluded from CI — needs --privileged.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="${1:-$(cd "$SCRIPT_DIR/.." && pwd)}"
TEMPLATE="${REPO_DIR}/ansible/roles/nftables-docker/templates/docker-filter.nft.j2"

PASS=0; FAIL=0; TOTAL=0
pass() { PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1)); echo "PASS [$TOTAL] $1"; }
fail() { FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); echo "FAIL [$TOTAL] $1"; }

ID=$$
WORK=$(mktemp -d)
cleanup() {
    docker rm -f "nft-fw-${ID}" 2>/dev/null || true
}
trap cleanup EXIT
cleanup

# Build nft-test-img if missing
if ! docker image inspect nft-test-img >/dev/null 2>&1; then
    echo "Building nft-test-img..."
    docker build -t nft-test-img -f "${SCRIPT_DIR}/Dockerfile.nft-test" "${SCRIPT_DIR}" >/dev/null 2>&1
fi

# --- Render the template through Ansible ---
python3 -c "
from jinja2 import Template
t = Template(open('$TEMPLATE').read())
print(t.render(
    ansible_managed='test-rendered',
    nftables_docker_allowed_ports=[
        {'port': 8000, 'proto': 'tcp', 'comment': 'Coolify UI'},
        {'port': 443, 'proto': 'tcp', 'comment': 'Coolify proxy'},
        {'port': 53, 'proto': 'udp', 'comment': 'DNS'},
    ],
    nftables_docker_trusted_sources=['10.5.0.0/24', '10.5.1.0/24'], # leak-scan:allow
    nftables_docker_trusted_sources_v6=[],
    nftables_docker_allow_egress=True,
    nftables_docker_log_drops=True,
    nftables_docker_log_prefix='nft-docker-drop: ',
    nftables_docker_log_rate='5/minute',
))
" > "$WORK/new-docker-filter.nft"
NEW_RULES="$WORK/new-docker-filter.nft"

if [ ! -s "$NEW_RULES" ]; then
    echo "FATAL: template render failed"
    exit 1
fi

echo "=== Rendered template ==="
cat "$NEW_RULES"
echo ""

# Old rules (the broken dport version, for comparison)
OLD_RULES="$WORK/old-docker-filter.nft"
cat > "$OLD_RULES" <<'EOF'
table inet docker_filter {
    chain forward {
        type filter hook forward priority -1; policy accept;
        ct state established,related accept
        iifname "docker0" oifname "docker0" accept
        oifname "lo" accept
        ip saddr 10.5.0.0/24 tcp dport 8000 counter accept # leak-scan:allow
        ip saddr 10.5.0.0/24 tcp dport 443 counter accept # leak-scan:allow
        counter drop
    }
}
EOF

# --- Run tests inside a privileged container ---
results=$(docker run --rm --name "nft-fw-${ID}" \
    --privileged --network none \
    -v "${OLD_RULES}:/rules/old.nft:ro" \
    -v "${NEW_RULES}:/rules/new.nft:ro" \
    nft-test-img bash -c '
set -e

# --- Network topology ---
# Use br-test as the host-side interface name so it matches the br-* pattern
# in the nftables rules (which target Docker bridge interfaces).
ip netns add srv
ip link add br-test type veth peer name srv1
ip link set srv1 netns srv
ip addr add 172.18.0.1/24 dev br-test # leak-scan:allow
ip link set br-test up
ip netns exec srv ip addr add 172.18.0.2/24 dev srv1 # leak-scan:allow
ip netns exec srv ip link set srv1 up
ip netns exec srv ip link set lo up
ip netns exec srv ip route add default via 172.18.0.1 # leak-scan:allow

ip netns add cli
ip link add cli0 type veth peer name cli1
ip link set cli1 netns cli
ip addr add 10.5.0.1/24 dev cli0 # leak-scan:allow
ip link set cli0 up
ip netns exec cli ip addr add 10.5.0.100/24 dev cli1 # leak-scan:allow
ip netns exec cli ip link set cli1 up
ip netns exec cli ip link set lo up
ip netns exec cli ip route add default via 10.5.0.1 # leak-scan:allow

ip netns add bad
ip link add bad0 type veth peer name bad1
ip link set bad1 netns bad
ip addr add 192.168.99.1/24 dev bad0 # leak-scan:allow
ip link set bad0 up
ip netns exec bad ip addr add 192.168.99.100/24 dev bad1 # leak-scan:allow
ip netns exec bad ip link set bad1 up
ip netns exec bad ip link set lo up
ip netns exec bad ip route add default via 192.168.99.1 # leak-scan:allow

echo 1 > /proc/sys/net/ipv4/ip_forward

# DNAT rules (mimicking Docker port publishing)
nft add table ip nat
nft add chain ip nat prerouting "{ type nat hook prerouting priority dstnat; policy accept; }"
nft add chain ip nat postrouting "{ type nat hook postrouting priority srcnat; policy accept; }"
nft add rule ip nat prerouting tcp dport 8000 dnat to 172.18.0.2:8080 # leak-scan:allow
nft add rule ip nat prerouting tcp dport 443 dnat to 172.18.0.2:443 # leak-scan:allow
nft add rule ip nat prerouting tcp dport 6001 dnat to 172.18.0.2:6001 # leak-scan:allow
nft add rule ip nat prerouting tcp dport 6002 dnat to 172.18.0.2:6002 # leak-scan:allow
nft add rule ip nat prerouting tcp dport 8080 dnat to 172.18.0.2:8081 # leak-scan:allow
nft add rule ip nat prerouting udp dport 53 dnat to 172.18.0.2:53 # leak-scan:allow
nft add rule ip nat postrouting ip saddr 10.5.0.0/24 masquerade # leak-scan:allow
nft add rule ip nat postrouting ip saddr 192.168.99.0/24 masquerade # leak-scan:allow

# TCP listeners
ip netns exec srv socat TCP-LISTEN:8080,fork,reuseaddr SYSTEM:"echo OK_8000" &
ip netns exec srv socat TCP-LISTEN:443,fork,reuseaddr SYSTEM:"echo OK_443" &
ip netns exec srv socat TCP-LISTEN:6001,fork,reuseaddr SYSTEM:"echo OK_6001" &
ip netns exec srv socat TCP-LISTEN:6002,fork,reuseaddr SYSTEM:"echo OK_6002" &
ip netns exec srv socat TCP-LISTEN:8081,fork,reuseaddr SYSTEM:"echo OK_8080" &
# UDP listener for DNS
ip netns exec srv socat UDP-LISTEN:53,fork,reuseaddr SYSTEM:"echo OK_DNS_UDP" &
sleep 0.5

# --- Baseline ---
r=$(ip netns exec cli timeout 2 socat - "TCP:10.5.0.1:8000" 2>/dev/null) || true # leak-scan:allow
[ "$r" = "OK_8000" ] && echo "BASELINE_OK" || { echo "BASELINE_FAIL"; exit 1; }

# --- OLD TEMPLATE ---
echo ""
echo "=== OLD TEMPLATE ==="
nft -f /rules/old.nft
r=$(ip netns exec cli timeout 2 socat - "TCP:10.5.0.1:8000" 2>/dev/null) || true # leak-scan:allow
[ "$r" = "OK_8000" ] && echo "OLD_8000_TRUSTED=PASS" || echo "OLD_8000_TRUSTED=BLOCKED"
nft delete table inet docker_filter
conntrack -F 2>/dev/null || true

# --- NEW TEMPLATE ---
echo ""
echo "=== NEW TEMPLATE ==="
nft -f /rules/new.nft

conntrack -F 2>/dev/null || true
r=$(ip netns exec cli timeout 2 socat - "TCP:10.5.0.1:8000" 2>/dev/null) || true # leak-scan:allow
[ "$r" = "OK_8000" ] && echo "NEW_8000_TRUSTED=PASS" || echo "NEW_8000_TRUSTED=BLOCKED"

conntrack -F 2>/dev/null || true
r=$(ip netns exec cli timeout 2 socat - "TCP:10.5.0.1:443" 2>/dev/null) || true # leak-scan:allow
[ "$r" = "OK_443" ] && echo "NEW_443_TRUSTED=PASS" || echo "NEW_443_TRUSTED=BLOCKED"

conntrack -F 2>/dev/null || true
r=$(ip netns exec cli timeout 2 socat - "TCP:10.5.0.1:6001" 2>/dev/null) || true # leak-scan:allow
[ -z "$r" ] && echo "NEW_6001_TRUSTED=DROPPED" || echo "NEW_6001_TRUSTED=PASS"

conntrack -F 2>/dev/null || true
r=$(ip netns exec cli timeout 2 socat - "TCP:10.5.0.1:6002" 2>/dev/null) || true # leak-scan:allow
[ -z "$r" ] && echo "NEW_6002_TRUSTED=DROPPED" || echo "NEW_6002_TRUSTED=PASS"

conntrack -F 2>/dev/null || true
r=$(ip netns exec cli timeout 2 socat - "TCP:10.5.0.1:8080" 2>/dev/null) || true # leak-scan:allow
[ -z "$r" ] && echo "NEW_8080_TRUSTED=DROPPED" || echo "NEW_8080_TRUSTED=PASS"

conntrack -F 2>/dev/null || true
r=$(ip netns exec bad timeout 2 socat - "TCP:192.168.99.1:8000" 2>/dev/null) || true # leak-scan:allow
[ -z "$r" ] && echo "NEW_8000_UNTRUSTED=DROPPED" || echo "NEW_8000_UNTRUSTED=PASS"

conntrack -F 2>/dev/null || true
r=$(ip netns exec bad timeout 2 socat - "TCP:192.168.99.1:443" 2>/dev/null) || true # leak-scan:allow
[ -z "$r" ] && echo "NEW_443_UNTRUSTED=DROPPED" || echo "NEW_443_UNTRUSTED=PASS"

# UDP test: trusted source, allowed port 53
conntrack -F 2>/dev/null || true
r=$(echo "QUERY" | ip netns exec cli timeout 2 socat - "UDP:10.5.0.1:53" 2>/dev/null) || true # leak-scan:allow
[ -n "$r" ] && echo "NEW_53_UDP_TRUSTED=PASS" || echo "NEW_53_UDP_TRUSTED=BLOCKED"

# UDP test: untrusted source, port 53
conntrack -F 2>/dev/null || true
r=$(echo "QUERY" | ip netns exec bad timeout 2 socat - "UDP:192.168.99.1:53" 2>/dev/null) || true # leak-scan:allow
[ -z "$r" ] && echo "NEW_53_UDP_UNTRUSTED=DROPPED" || echo "NEW_53_UDP_UNTRUSTED=PASS"

# --- FRESH LOAD ---
echo ""
echo "=== FRESH LOAD ==="
nft delete table inet docker_filter
conntrack -F 2>/dev/null || true
nft -f /rules/new.nft

r=$(ip netns exec cli timeout 2 socat - "TCP:10.5.0.1:8000" 2>/dev/null) || true # leak-scan:allow
[ "$r" = "OK_8000" ] && echo "RELOAD_8000_TRUSTED=PASS" || echo "RELOAD_8000_TRUSTED=BLOCKED"

conntrack -F 2>/dev/null || true
r=$(ip netns exec cli timeout 2 socat - "TCP:10.5.0.1:6001" 2>/dev/null) || true # leak-scan:allow
[ -z "$r" ] && echo "RELOAD_6001_TRUSTED=DROPPED" || echo "RELOAD_6001_TRUSTED=PASS"

conntrack -F 2>/dev/null || true
r=$(ip netns exec cli timeout 2 socat - "TCP:10.5.0.1:6002" 2>/dev/null) || true # leak-scan:allow
[ -z "$r" ] && echo "RELOAD_6002_TRUSTED=DROPPED" || echo "RELOAD_6002_TRUSTED=PASS"

conntrack -F 2>/dev/null || true
r=$(ip netns exec bad timeout 2 socat - "TCP:192.168.99.1:8000" 2>/dev/null) || true # leak-scan:allow
[ -z "$r" ] && echo "RELOAD_8000_UNTRUSTED=DROPPED" || echo "RELOAD_8000_UNTRUSTED=PASS"
' 2>&1) || true

echo "$results"
echo ""
echo "=== Scoring ==="

while IFS= read -r line; do
    case "$line" in
        "BASELINE_OK")                   pass "baseline connectivity without filter" ;;
        "OLD_8000_TRUSTED=BLOCKED")      pass "old template: 8000 blocked after DNAT (confirms bug)" ;;
        "OLD_8000_TRUSTED=PASS")         fail "old template: 8000 not blocked (bug not reproduced)" ;;
        "NEW_8000_TRUSTED=PASS")         pass "new: trusted TCP 8000 allowed" ;;
        "NEW_8000_TRUSTED=BLOCKED")      fail "new: trusted TCP 8000 blocked" ;;
        "NEW_443_TRUSTED=PASS")          pass "new: trusted TCP 443 allowed" ;;
        "NEW_443_TRUSTED=BLOCKED")       fail "new: trusted TCP 443 blocked" ;;
        "NEW_6001_TRUSTED=DROPPED")      pass "new: trusted TCP 6001 dropped (not in allow list)" ;;
        "NEW_6001_TRUSTED=PASS")         fail "new: trusted TCP 6001 not dropped" ;;
        "NEW_6002_TRUSTED=DROPPED")      pass "new: trusted TCP 6002 dropped (not in allow list)" ;;
        "NEW_6002_TRUSTED=PASS")         fail "new: trusted TCP 6002 not dropped" ;;
        "NEW_8080_TRUSTED=DROPPED")      pass "new: trusted TCP 8080 dropped (not in allow list)" ;;
        "NEW_8080_TRUSTED=PASS")         fail "new: trusted TCP 8080 not dropped" ;;
        "NEW_8000_UNTRUSTED=DROPPED")    pass "new: untrusted TCP 8000 dropped" ;;
        "NEW_8000_UNTRUSTED=PASS")       fail "new: untrusted TCP 8000 not dropped" ;;
        "NEW_443_UNTRUSTED=DROPPED")     pass "new: untrusted TCP 443 dropped" ;;
        "NEW_443_UNTRUSTED=PASS")        fail "new: untrusted TCP 443 not dropped" ;;
        "NEW_53_UDP_TRUSTED=PASS")       pass "new: trusted UDP 53 allowed" ;;
        "NEW_53_UDP_TRUSTED=BLOCKED")    fail "new: trusted UDP 53 blocked" ;;
        "NEW_53_UDP_UNTRUSTED=DROPPED")  pass "new: untrusted UDP 53 dropped" ;;
        "NEW_53_UDP_UNTRUSTED=PASS")     fail "new: untrusted UDP 53 not dropped" ;;
        "RELOAD_8000_TRUSTED=PASS")      pass "reload: trusted TCP 8000 allowed" ;;
        "RELOAD_8000_TRUSTED=BLOCKED")   fail "reload: trusted TCP 8000 blocked" ;;
        "RELOAD_6001_TRUSTED=DROPPED")   pass "reload: trusted TCP 6001 dropped" ;;
        "RELOAD_6001_TRUSTED=PASS")      fail "reload: trusted TCP 6001 not dropped" ;;
        "RELOAD_6002_TRUSTED=DROPPED")   pass "reload: trusted TCP 6002 dropped" ;;
        "RELOAD_6002_TRUSTED=PASS")      fail "reload: trusted TCP 6002 not dropped" ;;
        "RELOAD_8000_UNTRUSTED=DROPPED") pass "reload: untrusted TCP 8000 dropped" ;;
        "RELOAD_8000_UNTRUSTED=PASS")    fail "reload: untrusted TCP 8000 not dropped" ;;
    esac
done <<< "$results"

echo ""
echo "────────────────────────────"
echo "Firewall tests: ${PASS} passed, ${FAIL} failed (of ${TOTAL})"
echo "────────────────────────────"

[ "$FAIL" -eq 0 ]
