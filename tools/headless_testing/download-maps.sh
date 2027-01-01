#!/bin/bash
# Usage: download-maps.sh "<map name>|<map name>..."
set -euo pipefail

IFS='|' read -ra maps <<< "$1"
for map in "${maps[@]}"; do
  engine/*/pr-downloader --filesystem-writepath "$BAR_ROOT" --download-map "$map"
done
