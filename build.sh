#!/bin/bash
# Build locally on RK3588 or check a published sidecar with stock Storyteller.
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")" && pwd)
image=estie-rk3588
usage() {
  echo "Usage: $0 [web-tag | sha256:<arm64-digest> | --check <sidecar-image> [web-tag | sha256:<arm64-digest>]]" >&2
  exit 2
}
check=
if [[ ${1:-} == --check ]]; then
  (( $# == 2 || $# == 3 )) || usage
  check=$2
  [[ -n $check ]] || usage
  shift 2
fi
(( $# <= 1 )) || usage
stock=registry.gitlab.com/storyteller-platform/storyteller
case ${1:-web-v3.0.0-beta.72} in
  sha256:*) stock+=@$1 ;;
  web-*) stock+=:${1:-web-v3.0.0-beta.72} ;;
  *) usage ;;
esac
exec 9<"$root"
flock -n 9 || { echo 'Another RKNN build or check is running.' >&2; exit 1; }
model=$(realpath "${QUARTZNET_MODEL_DIR:-data/ghost-story/models/quartznet15x5-en}")
npu=${RKNN_NPU_DEVICE:-/dev/dri/by-path/platform-fdab0000.npu-card}
[[ -c $npu ]] || { echo "NPU character device not found: $npu" >&2; exit 1; }
(cd "$model" && sha256sum -c "$root/quartznet.sha256")

if [[ -n $check ]]; then
  candidate=$check
  docker pull --platform linux/arm64 "$candidate"
else
  # The ARM compiler needs the NPU, which isn't accessible inside Dockerfile RUN.
  docker build --platform linux/arm64 --target compiler -t "$image:compiler" "$root"
  mkdir -p "$root/build"
  docker run --rm --network none --device "$npu:/dev/dri/card1:rw" --group-add "$(stat -Lc %g "$npu")" \
    --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$model:/models/quartznet15x5-en:ro" -v "$root/build:/output" "$image:compiler"
  docker build --pull --platform linux/arm64 -t "$image:candidate" "$root"
  candidate=$(docker image inspect "$image:candidate" --format '{{.Id}}')
fi

docker pull --platform linux/arm64 "$stock"
"$root/check-estie.sh" "$stock" "$candidate" "$model" "$npu"
if [[ -z $check ]]; then
  previous=$(docker image inspect "$image:current" --format '{{.Id}}' 2>/dev/null || true)
  if [[ -n $previous && $previous != "$candidate" ]]; then
    docker tag "$previous" "$image:previous"
  fi
  docker tag "$candidate" "$image:current"
  echo "Local sidecar ready: $image:current"
fi
echo "NPU check passed for $candidate with $stock."
