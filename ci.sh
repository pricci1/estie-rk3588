#!/bin/bash
# Build on x86_64; smoke test the ARM64 sidecar and stock web app without an NPU.
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# != 1 || ! $1 =~ ^sha256:[0-9a-f]{64}$ ]]; then
  echo "Usage: $0 sha256:<upstream arm64 digest>" >&2
  exit 2
fi
image=estie-rk3588
stock=registry.gitlab.com/storyteller-platform/storyteller@$1
model=$PWD/model/quartznet15x5-en
checksums=$PWD/quartznet.sha256

mkdir -p "$model" build
while read -r _ file; do
  [[ -f $model/$file ]] || curl -fsSL --retry 3 -o "$model/$file" \
    "https://gitlab.com/api/v4/projects/67994333/packages/ml_models/3023100/files/$file"
done < "$checksums"
(cd "$model" && sha256sum -c "$checksums")

docker build --platform linux/amd64 --target compiler -t "$image:compiler" .
docker run --rm --network none --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -v "$model:/models/quartznet15x5-en:ro" -v "$PWD/build:/output" "$image:compiler"
docker build --platform linux/arm64 -t "$image:candidate" .
docker pull --platform linux/arm64 "$stock"
./check-estie.sh "$stock" "$image:candidate" "$model"
echo "Candidate with $stock passed the hosted checks. It is NOT verified on RK3588 hardware."
