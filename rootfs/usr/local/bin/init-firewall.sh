#!/bin/bash
# devimg egress firewall (opt-in). Derived from the Claude Code reference
# devcontainer firewall.
#
# Usage: sudo init-firewall.sh [project-allowlist]
#   project-allowlist defaults to ./.devcontainer/firewall-allow.conf
#   (postStartCommand runs in the workspace root).
#
# Allowlist sources:
#   /etc/devimg/firewall-allow.d/*.conf   (image base list)
#   the project allowlist, if present
# Format: one domain, IPv4 address, or IPv4 CIDR per line; '#' comments;
# '@github' expands to GitHub's published meta ranges (live, falling back to
# /etc/devimg/github-meta.json baked at build time).
set -euo pipefail
IFS=$'\n\t'

BASE_DIR=/etc/devimg/firewall-allow.d
PROJECT_FILE="${1:-$PWD/.devcontainer/firewall-allow.conf}"
IPSET=allowed-domains
GITHUB_META_URL="${DEVIMG_GITHUB_META_URL:-https://api.github.com/meta}"   # override: tests only
GITHUB_META_FALLBACK=/etc/devimg/github-meta.json

if [ "$(id -u)" -ne 0 ]; then
    echo "init-firewall: must run as root (use sudo)" >&2
    exit 1
fi

log() { echo "init-firewall: $*"; }
die() { echo "init-firewall: ERROR: $*" >&2; exit 1; }

is_ipv4()  { [[ "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; }
is_cidr4() { [[ "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2}$ ]]; }

# Collect entries from all sources.
sources=()
for f in "$BASE_DIR"/*.conf; do [ -f "$f" ] && sources+=("$f"); done
if [ -f "$PROJECT_FILE" ]; then
    sources+=("$PROJECT_FILE")
    log "using project allowlist $PROJECT_FILE"
else
    log "no project allowlist at $PROJECT_FILE"
fi
entries=$(sed -e 's/#.*//' -e 's/[[:space:]]//g' "${sources[@]}" | grep -v '^$' | sort -u || true)

# Preserve Docker's embedded DNS NAT rules before flushing.
DOCKER_DNS_RULES=$(iptables-save -t nat | grep "127\.0\.0\.11" || true)

# Reset policies too: a re-run would otherwise start under the previous run's
# DROP policy and be unable to reach GitHub meta.
iptables -P INPUT ACCEPT; iptables -P OUTPUT ACCEPT; iptables -P FORWARD ACCEPT
iptables -F; iptables -X
iptables -t nat -F; iptables -t nat -X
iptables -t mangle -F; iptables -t mangle -X
ipset destroy "$IPSET" 2>/dev/null || true

if [ -n "$DOCKER_DNS_RULES" ]; then
    log "restoring Docker DNS rules"
    iptables -t nat -N DOCKER_OUTPUT 2>/dev/null || true
    iptables -t nat -N DOCKER_POSTROUTING 2>/dev/null || true
    echo "$DOCKER_DNS_RULES" | xargs -L 1 iptables -t nat
fi

# DNS, SSH, loopback.
iptables -A OUTPUT -p udp --dport 53 -j ACCEPT
iptables -A INPUT  -p udp --sport 53 -j ACCEPT
iptables -A OUTPUT -p tcp --dport 53 -j ACCEPT
iptables -A INPUT  -p tcp --sport 53 -m state --state ESTABLISHED -j ACCEPT
iptables -A OUTPUT -p tcp --dport 22 -j ACCEPT
iptables -A INPUT  -p tcp --sport 22 -m state --state ESTABLISHED -j ACCEPT
iptables -A INPUT  -i lo -j ACCEPT
iptables -A OUTPUT -o lo -j ACCEPT

ipset create "$IPSET" hash:net

valid_meta() { jq -e '(.web | length > 0) and (.api | length > 0) and (.git | length > 0)' >/dev/null 2>&1; }

# Live /meta is unauthenticated and rate-limited per source IP (60/h), so on
# failure fall back to the copy baked into the image at build time.
add_github() {
    log "fetching GitHub meta ranges"
    local meta="" resp code msg
    resp=$(curl -sS --connect-timeout 10 -w '\n%{http_code}' "$GITHUB_META_URL" 2>&1) || true
    code=${resp##*$'\n'}
    meta=${resp%$'\n'*}
    if [ "$code" = 200 ] && valid_meta <<<"$meta"; then
        :
    else
        msg=$(jq -r '.message // empty' <<<"$meta" 2>/dev/null || true)
        [ -n "$msg" ] || msg=$(head -c 200 <<<"$meta")
        log "WARNING: GitHub meta fetch failed (HTTP ${code:-none}: ${msg:-no response})"
        valid_meta <"$GITHUB_META_FALLBACK" \
            || die "no usable GitHub meta fallback at $GITHUB_META_FALLBACK"
        meta=$(cat "$GITHUB_META_FALLBACK")
        log "using baked GitHub meta from $(jq -r '._fetched // "unknown date"' <<<"$meta")"
    fi
    while read -r cidr; do
        is_cidr4 "$cidr" || die "invalid GitHub CIDR: $cidr"
        ipset add "$IPSET" "$cidr" -exist
    done < <(echo "$meta" | jq -r '(.web + .api + .git)[] | select(contains(":") | not)' | aggregate -q)
}

for entry in $entries; do
    if [ "$entry" = "@github" ]; then
        add_github
    elif is_cidr4 "$entry" || is_ipv4 "$entry"; then
        log "adding $entry"
        ipset add "$IPSET" "$entry" -exist
    else
        ips=$(dig +noall +answer +time=3 +tries=2 A "$entry" | awk '$4 == "A" {print $5}')
        if [ -z "$ips" ]; then
            log "WARNING: could not resolve $entry, skipping"
            continue
        fi
        for ip in $ips; do
            is_ipv4 "$ip" || die "invalid IP for $entry: $ip"
            ipset add "$IPSET" "$ip" -exist
        done
        log "adding $entry ($(echo "$ips" | tr '\n' ' '))"
    fi
done

# Host network (port forwarding, host services).
HOST_IP=$(ip route | awk '/^default/ {print $3; exit}')
[ -n "$HOST_IP" ] || die "failed to detect host IP"
HOST_NETWORK="${HOST_IP%.*}.0/24"
log "host network $HOST_NETWORK"
iptables -A INPUT  -s "$HOST_NETWORK" -j ACCEPT
iptables -A OUTPUT -d "$HOST_NETWORK" -j ACCEPT

iptables -P INPUT DROP
iptables -P FORWARD DROP
iptables -P OUTPUT DROP
iptables -A INPUT  -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m set --match-set "$IPSET" dst -j ACCEPT
iptables -A OUTPUT -j REJECT --reject-with icmp-admin-prohibited

# No IPv6 egress (prevents bypassing the IPv4 allowlist).
if ip6tables -L >/dev/null 2>&1; then
    ip6tables -F
    ip6tables -A INPUT  -i lo -j ACCEPT
    ip6tables -A OUTPUT -o lo -j ACCEPT
    ip6tables -P INPUT DROP
    ip6tables -P FORWARD DROP
    ip6tables -P OUTPUT DROP
    log "IPv6 egress dropped"
else
    log "ip6tables unavailable; skipping IPv6 rules"
fi

log "verifying"
if curl -fsS --connect-timeout 5 https://example.com >/dev/null 2>&1; then
    die "example.com is reachable; firewall is not effective"
fi
log "example.com blocked (expected)"
if ! curl -sS --connect-timeout 5 -o /dev/null https://api.anthropic.com; then
    die "api.anthropic.com is not reachable"
fi
log "api.anthropic.com reachable (expected)"
log "done"
