import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { programClock, programKind } from '../utils/liveProgram.js'

const page = readFileSync(new URL('../pages/live/index.vue', import.meta.url), 'utf8')

assert.equal(programKind({ name: 'song.mp3', type: '' }), 'audio')
assert.equal(programKind({ name: 'clip.mp4', type: 'video/mp4' }), 'video')
assert.equal(programKind({ name: 'notes.txt', type: 'text/plain' }), '')
assert.equal(programClock(65, 125), '1:05 / 2:05')

assert.match(page, /选择音乐或视频/)
assert.match(page, /programKind/)
assert.match(page, /createMediaElementSource/)
assert.match(page, /appendChild\(media\)/)
assert.match(page, /media\.muted = false/)
assert.match(page, /programPictureCanvas\.captureStream/)
assert.doesNotMatch(page, /programMedia\.captureStream|media\.captureStream/)
assert.match(page, /programVideoOn\.value/)
assert.match(page, /cameraEnabled\.value \|\| placeholderTrack \|\| programVideoOn\.value/)

console.log('live program ok')
