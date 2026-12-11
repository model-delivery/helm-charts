#!/usr/bin/env bash
# Checks scripts/update.sh without the network, on a copy of Chart.yaml.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

export CHART="$tmp/Chart.yaml"
fresh() { cp "$root/charts/registry/Chart.yaml" "$CHART"; }
field() { sed -n "s/^$1: \"\{0,1\}\(.*[^\"]\)\"\{0,1\}$/\1/p" "$CHART"; }

# A new registry version sets appVersion and bumps the minor version.
fresh
sed -i -e 's/^version: .*/version: 0.1.4/' -e 's/^appVersion: .*/appVersion: "0.6.0"/' "$CHART"
"$root/scripts/update.sh" 0.7.0 > /dev/null
[ "$(field appVersion)" = "0.7.0" ] || fail "appVersion is $(field appVersion)"
[ "$(field version)" = "0.2.0" ] || fail "chart version is $(field version), wanted 0.2.0"

# A leading v is accepted; a two-digit minor carries on from there.
sed -i 's/^version: .*/version: 1.9.3/' "$CHART"
"$root/scripts/update.sh" v0.8.1 > /dev/null
[ "$(field appVersion)" = "0.8.1" ] || fail "appVersion is $(field appVersion)"
[ "$(field version)" = "1.10.0" ] || fail "chart version is $(field version), wanted 1.10.0"

# The same version again changes nothing.
cp "$CHART" "$tmp/before"
"$root/scripts/update.sh" 0.8.1 > /dev/null
diff -u "$tmp/before" "$CHART" || fail "changed the file for a version it already had"

# Nothing but those two lines changes.
fresh
cp "$CHART" "$tmp/before"
"$root/scripts/update.sh" 9.9.9 > /dev/null
[ "$(diff "$tmp/before" "$CHART" | grep -c '^[<>]')" = 4 ] || fail "changed more than appVersion and version"

# Something that is not a version is refused and writes nothing.
fresh
cp "$CHART" "$tmp/before"
for bad in latest 1.2 1.2.3-rc1 ""; do
  if "$root/scripts/update.sh" "$bad" > /dev/null 2>&1; then fail "accepted '$bad'"; fi
done
diff -u "$tmp/before" "$CHART" || fail "a refused version changed the file"

# The committed chart is readable by the script.
CHART="$root/charts/registry/Chart.yaml" "$root/scripts/update.sh" "$(sed -n 's/^appVersion: "\(.*\)"$/\1/p' "$root/charts/registry/Chart.yaml")" > /dev/null \
  || fail "cannot read the committed Chart.yaml"

echo "ok"
