#!/usr/bin/env bash
# Renders the chart with its default values and with each file in
# charts/registry/ci, and checks the output against the Kubernetes schemas
# with kubeconform. Then checks that wrong values are refused. Needs helm
# and kubeconform (scripts/tools.sh downloads it); no cluster, and no
# network beyond kubeconform fetching the schemas.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
chart="$root/charts/registry"
conform="${KUBECONFORM:-$(command -v kubeconform || true)}"
[ -n "$conform" ] || conform="$root/tmp/bin/kubeconform"
[ -x "$conform" ] || [ -x "$conform.exe" ] || { echo "kubeconform not found: run scripts/tools.sh" >&2; exit 1; }
k8s="${KUBERNETES_VERSION:-1.34.0}"
fail() { echo "FAIL: $*" >&2; exit 1; }

check() { # name, helm arguments...
  local name="$1"; shift
  helm template check "$chart" "$@" | "$conform" -strict -summary -kubernetes-version "$k8s" - \
    || fail "$name does not validate"
  echo "  $name"
}

echo "lint"
helm lint --strict "$chart"

echo "render and validate against Kubernetes $k8s"
check "defaults"
for f in "$chart"/ci/*.yaml; do
  check "$(basename "$f")" -f "$f"
done

echo "properties of the rendered pod"
out="$(helm template check "$chart")"
# The image follows appVersion, which the schedule raises: read it, do not
# write it here.
app="$(sed -n 's/^appVersion: "\(.*\)"$/\1/p' "$chart/Chart.yaml")"
[ -n "$app" ] || fail "cannot read appVersion from Chart.yaml"
for want in "replicas: 1" "type: Recreate" "runAsNonRoot: true" "runAsUser: 65532" "fsGroup: 65532" \
  "allowPrivilegeEscalation: false" "readOnlyRootFilesystem: true" "path: /healthz" "terminationGracePeriodSeconds: 45" "image: \"ghcr.io/model-delivery/registry:$app\""; do
  grep -qF -- "$want" <<<"$out" || fail "default render lacks: $want"
done
secrets="$(helm template check "$chart" -f "$chart/ci/s3-ingress.yaml")"
for want in "name: registry-admin" "name: registry-s3" "name: registry-upstream"; do
  grep -qF -- "$want" <<<"$secrets" || fail "no secretKeyRef to: $want"
done
if grep -qE "^ +value: .*(token|secret)" <<<"$secrets"; then fail "a secret appears as a plain value"; fi

echo "wrong values are refused"
refuse() { # name, --set arguments...
  local name="$1"; shift
  if helm template check "$chart" "$@" > /dev/null 2>&1; then fail "accepted: $name"; fi
  echo "  $name"
}
refuse "replicaCount (not a setting)" --set replicaCount=2
refuse "a typo in a section" --set registry.pullThru=true
refuse "pullThrough as a string" --set registry.pullThrough=yes
refuse "an upstream that is not a URL" --set 'registry.upstream={huggingface.co}'
refuse "a sync interval that is not a duration" --set registry.syncInterval=often
refuse "s3 without a bucket" --set s3.enabled=true
refuse "a termination grace period that is not a number" --set terminationGracePeriodSeconds=soon
refuse "a service port out of range" --set service.port=70000
refuse "an unknown service type" --set service.type=ExternalName
refuse "a volume size that is not a quantity" --set persistence.size=big
refuse "a pull policy that does not exist" --set image.pullPolicy=Sometimes
echo "ok"
