import { spawn } from 'node:child_process'
import { createHash } from 'node:crypto'
import { readFile } from 'node:fs/promises'
import { InferenceSession, Tensor } from 'onnxruntime-node'

const dir = '/opt/rknn'
const modelHash = '3a4cf199c53475ae752694bb65989c05755bf6920d8ac8aaf51581a1021bdf2c'

export async function createQuartzSession(path, options) {
  const cpu = await InferenceSession.create(path, options)
  if (!path.endsWith('/quartznet15x5-en/model.onnx') || options.executionProviders[0] !== 'cpu') return cpu
  if (createHash('sha256').update(await readFile(path)).digest('hex') !== modelHash) return cpu

  let front, tail, child, replies, closed
  let disabled = false
  let busy = false
  async function stopEncoder() {
    if (!child) return
    child.stdin.end()
    const deadline = setTimeout(() => child.kill('SIGKILL'), 1000)
    await closed
    clearTimeout(deadline)
    child = null
  }
  return {
    inputNames: cpu.inputNames,
    outputNames: cpu.outputNames,
    async run(feeds) {
      // Short chapter tails and larger batches need the dynamic ONNX graph.
      if (disabled || busy || feeds.signal.dims.join() !== '1,1,608512') return cpu.run(feeds)
      busy = true
      let timeout
      try {
        if (!child) {
          front = await InferenceSession.create(`${dir}/front.onnx`, options)
          tail = await InferenceSession.create(`${dir}/tail.onnx`, options)
          child = spawn(`${dir}/encoder`, [], { cwd: dir, stdio: ['pipe', 'pipe', 'inherit'] })
          closed = new Promise(resolve => child.once('close', resolve))
          // An early spawn failure can precede the first iterator read.
          // Close the stream without emitting an unhandled error in the worker.
          child.stdout.on('error', () => child.kill())
          child.on('error', () => child.stdout.destroy())
          child.stdin.on('error', () => child.stdout.destroy())
          replies = child.stdout[Symbol.asyncIterator]()
        }
        const { audio_signal } = await front.run(feeds)
        timeout = setTimeout(() => child?.kill('SIGKILL'), 15000)
        child.stdin.write(audio_signal.data)
        const data = new Float32Array(512 * 1901)
        const bytes = new Uint8Array(data.buffer)
        for (let offset = 0; offset < bytes.length;) {
          const { value, done } = await replies.next()
          if (done) throw new Error('RKNN encoder stopped')
          bytes.set(value, offset)
          offset += value.length
        }
        if (!data.every(Number.isFinite)) throw new Error('Nonfinite RKNN output')
        const result = await tail.run({ 'encoder.15.relu.out': new Tensor('float32', data, [1, 512, 1901]) })
        console.info('[rk3588] QuartzNet: encoded 38 s on NPU')
        return result
      } catch (error) {
        disabled = true
        await stopEncoder()
        console.warn('[rk3588] Switching to CPU:', error.message)
        return cpu.run(feeds)
      } finally {
        clearTimeout(timeout)
        busy = false
      }
    },
    async release() {
      await stopEncoder()
      await Promise.all([front?.release(), tail?.release(), cpu.release()])
    },
  }
}
