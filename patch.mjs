import { readdirSync, readFileSync, writeFileSync } from 'node:fs'

// esbuild changes the chunk name and import suffixes between releases.
const hooks = []
for (const file of readdirSync('work-dist')) {
  if (!file.endsWith('.mjs')) continue
  const path = `work-dist/${file}`
  const source = readFileSync(path, 'utf8')
  const pattern = /async function loadConvCtcOnnxModel\([^)]*\) \{[\s\S]*?\n\}/g
  for (const [body] of source.matchAll(pattern)) {
    const call = 'const session = await InferenceSession.create('
    if (body.split(call).length !== 2 || !body.includes('session.run(feedsFor(chunks))')) continue
    hooks.push({ path, source, body, call })
  }
}
if (hooks.length !== 1) throw Error(`Expected one compatible ConvCTC worker, found ${hooks.length}. Check upstream before upgrading.`)
const { path, source, body, call } = hooks[0]
const entry = '/usr/local/bin/entrypoint.sh'
const script = readFileSync(entry, 'utf8')
const loop = 'for _dev in /dev/kfd /dev/dri/render*'
if (script.split(loop).length !== 2) throw Error('Storyteller device permissions changed. Check entrypoint.sh.')
writeFileSync(entry, script.replace(loop, 'for _dev in /dev/dri/card1 /dev/kfd /dev/dri/render*'))
writeFileSync(path, `import { createQuartzSession } from "./rk3588.mjs";\n` +
  source.replace(body, () => body.replace(call, 'const session = await createQuartzSession(')))
writeFileSync('/opt/rk3588-worker', path)
console.log(`Patched ${path}`)
