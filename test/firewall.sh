#!/bin/bash
# Firewall test. Requires the container to run with NET_ADMIN and NET_RAW.
set -euo pipefail

proj=$(mktemp -d)
mkdir -p "$proj/.devcontainer"
echo "www.debian.org" > "$proj/.devcontainer/firewall-allow.conf"
cd "$proj"

sudo /usr/local/bin/init-firewall.sh

fail=0
expect_ok()    { if curl -sS --connect-timeout 5 -o /dev/null "$1"; then echo "  ok   reachable $1"; else echo "  FAIL unreachable $1"; fail=1; fi; }
expect_block() { if curl -sS --connect-timeout 5 -o /dev/null "$1" 2>/dev/null; then echo "  FAIL reachable $1"; fail=1; else echo "  ok   blocked $1"; fi; }

expect_block https://example.com
expect_block https://www.google.com
expect_ok https://api.anthropic.com
expect_ok https://pypi.org
expect_ok https://api.github.com/zen
expect_ok https://models.dev/api.json
expect_ok https://opencode.ai
expect_ok https://openrouter.ai/api/v1/models
expect_ok https://www.debian.org   # from project allowlist

echo "== GitHub meta fallback (live fetch forced to fail)"
if out=$(sudo DEVIMG_GITHUB_META_URL=https://api.github.com/devimg-does-not-exist \
        /usr/local/bin/init-firewall.sh 2>&1); then
    echo "$out" | grep -E 'WARNING: GitHub meta|baked GitHub meta' | sed 's/^/  /'
    if echo "$out" | grep -q 'using baked GitHub meta'; then
        echo "  ok   fell back to baked meta"
    else
        echo "  FAIL did not use baked meta"; fail=1
    fi
else
    echo "$out" | tail -5 | sed 's/^/       /'
    echo "  FAIL init-firewall with fallback"; fail=1
fi
expect_ok https://api.github.com/zen
expect_block https://example.com
exit $fail
