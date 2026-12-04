import assert from 'node:assert/strict'
import { copyFileSync, mkdirSync, readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const sourceDir = path.join(root, 'static/audio')
const targetDir = path.join(root, 'nativeResources/ios/Resources')
const sounds = [
  ['message-notification.wav', 'linkx-message.wav'],
]

mkdirSync(targetDir, { recursive: true })
for (const [sourceName, targetName] of sounds) {
  const source = path.join(sourceDir, sourceName)
  const target = path.join(targetDir, targetName)
  copyFileSync(source, target)
  assert.deepEqual(readFileSync(target), readFileSync(source), `${targetName} was not copied exactly`)
}

// The APNs call sound is deliberately independent from the short foreground
// ringtone. iOS plays a custom notification sound only once, while the
// foreground player loops its own asset until the call ends.
const callSound = path.join(targetDir, 'linkx-call.wav')
const callSoundData = readFileSync(callSound)
const callSoundDuration = readPCMWavDuration(callSoundData)
assert.ok(callSoundDuration >= 28 && callSoundDuration < 30, `linkx-call.wav must be 28-30 seconds, got ${callSoundDuration.toFixed(3)}`)

console.log('iOS APNs sounds synced to native Main Bundle resources')

function readPCMWavDuration(data) {
  assert.equal(data.toString('ascii', 0, 4), 'RIFF', 'APNs call sound must be a RIFF WAV file')
  assert.equal(data.toString('ascii', 8, 12), 'WAVE', 'APNs call sound must be a WAVE file')
  let offset = 12
  let byteRate = 0
  let audioBytes = 0
  while (offset + 8 <= data.length) {
    const chunk = data.toString('ascii', offset, offset + 4)
    const size = data.readUInt32LE(offset + 4)
    if (chunk === 'fmt ' && size >= 16) byteRate = data.readUInt32LE(offset + 16)
    if (chunk === 'data') audioBytes = size
    offset += 8 + size + (size % 2)
  }
  assert.ok(byteRate > 0 && audioBytes > 0, 'APNs call sound must contain PCM format and audio data chunks')
  return audioBytes / byteRate
}
