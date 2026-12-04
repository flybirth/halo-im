import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const store = readFileSync(path.join(root, 'store/call.js'), 'utf8')
const page = readFileSync(path.join(root, 'pages/call/index.vue'), 'utf8')

const outgoing = store.match(/async function startOutgoing[\s\S]*?async function acceptIncoming/)?.[0] || ''
const incoming = store.match(/async function acceptIncoming[\s\S]*?async function rejectIncoming/)?.[0] || ''
const pageAccept = page.match(/async function acceptIncoming[\s\S]*?function unlockAudioPlayback/)?.[0] || ''

assert.match(store, /let preparedLocalMediaStream\s*=\s*null/, 'call store must retain gesture-authorized H5 media until room connection')
assert.ok(outgoing.indexOf('prepareH5LocalMedia') < outgoing.indexOf('initiateCall'), 'outgoing video must request camera before the signaling API call')
assert.ok(incoming.indexOf('prepareH5LocalMedia') < incoming.indexOf('respondCall'), 'incoming video must request camera before the accept API call')
assert.match(store, /takePreparedLocalMediaStream\(\)\s*\|\|\s*await navigator\.mediaDevices\.getUserMedia/, 'room publishing must reuse prepared H5 media')
assert.match(store, /microphoneEnabled\s*&&\s*videoEnabled\s*&&\s*isH5Runtime\(\)\s*&&\s*canUseBrowserMediaCapture\(\)/, 'browser capture must be restricted to H5 runtimes')
assert.match(store, /preservePreparedMedia:\s*true/, 'room setup must not stop gesture-authorized tracks')
assert.match(store, /releasePreparedLocalMedia\(\)[\s\S]*?track\.stop\(\)/, 'unused prepared media must be stopped during cleanup')
assert.ok(pageAccept.indexOf('callStore.acceptIncoming()') < pageAccept.indexOf('callStore.unlockAudioPlayback()'), 'accept click must start camera capture before awaiting audio work')

console.log('Call camera bootstrap contract: PASS')
