#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
exec 9<rknn
flock -n 9 || { echo 'Another RKNN build is running.' >&2; exit 1; }
image=storyteller-rk3588
usage() {
  echo "Usage: $0 [upstream-tag | sha256:<arm64-digest> | --check <image>]" >&2
  exit 2
}
check=
if [[ ${1:-} == --check ]]; then
  (( $# == 2 )) || usage
  check=$2
elif (( $# > 1 )); then
  usage
fi
model=data/ghost-story/models/quartznet15x5-en
echo "3a4cf199c53475ae752694bb65989c05755bf6920d8ac8aaf51581a1021bdf2c  $model/model.onnx" | sha256sum -c -
hardware=(--network none --device /dev/dri/by-path/platform-fdab0000.npu-card:/dev/dri/card1:rw
  --mount "type=bind,src=$PWD/$model,dst=/models/quartznet15x5-en,readonly")

if [[ -n $check ]]; then
  candidate=$check
  # Pull registry references so a stale local tag cannot hide a newer push.
  if [[ $candidate == *@sha256:* || $candidate == */* ]]; then
    docker pull "$candidate"
  else
    docker image inspect "$candidate" >/dev/null 2>&1 || docker pull "$candidate"
  fi
  echo "Checking $candidate $(docker image inspect "$candidate" --format '{{.RepoDigests}}')"
else
  args=()
  if (( $# )); then
    ref=:$1
    if [[ $1 == sha256:* ]]; then ref=@$1; fi
    args=(--build-arg "STORYTELLER_IMAGE=registry.gitlab.com/storyteller-platform/storyteller$ref")
  fi

  # The ARM compiler needs the NPU, which isn't accessible inside Dockerfile RUN.
  docker build --target compiler -t "$image:compiler" rknn
  mkdir -p rknn/build
  docker run --rm "${hardware[@]}" --user "$(id -u):$(id -g)" --group-add "$(stat -Lc %g /dev/dri/by-path/platform-fdab0000.npu-card)" \
    -e HOME=/tmp -v "$PWD/rknn/build:/output" "$image:compiler"
  docker build --pull "${args[@]}" -t "$image:candidate" rknn
  candidate=$(docker image inspect "$image:candidate" --format '{{.Id}}')
fi

# Check startup and inference without mounting books, credentials or the database.
test_id=$(docker run -d "${hardware[@]}" --tmpfs /data:uid=1000,gid=1000 \
  -e STORYTELLER_SECRET_KEY="$(head -c 32 /dev/urandom | base64)" "$candidate")
trap 'docker rm -f "$test_id" >/dev/null' EXIT
trap 'exit 1' HUP INT TERM
if ! timeout 120 docker exec "$test_id" curl -fsS --retry 40 --retry-delay 2 --retry-connrefused \
    http://127.0.0.1:8001/api/health; then
  echo 'Candidate failed to start; keeping the current image.' >&2
  exit 1
fi
echo
result=$(ffmpeg -v error -f lavfi -i "flite=text='We followed the river all the way to the sea.':voice=slt" \
  -af 'aresample=16000,aloop=loop=-1:size=160000' -t 38 -f f32le - |
  timeout 90 docker exec -i --user storyteller "$test_id" node --input-type=module -e "$(cat rknn/check.mjs)")
echo "$result"
grep -Fxq '[rk3588] QuartzNet: encoded 38 s on NPU' <<<"$result" || {
  echo 'NPU check failed; keeping the current image.' >&2
  exit 1
}
if [[ -n $check ]]; then
  echo "NPU check passed for $check."
  exit
fi

running=$(docker inspect --type container storyteller --format '{{.Image}}' 2>/dev/null || true)
if [[ -n $running && $running != "$candidate" ]]; then
  docker tag "$running" "$image:previous"
fi
docker tag "$candidate" "$image:current"
echo 'NPU check passed. To deploy when idle: docker compose up -d --wait web'
