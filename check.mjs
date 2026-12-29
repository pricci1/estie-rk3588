import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { buffer } from 'node:stream/consumers'

const worker = readFileSync('/opt/rk3588-worker', 'utf8')
const { resolveCtcRun, loadCtcModel } = await import(`./${worker}`)
const run = resolveCtcRun({ model: 'quartznet15x5', language: 'en', device: 'cpu', batchSize: 1 })
assert.equal(run.package.modelVersionId, 3023100, 'Check new QuartzNet weights before upgrading')
assert.equal(run.chunkSeconds, 38)
const pcm = await buffer(process.stdin)
const audio = new Float32Array(pcm.buffer, pcm.byteOffset, pcm.length / 4)
assert.equal(audio.length, 38 * 16000)
const model = await loadCtcModel(run, { modelDir: '/models', autoInstall: false })
try {
  // A two-item batch uses the original CPU graph, even on an NPU image.
  const [reference] = await model.compute([audio, audio])
  const [actual] = await model.compute([audio])
  assert.equal(actual.frames, 1901)
  assert.equal(actual.classes, 29)
  assert.equal(actual.values.length, reference.values.length)
  let error = 0
  for (const [i, value] of actual.values.entries()) error += Math.abs(value - reference.values[i])
  const mean = error / actual.values.length
  assert.ok(mean < 0.05, `QuartzNet mean absolute error too high: ${mean}`)
  console.log(`QuartzNet mean absolute error: ${mean}`)
} finally {
  await model[Symbol.asyncDispose]()
}
