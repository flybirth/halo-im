import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const store = readFileSync(path.join(root, 'store/call.js'), 'utf8')
const page = readFileSync(path.join(root, 'pages/call/index.vue'), 'utf8')

assert.match(store, /RoomEvent\.AudioPlaybackStatusChanged/, 'store must observe LiveKit audio autoplay status')
assert.match(store, /canPlaybackAudio/, 'store must read LiveKit playback capability')
assert.match(store, /audioPlaybackBlocked/, 'store must expose blocked playback state')
assert.match(store, /audioPlaybackError/, 'store must expose audio playback failure feedback')
assert.match(store, /hasRemoteAudio/, 'store must expose whether a remote audio track is attached')
assert.match(store, /async function unlockAudioPlayback/, 'store must expose a user-gesture audio unlock action')
assert.match(store, /\.startAudio\s*\(/, 'audio unlock must resume LiveKit audio context')
assert.match(store, /await\s+element\.play\s*\(/, 'each attached remote audio element must be explicitly played')
assert.match(store, /track\.kind\s*===\s*Track\.Kind\.Audio[\s\S]*?playRemoteAudioElement/, 'subscribed remote audio tracks must enter verified playback')
assert.match(store, /element\.muted\s*=\s*false/, 'speaker routing must never mute the remote audio element')
assert.match(store, /toggleSpeaker[\s\S]*?unlockAudioPlayback/, 'output switching must retry audio playback')
assert.match(page, /audioPlaybackBlocked/, 'call page must render blocked playback state')
assert.match(page, /点击恢复声音/, 'call page must provide a user-gesture recovery control')
assert.match(page, /@click="unlockAudioPlayback"/, 'recovery control must call the store unlock action')
assert.match(page, /hasRemoteAudio/, 'call page must distinguish waiting for a remote audio track')
assert.match(page, /microphoneError/, 'call page must provide actionable microphone failure feedback')

console.log('Call audio playback contract: PASS')
