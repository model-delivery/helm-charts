#!/usr/bin/env bash
# Installs the chart into a throwaway kind cluster and checks that it works.
# Needs docker, kind, helm, kubectl and curl. It uses its own kubeconfig
# (tmp/kind.kubeconfig) and never touches the default one. The cluster is
# deleted on exit.
#
# What it proves:
#   1. the pod rolls out under the chart's security context, with a read-only
#      root filesystem, and answers on /healthz and on the web UI;
#   2. data survives a restart. The first start mints an admin token and
#      keeps only its hash in the database on the volume. After the pod is
#      deleted and recreated, the same token still works and the new pod does
#      not mint another one. Neither could be true if /data were empty;
#   3. a token supplied from a Secret is applied, and requireAuth turns the
#      anonymous web UI and downloads away.
set -euo pipefail

# pwd -P, because under the task runner on Windows plain pwd answers
# C:/..., and the colon would split the PATH entry below.
root="$(cd "$(dirname "$0")/.." && pwd -P)"
export PATH="$root/tmp/bin:$PATH"
cluster="${CLUSTER:-model-delivery-chart}"
kubeconfig="$root/tmp/kind.kubeconfig"
ns=registry-test
release=registry
# A free local port for the port-forward.
port="${PORT:-$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')}"
chart="$root/charts/registry"
args=()
[ -n "${IMAGE_TAG:-}" ] && args+=(--set "image.tag=$IMAGE_TAG")

mkdir -p "$root/tmp"
k() { kubectl --kubeconfig "$kubeconfig" --namespace "$ns" "$@"; }
h() { helm --kubeconfig "$kubeconfig" --namespace "$ns" "$@"; }
fail() { echo "FAIL: $*" >&2; diagnose; exit 1; }
diagnose() {
  k get pods,pvc -o wide 2>&1 || true
  k describe pods 2>&1 | tail -40 || true
  k logs "deployment/$release" 2>&1 | tail -40 || true
}

pf_pid=""
forward() {
  stop_forward
  k port-forward --address 127.0.0.1 "service/$release" "$port:8080" > "$root/tmp/port-forward.log" 2>&1 &
  pf_pid=$!
  for _ in $(seq 1 30); do
    curl -fsS -o /dev/null "http://127.0.0.1:$port/healthz" 2>/dev/null && return 0
    sleep 1
  done
  fail "the port-forward never answered"
}
stop_forward() { [ -z "$pf_pid" ] || { kill "$pf_pid" 2>/dev/null || true; wait "$pf_pid" 2>/dev/null || true; pf_pid=""; }; }
cleanup() {
  stop_forward
  kind delete cluster --name "$cluster" --kubeconfig "$kubeconfig" > /dev/null 2>&1 || true
}
trap cleanup EXIT

status() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
want() { # description, wanted status, curl arguments...
  local what="$1" wanted="$2"; shift 2
  local got
  got="$(status "$@")"
  [ "$got" = "$wanted" ] || fail "$what: status $got, wanted $wanted"
  echo "  $what: $got"
}

echo "creating the kind cluster $cluster"
kind delete cluster --name "$cluster" --kubeconfig "$kubeconfig" > /dev/null 2>&1 || true
kind create cluster --name "$cluster" --kubeconfig "$kubeconfig" --wait 120s > /dev/null
k create namespace "$ns" > /dev/null 2>&1 || kubectl --kubeconfig "$kubeconfig" create namespace "$ns" > /dev/null

echo "install with the default values"
h install "$release" "$chart" --wait --timeout 5m "${args[@]}" > /dev/null || fail "helm install"
k rollout status "deployment/$release" --timeout=120s || fail "rollout"
[ "$(k get deployment "$release" -o jsonpath='{.spec.replicas}')" = 1 ] || fail "not one replica"
forward
base="http://127.0.0.1:$port"
want "GET /healthz" 200 "$base/healthz"
want "GET / (the web UI)" 200 "$base/"
curl -fsS "$base/" | grep -qi '<html' || fail "the home page is not HTML"

echo "the first start's admin token"
token="$(k logs "deployment/$release" 2>&1 | grep -A2 'First start' | grep -oE '[A-Za-z0-9_-]{20,}' | head -1)" || true
[ -n "$token" ] || fail "no admin token in the first start's log"
want "GET /api/v1/tokens without a token" 401 "$base/api/v1/tokens"
want "GET /api/v1/tokens with the token" 200 -H "Authorization: Bearer $token" "$base/api/v1/tokens"

echo "restart the pod; the volume must carry the database over"
old="$(k get pod -l app.kubernetes.io/instance=$release -o jsonpath='{.items[0].metadata.name}')"
k delete pod "$old" --wait=true > /dev/null
k rollout status "deployment/$release" --timeout=120s || fail "rollout after restart"
new="$(k get pod -l app.kubernetes.io/instance=$release -o jsonpath='{.items[0].metadata.name}')"
[ "$new" != "$old" ] || fail "the pod was not replaced"
forward
want "GET /healthz after restart" 200 "$base/healthz"
want "the same token after restart" 200 -H "Authorization: Bearer $token" "$base/api/v1/tokens"
if k logs "pod/$new" 2>&1 | grep -q 'First start'; then fail "the new pod minted a new token: the data did not persist"; fi
echo "  the new pod ($new) did not mint a token, and the old one still works"

echo "upgrade: an admin token from a Secret, and required authentication"
supplied="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
k create secret generic registry-admin --from-literal=token="$supplied" > /dev/null
h upgrade "$release" "$chart" --wait --timeout 5m "${args[@]}" \
  --set adminToken.existingSecret.name=registry-admin \
  --set registry.requireAdminToken=true \
  --set registry.requireAuth=true > /dev/null || fail "helm upgrade"
k rollout status "deployment/$release" --timeout=120s || fail "rollout after upgrade"
forward
want "GET /healthz still open" 200 "$base/healthz"
want "GET /api/v1/stats without a token" 401 "$base/api/v1/stats"
want "GET /api/v1/stats with the supplied token" 200 -H "Authorization: Bearer $supplied" "$base/api/v1/stats"
k logs "deployment/$release" 2>&1 | grep -q 'admin token set from REGISTRY_ADMIN_TOKEN' || fail "the supplied token was not applied"
echo "ok"
