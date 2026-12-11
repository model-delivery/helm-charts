#!/usr/bin/env bash
# Downloads kind and kubeconform into a directory (default tmp/bin), each
# checked against a SHA-256 pinned here. Prints nothing but progress.
# Usage: scripts/tools.sh [directory]
set -euo pipefail

KIND_VERSION=v0.33.0
KUBECONFORM_VERSION=v0.8.0

root="$(cd "$(dirname "$0")/.." && pwd)"
dest="${1:-$root/tmp/bin}"
mkdir -p "$dest"

case "$(uname -s)" in
  Linux) os=linux ;;
  Darwin) os=darwin ;;
  MINGW* | MSYS* | CYGWIN*) os=windows ;;
  *) echo "unsupported system: $(uname -s)" >&2; exit 1 ;;
esac
case "$(uname -m)" in
  x86_64 | amd64) arch=amd64 ;;
  aarch64 | arm64) arch=arm64 ;;
  *) echo "unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac
platform="$os-$arch"
exe=""
[ "$os" = windows ] && exe=".exe"

declare -A kind_sha=(
  [linux-amd64]=aee6151561422756b764a4ae28e7f44cda5af5a9eead3cc9985112b1de8d8e0d
  [linux-arm64]=20022bee6cfcd5086cb7234d218e3454e6090022f2a8f55d1fa7fcf42c3867a2
  [darwin-amd64]=5a99f26f57246dc9319dd294803313197a0f34d33c525b3ea8b655db5916ece0
  [darwin-arm64]=0c8c7dbe5e23594a198b786c4bc13dacc101fa6196b0cb0b23a1ca44e61f4b4f
  [windows-amd64]=4b22adaa135368c5a465d56bbd8e520cbea87272a06ca00b6078e7b81515c9fc
)
declare -A conform_sha=(
  [linux-amd64]=9bc2bffbf71f261128533edaf912153948b7ff238f9a531ae6d34466ec287883
  [linux-arm64]=1f53fc8e81258197a35e8603054162a5af1de8c5af13746c71ab680d9534ed87
  [darwin-amd64]=71dbc87ac9f24099a62b93570e65aa06312ba6ac8aea63b7f86e9d999edf5a92
  [darwin-arm64]=f84f4dfbebf4a6b0b230385fa065a39ea35e02608c2b50d025dcf64775a69d67
  [windows-amd64]=e3f56102bcf4f50b034a567e2482a1c5330799983ddd655952310211aef73d93
)

verify() { # file expected
  local got
  got="$(sha256sum "$1" | cut -d' ' -f1)"
  [ "$got" = "$2" ] || { echo "checksum mismatch for $1: $got" >&2; exit 1; }
}

if [ ! -x "$dest/kind$exe" ]; then
  echo "kind $KIND_VERSION"
  curl -fsSL -o "$dest/kind$exe" "https://github.com/kubernetes-sigs/kind/releases/download/$KIND_VERSION/kind-$platform"
  verify "$dest/kind$exe" "${kind_sha[$platform]}"
  chmod +x "$dest/kind$exe"
fi

if [ ! -x "$dest/kubeconform$exe" ]; then
  echo "kubeconform $KUBECONFORM_VERSION"
  ext=tar.gz
  [ "$os" = windows ] && ext=zip
  archive="$(mktemp -d)/kubeconform.$ext"
  curl -fsSL -o "$archive" "https://github.com/yannh/kubeconform/releases/download/$KUBECONFORM_VERSION/kubeconform-$platform.$ext"
  verify "$archive" "${conform_sha[$platform]}"
  if [ "$ext" = zip ]; then
    unzip -qo "$archive" "kubeconform$exe" -d "$dest"
  else
    tar -xzf "$archive" -C "$dest" "kubeconform$exe"
  fi
  chmod +x "$dest/kubeconform$exe"
fi
