#!/bin/bash
# Builds and smoke tests a candidate on an x86_64 host without an NPU.
# Needs Docker with arm64 emulation, curl and ffmpeg with flite.
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# != 1 || $1 != sha256:* ]]; then echo "Usage: $0 sha256:<upstream arm64 digest>" >&2; exit 2; fi
image=storyteller-rk3588
upstream=registry.gitlab.com/storyteller-platform/storyteller@$1
model=model/quartznet15x5-en

mkdir -p "$model" build
while read -r hash file; do
  [[ -f $model/$file ]] || curl -fsSL --retry 3 -o "$model/$file" \
    "https://gitlab.com/api/v4/projects/67994333/packages/ml_models/3023100/files/$file"
  echo "$hash  $model/$file" | sha256sum -c -
done <<'EOF'
3a4cf199c53475ae752694bb65989c05755bf6920d8ac8aaf51581a1021bdf2c model.onnx
b3db23b8d2a51f1732e92305d5d6fc9fdc9b47013da66b330d36ce50a259a6db model.safetensors
63817123d5a0c6821df1bc88e059c8f771e64972fb31639c2dc9594488e85418 config.json
030853bf8c7ccc1e0673cd8359ccc7c91ea507d2adab6be7c7789e24013a86aa vocab.txt
EOF

# Rockchip's x86_64 compiler converts without an NPU.
docker build --target compiler -t "$image:compiler" .
docker run --rm --network none --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -v "$PWD/model:/models:ro" -v "$PWD/build:/output" "$image:compiler"

docker build --platform linux/arm64 --build-arg "STORYTELLER_IMAGE=$upstream" -t "$image:candidate" .

test_id=$(docker run -d --platform linux/arm64 --network none --tmpfs /data:uid=1000,gid=1000 \
  --mount "type=bind,src=$PWD/$model,dst=/models/quartznet15x5-en,readonly" \
  -e STORYTELLER_SECRET_KEY="$(head -c 32 /dev/urandom | base64)" "$image:candidate")
trap 'docker rm -f "$test_id" >/dev/null' EXIT
trap 'exit 1' HUP INT TERM
if ! timeout 300 docker exec "$test_id" curl -fsS --retry 100 --retry-delay 3 --retry-connrefused \
    http://127.0.0.1:8001/api/health; then
  docker logs --tail 50 "$test_id"
  exit 1
fi
echo

# With no NPU, the patched worker must try it and fall back to CPU. Emulated
# inference is slow: allow several minutes per 38 s window.
if ! result=$(ffmpeg -v error -f lavfi -i "flite=text='We followed the river all the way to the sea.':voice=slt" \
    -af 'aresample=16000,aloop=loop=-1:size=160000' -t 38 -f f32le - |
    timeout 1500 docker exec -i --user storyteller "$test_id" node --input-type=module -e "$(cat check.mjs)" 2>&1); then
  echo "$result"
  exit 1
fi
echo "$result"
grep -q '^\[rk3588\] Switching to CPU:' <<<"$result" || {
  echo 'The patched worker never tried the NPU.' >&2
  exit 1
}
echo "Candidate for $1 passed the hosted checks. It is NOT verified on RK3588 hardware."
