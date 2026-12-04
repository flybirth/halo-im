import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'

function load(name, context) {
  runInNewContext(readFileSync(new URL(`../web/${name}`, import.meta.url), 'utf8'), context)
}

const sent = []
const window = { HaloPush: { postMessage: raw => sent.push(JSON.parse(raw)) } }
load('halo_shell.js', { window, setTimeout, clearTimeout })
const pending = window.haloPushInvoke(JSON.stringify({ method: 'status' }))
window.haloPushConnect('test-nonce')
await new Promise(resolve => setImmediate(resolve))
assert.equal(sent.length, 1)
assert.equal(sent[0].nonce, 'test-nonce')
assert.equal(sent[0].method, 'status')
window.haloPushReply('unrelated-page', sent[0].id, { ok: false })
window.haloPushReply('test-nonce', sent[0].id, { ok: true, value: { enabled: true } })
assert.deepEqual(JSON.parse(await pending), { ok: true, value: { enabled: true } })

const handlers = new Map()
const calls = []
const client = {
  on: (name, callback) => handlers.set(name, callback),
  enterRoom: async value => calls.push(['enter', value]),
  startLocalAudio: async () => calls.push(['audio']),
  startLocalVideo: async value => calls.push(['video', value]),
  startRemoteVideo: async value => calls.push(['remote', value]),
  exitRoom: async () => calls.push(['exit']),
  destroy: () => calls.push(['destroy']),
}
window.TRTC = {
  create: () => client,
  EVENT: new Proxy({}, { get: (_, name) => name }),
  TYPE: { SCENE_RTC: 'rtc', STREAM_TYPE_MAIN: 'main', STREAM_TYPE_SUB: 'sub' },
}
const events = []
const view = {}
load('halo_trtc.js', { window, document: { getElementById: () => view } })
const rtc = await window.haloOpenTrtc(event => events.push(JSON.parse(event)))
rtc('enter', JSON.stringify({ roomId: 123, sdkAppId: 456, userId: 'fixture', userSig: 'fake' }))
rtc('startAudio', '{}')
rtc('startVideo', '{"front":true,"id":1}')
rtc('startRemote', '{"userId":"peer","sub":false,"id":2}')
await new Promise(resolve => setImmediate(resolve))
assert.deepEqual(calls.map(([name]) => name), ['enter', 'audio', 'video', 'remote'])
assert.equal(calls[0][1].roomId, 123)
assert.equal(calls[2][1].view, view)
assert.equal(calls[3][1].streamType, 'main')
handlers.get('REMOTE_VIDEO_AVAILABLE')({ userId: 'peer', streamType: 'main' })
assert.deepEqual(events.map(event => event.name), ['entered', 'micReady', 'video'])
rtc('exit', '{}')
await new Promise(resolve => setImmediate(resolve))
assert.deepEqual(calls.slice(-2).map(([name]) => name), ['exit', 'destroy'])
assert.equal(events.at(-1).name, 'exited')

console.log('Android push bridge and Web TRTC command flow passed')
