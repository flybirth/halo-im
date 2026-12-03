import assert from 'node:assert/strict'
import { existsSync, readFileSync, statSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const read = (relativePath) => readFileSync(path.join(root, relativePath), 'utf8')

const store = read('store/call.js')
const ringtone = read('services/call-ringtone.js')
const asset = path.join(root, 'static/audio/call-ringtone.wav')

assert.ok(existsSync(asset) && statSync(asset).size > 1024, 'the App ringtone asset must be bundled')
assert.match(ringtone, /plus\.audio\?\.createPlayer/, 'App ringtone must prefer native audio playback')
assert.match(ringtone, /export function startCallRingtone/, 'ringtone service must expose start')
assert.match(ringtone, /export function stopCallRingtone/, 'ringtone service must expose stop')
assert.match(ringtone, /isAndroidAppRuntime\(\)[\s\S]*?startAndroidIncomingRingtone\(\)/,
  'Android ringing must start in the KeepAlive service so lockscreen hangup can stop it')
assert.match(ringtone, /function stopCallRingtone\(\)[\s\S]*?stopAndroidIncomingRingtone\(\)/,
  'every JS stop path must also stop the Android KeepAlive ringtone')
assert.match(store, /Only an active native CallKit call owns the ringtone[\s\S]*?if \(!isCallKitCall\(signalRoomName, callUUID\.value\)\) startCallRingtone\(\)/,
  'an OpenIM invitation must suppress JS audio only while the same native CallKit call is active')
assert.match(store, /!\['ringing', 'calling'\]\.includes\(data\.status\)[\s\S]*?status\.value = data\.status\s*\n\s*if \(!isCallKitCall\(data\.roomName, callUUID\.value\)\) startCallRingtone\(\)/,
  'validated incoming or outgoing status recovery must ring unless the same CallKit call is active')
const restoredRing = store.match(/status\.value = data\.status\s*\n\s*if \(!isCallKitCall\(data\.roomName, callUUID\.value\)\) startCallRingtone\(\)/)?.[0]
assert.ok(restoredRing)
for (const state of ['ringing', 'calling']) for (const ownedByCallKit of [false, true]) {
  let rings = 0
  const status = { value: 'idle' }
  new Function('status', 'data', 'callUUID', 'isCallKitCall', 'startCallRingtone', restoredRing)(
    status, { status: state, roomName: 'synthetic-room' }, { value: 'synthetic-uuid' },
    (room, uuid) => { assert.equal(room, 'synthetic-room'); assert.equal(uuid, 'synthetic-uuid'); return ownedByCallKit }, () => rings++)
  assert.equal(status.value, state); assert.equal(rings, ownedByCallKit ? 0 : 1)
}
assert.match(store, /status\.value = 'calling'\s*\n\s*if \(!callAccepted\) startCallRingtone\(\)/,
  'the caller must hear ringback while waiting for audio or video calls to be answered')
assert.match(store, /if \(action === 2 && direction\.value === 'outgoing'\) \{[\s\S]*?if \(!isActive\.value\) return true[\s\S]*?stopCallRingtone\(\)/,
  'an accept signal must immediately stop caller ringback')
assert.match(store, /data\.status === 'in_call'[\s\S]*?\{\s*stopCallRingtone\(\)\s*clearCallTimeout\(\)/,
  'polling-based call acceptance must immediately stop caller ringback')
assert.match(store, /timeoutTimer = setTimeout\(async \(\) => \{[\s\S]*?stopCallRingtone\(\)/,
  'call timeout cleanup must stop ringtone before waiting for network requests')
assert.match(store, /async function acceptIncoming\([^)]*\)[\s\S]*?stopCallRingtone\(\)/,
  'answering an incoming call must stop the ringtone')
assert.match(store, /function finishLocally\([\s\S]*?stopCallRingtone\(\)/,
  'every terminal call path must stop the ringtone')
assert.match(store, /function resetState\(\)[\s\S]*?stopCallRingtone\(\)/,
  'call reset must clean up the ringtone player')

console.log('Call ringtone contract: PASS')
