import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createDesktopCompiler, desktopStylesPlugin } from '../desktop/build/native-controls.mjs'
import { computed, ref, shallowRef, watch, reactive, effectScope } from 'vue'

const source = readFileSync(new URL('../desktop/services/desktopVoiceCapture.js', import.meta.url), 'utf8')
const { createDesktopVoiceCapture, encodeVoiceWav, voiceCaptureError } = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
const deferred = () => { let resolve, reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no }); return { promise, resolve, reject } }
const tick = () => new Promise(resolve => setImmediate(resolve))
let count = 0
async function test(name, run) { await run(); count++; console.log(`PASS ${name}`) }
function audioBuffer(seconds = 2, sampleRate = 48000, channels = 1, value = .25) {
  const length = Math.round(seconds * sampleRate)
  const inputs = Array.from({ length: channels }, (_, channel) => new Float32Array(length).fill(Array.isArray(value) ? value[channel] : value))
  return { length, sampleRate, numberOfChannels: channels, getChannelData: index => inputs[index] }
}
function harness(overrides = {}) {
  let now = 0, requested = 0, stops = 0, closes = 0, created = 0, id = 0
  const intervals = new Map(), timeouts = new Map(), urls = [], revoked = [], states = [], listeners = new Map(), recorders = []
  const track = { readyState: 'live', stop() { stops++; this.readyState = 'ended' }, addEventListener(name, fn) { listeners.set(name, fn) }, removeEventListener(name, fn) { if (listeners.get(name) === fn) listeners.delete(name) } }
  const stream = { getTracks: () => [track], getAudioTracks: () => [track] }
  class Recorder {
    static isTypeSupported(type) { return type === 'audio/webm;codecs=opus' }
    constructor(_stream, options) { this.mimeType = options.mimeType; this.state = 'inactive'; recorders.push(this) }
    start() { this.state = 'recording' }
    stop() { this.state = 'inactive'; queueMicrotask(() => { this.ondataavailable?.({ data: new Blob(['encoded fixture audio'], { type: this.mimeType }) }); this.onstop?.() }) }
  }
  class Decoder {
    constructor() { created++ }
    async decodeAudioData() { return audioBuffer() }
    async close() { closes++ }
  }
  const environment = {
    supported: () => true,
    getUserMedia: async constraints => { requested++; assert.equal(constraints.video, false); return stream },
    Recorder, AudioContext: Decoder, File, Blob,
    URL: { createObjectURL(file) { assert.equal(file.type, 'audio/wav'); const value = `blob:fixture-${urls.length}`; urls.push(value); return value }, revokeObjectURL: value => revoked.push(value) },
    now: () => now,
    setInterval(fn) { const key = ++id; intervals.set(key, fn); return key }, clearInterval: key => intervals.delete(key),
    setTimeout(fn, delay) { const key = ++id; timeouts.set(key, { fn, delay }); return key }, clearTimeout: key => timeouts.delete(key),
    ...overrides,
  }
  const capture = createDesktopVoiceCapture({ environment, onChange: value => states.push(value) })
  capture.setScope({ active: true, disabled: false, visible: true, contextKey: 'fixture-owner:alice' })
  return { capture, environment, track, stream, recorders, states, urls, revoked, intervals, timeouts, listeners,
    get requested() { return requested }, get stops() { return stops }, get closes() { return closes }, get created() { return created },
    time(value) { now = value }, tickClock(value) { now = value; for (const fn of [...intervals.values()]) fn() },
  }
}

await test('WAV header is real mono 16-bit 16 kHz PCM, not renamed encoded data', () => {
  const wav = encodeVoiceWav(audioBuffer(2))
  const view = new DataView(wav.data), bytes = Buffer.from(wav.data)
  assert.equal(bytes.toString('ascii', 0, 4), 'RIFF'); assert.equal(bytes.toString('ascii', 8, 12), 'WAVE')
  assert.equal(view.getUint16(20, true), 1); assert.equal(view.getUint16(22, true), 1)
  assert.equal(view.getUint32(24, true), 16000); assert.equal(view.getUint16(34, true), 16)
  assert.equal(view.getUint32(40, true), 64000); assert.equal(bytes.length, 64044)
  assert.equal(view.getInt16(44, true), 8192); assert.equal(wav.duration, 2)
})
await test('resampling averages stereo, clips PCM safely, caps output at 60 seconds', () => {
  const stereo = encodeVoiceWav(audioBuffer(1, 44100, 2, [1, -1]))
  assert.equal(new DataView(stereo.data).getInt16(44, true), 0)
  assert.equal(new DataView(encodeVoiceWav(audioBuffer(1, 16000, 1, 2)).data).getInt16(44, true), 32767)
  assert.equal(new DataView(encodeVoiceWav(audioBuffer(1, 16000, 1, -2)).data).getInt16(44, true), -32768)
  assert.equal(encodeVoiceWav(audioBuffer(61, 16000)).data.byteLength, 60 * 32000 + 44)
})
await test('short or malformed decoded audio is rejected with Chinese feedback', () => {
  assert.throws(() => encodeVoiceWav(audioBuffer(.5)), /至少录制 1 秒/)
  assert.throws(() => encodeVoiceWav({ sampleRate: 0, numberOfChannels: 1, length: 3 }), /录音数据无效/)
  assert.throws(() => encodeVoiceWav({ ...audioBuffer(), getChannelData: () => new Float32Array(1) }), /数据不完整/)
})
await test('constructing and scoping recorder never requests microphone or decoder', () => {
  const h = harness(); assert.equal(h.requested, 0); assert.equal(h.created, 0)
  assert.equal(h.capture.snapshot().phase, 'idle'); h.capture.dispose()
})
await test('disabled, hidden, empty context and unsupported environments never request microphone', async () => {
  for (const scope of [{ disabled: true }, { active: false }, { visible: false }, { contextKey: '' }]) {
    const h = harness(); h.capture.setScope(scope); assert.equal(await h.capture.start(), false); assert.equal(h.requested, 0)
  }
  const h = harness({ supported: () => false }); await h.capture.start(); assert.equal(h.requested, 0); assert.match(h.capture.snapshot().message, /HTTPS/)
})
await test('permission denial and missing/busy microphone have safe Chinese feedback', async () => {
  for (const [name, pattern] of [['NotAllowedError', /权限/], ['NotFoundError', /未找到麦克风/], ['NotReadableError', /其他录音或通话/]]) {
    const h = harness({ getUserMedia: async () => { throw { name } } }); await h.capture.start(); assert.equal(h.capture.snapshot().phase, 'error'); assert.match(h.capture.snapshot().message, pattern)
  }
  assert.doesNotMatch(voiceCaptureError(new Error('English SDK secret')), /English|secret/)
})
await test('duplicate start has one request; stop produces WAV preview without a send', async () => {
  const h = harness(); await h.capture.start(); assert.equal(await h.capture.start(), false); assert.equal(h.requested, 1)
  h.time(2000); assert.equal(h.capture.stop(), true); assert.equal(h.capture.stop(), false)
  await tick(); assert.equal(h.capture.snapshot().phase, 'ready'); assert.equal(h.stops, 1); assert.equal(h.closes, 1)
  const { file, duration, type } = h.capture.snapshot().result
  assert.equal(type, 'audio/wav'); assert.equal(file.type, 'audio/wav'); assert.match(file.name, /\.wav$/); assert.equal(duration, 2)
  assert.equal(Buffer.from(await file.arrayBuffer()).toString('ascii', 0, 4), 'RIFF')
  assert.equal(h.intervals.size, 0); assert.equal(h.timeouts.size, 0)
  const result = h.capture.takePrepared(); assert.equal(result.file, file); assert.equal(h.capture.takePrepared(), null)
  assert.deepEqual(h.revoked, h.urls); assert.equal(h.capture.snapshot().phase, 'idle')
})
await test('cancel during permission wait stops late tracks and never creates a recorder', async () => {
  const pending = deferred(); const h = harness({ getUserMedia: () => pending.promise })
  const starting = h.capture.start(); h.capture.cancel(); pending.resolve(h.stream); await starting
  assert.equal(h.stops, 1); assert.equal(h.recorders.length, 0); assert.equal(h.capture.snapshot().phase, 'idle')
})
await test('account/conversation/active/disabled/visibility changes stop capture and discard', async () => {
  for (const scope of [{ contextKey: 'fixture-other:alice' }, { contextKey: 'fixture-owner:bob' }, { active: false }, { disabled: true }, { visible: false }]) {
    const h = harness(); await h.capture.start(); h.capture.setScope(scope); await tick()
    assert.equal(h.stops, 1); assert.equal(h.capture.snapshot().phase, 'idle'); assert.equal(h.capture.snapshot().result, null); assert.equal(h.intervals.size, 0); assert.equal(h.urls.length, 0)
  }
})
await test('too-short capture releases tracks without preparing or uploading', async () => {
  const h = harness(); await h.capture.start(); h.time(400); h.capture.stop(); await tick()
  assert.equal(h.stops, 1); assert.equal(h.created, 0); assert.match(h.capture.snapshot().message, /至少录制 1 秒/)
})
await test('sixty-second limit stops once and prepares preview, never auto-accepts', async () => {
  const h = harness(); await h.capture.start(); h.tickClock(61000); await tick()
  assert.equal(h.stops, 1); assert.equal(h.capture.snapshot().phase, 'ready'); assert.match(h.capture.snapshot().message, /60 秒上限/)
  assert.equal(h.urls.length, 1); assert.equal(h.revoked.length, 0); h.capture.dispose()
})
await test('microphone disconnect and recorder error release resources and expose Chinese errors', async () => {
  const h = harness(); await h.capture.start(); h.listeners.get('ended')(); await tick()
  assert.equal(h.stops, 1); assert.match(h.capture.snapshot().message, /麦克风已断开/); assert.equal(h.listeners.size, 0)
  const second = harness(); await second.capture.start(); second.recorders[0].onerror({ error: 'raw English' }); await tick()
  assert.equal(second.stops, 1); assert.match(second.capture.snapshot().message, /录音中断/)
})
await test('decode errors never leak encoded blob or raw browser errors', async () => {
  let closed = 0
  const h = harness({ AudioContext: class { async decodeAudioData() { throw new Error('unsupported private codec') } async close() { closed++ } } })
  await h.capture.start(); h.time(2000); h.capture.stop(); await tick()
  assert.equal(h.capture.snapshot().phase, 'error'); assert.match(h.capture.snapshot().message, /语音处理失败/)
  assert.equal(closed, 1); assert.equal(h.urls.length, 0); assert.equal(h.capture.snapshot().result, null)
})
await test('cancellation during decode closes context and ignores late decoded result', async () => {
  const pending = deferred(); let closed = 0
  const h = harness({ AudioContext: class { decodeAudioData() { return pending.promise } async close() { closed++ } } })
  await h.capture.start(); h.time(2000); h.capture.stop(); await tick(); h.capture.setScope({ contextKey: 'fixture-owner:bob' })
  pending.resolve(audioBuffer()); await tick()
  assert.equal(closed, 1); assert.equal(h.urls.length, 0); assert.equal(h.capture.snapshot().result, null)
})
await test('decode watchdog releases resources without publishing a later result', async () => {
  const pending = deferred(); let closed = 0
  const h = harness({ AudioContext: class { decodeAudioData() { return pending.promise } async close() { closed++ } } })
  await h.capture.start(); h.time(2000); h.capture.stop(); await tick()
  Array.from(h.timeouts.values()).find(item => item.delay === 15000).fn()
  pending.resolve(audioBuffer()); await tick()
  assert.match(h.capture.snapshot().message, /处理超时/); assert.equal(closed, 1); assert.equal(h.urls.length, 0)
})
await test('ready preview cancellation and disposal revoke own URL exactly once', async () => {
  const h = harness(); await h.capture.start(); h.time(2000); h.capture.stop(); await tick()
  h.capture.cancel(); h.capture.dispose(); h.capture.dispose()
  assert.deepEqual(h.revoked, ['blob:fixture-0']); assert.equal(h.capture.takePrepared(), null)
})
await test('dispose during permission wait rejects late streams without state publication', async () => {
  const pending = deferred(); const h = harness({ getUserMedia: () => pending.promise })
  const starting = h.capture.start(); h.capture.dispose(); const states = h.states.length
  pending.resolve(h.stream); await starting
  assert.equal(h.stops, 1); assert.equal(h.states.length, states); assert.equal(await h.capture.start(), false)
})
await test('encoded capture size guard cancels before decode or URL allocation', async () => {
  const h = harness(); await h.capture.start(); h.recorders[0].ondataavailable({ data: { size: 17 * 1024 * 1024 } }); await tick()
  assert.match(h.capture.snapshot().message, /数据过大/); assert.equal(h.stops, 1); assert.equal(h.created, 0)
})

const filename = new URL('../desktop/components/DesktopVoiceRecorder.vue', import.meta.url).pathname.replace(/^\/(\w:)/, '$1')
const sfcSource = readFileSync(new URL('../desktop/components/DesktopVoiceRecorder.vue', import.meta.url), 'utf8')
await test('actual recorder SFC compiles native audio/buttons and scoped styles', () => {
  const compiler = createDesktopCompiler()
  const transformed = desktopStylesPlugin().transform(sfcSource, filename)
  const { descriptor, errors } = compiler.parse(transformed.code, { filename })
  assert.deepEqual(errors, [])
  const compiled = compiler.compileScript(descriptor, { id: 'voice-fixture', inlineTemplate: true })
  assert.match(compiled.content, /data-pc-native/)
  for (const style of descriptor.styles) assert.deepEqual(compiler.compileStyle({ source: style.content, filename, id: 'voice-fixture', scoped: style.scoped }).errors, [])
})
await test('actual component scopes and visibility cancel; only explicit prepare emits once', async () => {
  const props = reactive({ active: true, disabled: false, contextKey: 'fixture-owner:alice' })
  const events = [], mounted = [], unmounted = [], listeners = new Map(), scope = effectScope()
  const document = { hidden: false, addEventListener: (name, fn) => listeners.set(name, fn), removeEventListener: name => listeners.delete(name) }
  const calls = []; let nextResult = { file: new File(['wav'], 'fixture.wav'), duration: 2, type: 'audio/wav' }
  const mock = { setScope: value => calls.push(['scope', value]), snapshot: () => ({}), cancel: () => calls.push(['cancel']), dispose: () => calls.push(['dispose']), start: async () => calls.push(['start']), takePrepared: () => { const result = nextResult; nextResult = null; return result } }
  const script = sfcSource.match(/<script setup>([\s\S]*?)<\/script>/)[1].replace(/^import .*$/gm, '')
  const factory = new Function('computed', 'onBeforeUnmount', 'onMounted', 'ref', 'shallowRef', 'watch', 'createDesktopVoiceCapture', 'defineProps', 'defineEmits', 'document', script + '\nreturn {start,prepare,close,capture}')
  const component = scope.run(() => factory(computed, fn => unmounted.push(fn), fn => mounted.push(fn), ref, shallowRef, watch, () => mock, () => props, () => (name, value) => events.push([name, value]), document))
  mounted.forEach(fn => fn()); assert.equal(calls.some(([name]) => name === 'start'), false)
  await component.start(); assert.equal(calls.filter(([name]) => name === 'start').length, 1)
  props.contextKey = 'fixture-owner:bob'; assert.ok(events.some(([name]) => name === 'close'))
  document.hidden = true; listeners.get('visibilitychange')(); assert.equal(calls.at(-1)[1].visible, false)
  document.hidden = false; listeners.get('visibilitychange')(); component.prepare(); component.prepare()
  assert.equal(events.filter(([name]) => name === 'prepared').length, 1)
  unmounted.forEach(fn => fn()); scope.stop(); assert.equal(listeners.size, 0); assert.equal(calls.at(-1)[0], 'dispose')
})
console.log(`Desktop voice: ${count} behavioral/PCM/component groups passed (synthetic audio only; no microphone, login or send).`)
