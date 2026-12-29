#!/bin/bash
# Exercise the stock web app and a fresh Estie server without exposing ports.
set -euo pipefail
stock=$1
sidecar=$2
model=$3
hardware=()
deadline=1500 # CPU inference under ARM64 emulation can take several minutes.
if [[ -n ${4:-} ]]; then
  hardware=(--device "$4:/dev/dri/card1:rw" --group-add "$(stat -Lc %g "$4")")
  deadline=120
fi
tmp=$(mktemp -d)
net=estie-check-${tmp##*.}
web='' server='' network=''
cleanup() {
  if (( $? != 0 )); then
    for id in $web $server; do docker logs --tail 25 "$id" >&2 || true; done
  fi
  for id in $web $server; do docker rm -f "$id" >/dev/null || true; done
  if [[ -n $network ]]; then docker network rm "$network" >/dev/null || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
mkdir "$tmp/fixture"
python3 "$(dirname "$0")/estie-fixture.py" "$tmp/fixture"
network=$(docker network create --internal "$net")
key=$(openssl rand -hex 24)
server=$(docker run -d --init --network "$net" --network-alias estie "${hardware[@]}" \
  -v "$model:/models/quartznet15x5-en:ro" -e ESTIE_API_KEY="$key" "$sidecar")
web=$(docker run -d --network "$net" --tmpfs /data:uid=1000,gid=1000 \
  -e STORYTELLER_SECRET_KEY="$(openssl rand -hex 32)" -v "$tmp/fixture:/fixture:ro" "$stock")
timeout 300 docker exec "$web" curl -fsS --retry 100 --retry-delay 3 --retry-connrefused http://127.0.0.1:8001/api/health
timeout 120 docker exec "$web" curl -sS --retry 50 --retry-delay 2 --retry-connrefused http://estie:8765/v1/capabilities >/dev/null
timeout 120 docker exec -i -e TEST_KEY="$key" "$web" node --input-type=module <<'JS'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
const origin = 'http://127.0.0.1:8001'
const url = 'http://estie:8765'
const key = process.env.TEST_KEY
assert.equal((await fetch(`${url}/v1/capabilities`)).status, 401)
const caps = await fetch(`${url}/v1/capabilities`, { headers: { authorization: `Bearer ${key}` } })
assert.equal(caps.status, 200)
assert.equal((await caps.json()).protocol, 1)
// The first administrator is created by a Next.js server action, not the users API.
const manifest = JSON.parse(readFileSync('.next/server/server-reference-manifest.json'))
const actions = Object.keys(manifest.node).filter(id => manifest.node[id].workers['app/(v3)/v3/init/page'])
assert.equal(actions.length, 1)
const init = await fetch(`${origin}/v3/init`, {
  method: 'POST', headers: { origin, 'Next-Action': actions[0] },
  body: JSON.stringify([{ email: 'test@example.org', username: 'tester', fullName: 'Test Reader', password: key }]),
})
const cookie = init.headers.get('set-cookie')?.split(';')[0]
assert.ok(cookie?.startsWith('st_token='))
async function api(method, path, body) {
  const res = await fetch(`${origin}/api/v2/${path}`, {
    method, headers: { cookie, 'Content-Type': 'application/json' }, body: JSON.stringify(body),
  })
  if (!res.ok) throw Error(`${path}: ${res.status}`)
  return res
}
await api('PUT', 'settings', { ctcEngine: 'ctc-server', ctcServerUrl: url, ctcServerApiKey: key,
  ctcModel: 'quartznet15x5', ctcDtype: 'fp32', ctcBatchSize: 1 })
const book = await (await api('POST', 'books', {
  paths: ['/fixture/Coast.epub', '/fixture/Coast.m4b'], importMode: 'copy',
})).json()
await api('POST', `books/${book.uuid}/process`, {})
JS
timeout "$deadline" docker exec "$web" sh -c 'until test -s /data/assets/Coast/.storyteller/report.json && test -s /data/assets/Coast/aligned/Coast.epub; do sleep 1; done'
docker exec "$web" cat /data/assets/Coast/aligned/Coast.epub > "$tmp/result.epub"
docker exec "$web" cat /data/assets/Coast/.storyteller/report.json > "$tmp/report.json"
docker exec "$web" cat /data/assets/Coast/emissions/Coast.identity | grep -F '"engine":"ctc-server"'
docker logs "$server" > "$tmp/server.log" 2>&1
if [[ -n ${4:-} ]]; then
  grep -Fx '[rk3588] QuartzNet: encoded 38 s on NPU' "$tmp/server.log"
  if grep -F '[rk3588] Switching to CPU:' "$tmp/server.log"; then exit 1; fi
else
  grep -F '[rk3588] Switching to CPU:' "$tmp/server.log"
  if grep -Fx '[rk3588] QuartzNet: encoded 38 s on NPU' "$tmp/server.log"; then exit 1; fi
fi
python3 - "$tmp" <<'PY'
import json, sys, zipfile
from pathlib import Path
from xml.etree import ElementTree as ET
root = Path(sys.argv[1])
chapter, = json.loads((root / 'report.json').read_text())['spine']
assert chapter['status'] == 'aligned' and chapter['matchedSentenceCount'] == chapter['sentenceCount'] == 20
with zipfile.ZipFile(root / 'result.epub') as book:
    smil, = [name for name in book.namelist() if name.endswith('.smil')]
    clips = ET.fromstring(book.read(smil)).findall('.//{*}audio')
    assert len(clips) == 20
    end = 0
    for clip in clips:
        start, stop = (float(clip.attrib[k].removesuffix('s')) for k in ('clipBegin', 'clipEnd'))
        assert end <= start < stop
        end = stop
    assert end > 65
print('Stock Storyteller + Estie: all 20 sentences matched and timed.')
PY
