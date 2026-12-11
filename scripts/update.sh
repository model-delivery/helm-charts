#!/usr/bin/env bash
# Points the chart at a registry release: sets appVersion and bumps the
# chart's minor version (patch back to 0). Does nothing when appVersion
# already matches.
# Usage: scripts/update.sh <registry version>      (a leading v is accepted)
# CHART overrides the Chart.yaml to change, for the test.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
chart="${CHART:-$root/charts/registry/Chart.yaml}"

version="${1:-}"
version="${version#v}"
if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "usage: update.sh <registry version, such as 0.6.0>" >&2
  exit 2
fi

app="$(sed -n 's/^appVersion: "\(.*\)"$/\1/p' "$chart")"
current="$(sed -n 's/^version: \(.*\)$/\1/p' "$chart")"
if ! [[ "$current" =~ ^([0-9]+)\.([0-9]+)\.[0-9]+$ ]] || [ -z "$app" ]; then
  echo "cannot read version and appVersion from $chart" >&2
  exit 1
fi
if [ "$app" = "$version" ]; then
  echo "appVersion is already $version"
  exit 0
fi

next="${BASH_REMATCH[1]}.$((BASH_REMATCH[2] + 1)).0"
tmp="$(mktemp)"
sed -e "s/^appVersion: \".*\"$/appVersion: \"$version\"/" -e "s/^version: .*$/version: $next/" "$chart" > "$tmp"
cat "$tmp" > "$chart"
rm -f "$tmp"
echo "appVersion $app -> $version, chart version $current -> $next"
