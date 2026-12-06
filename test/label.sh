#!/bin/bash
# Host-side check of the image's devcontainer.metadata label.
# Usage: test/label.sh <engine> <image>
set -euo pipefail
engine=${1:-docker}; image=$2
label=$($engine inspect --format '{{ index .Config.Labels "devcontainer.metadata" }}' "$image")
echo "$label" | jq -e '
  type == "array" and length == 1 and
  .[0].remoteUser == "dev" and
  (.[0] | has("customizations") | not) and
  (.[0] | has("capAdd") | not) and
  (.[0] | has("mounts") | not)' >/dev/null
echo "  ok   devcontainer.metadata label"
