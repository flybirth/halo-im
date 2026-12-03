import fs from 'node:fs'
import path from 'node:path'

const source = fs.readFileSync(path.join(process.cwd(), 'pages/conversation/chat/index.vue'), 'utf8')
const block = source.match(/function formatVoiceClock[\s\S]*?(?=\nasync function openFile)/)?.[0]
if (!block) throw new Error('Unable to extract voice playback functions')

const contexts = []
const uni = {
  createInnerAudioContext() {
    const callbacks = {}
    const context = {
      stopped: 0,
      destroyed: 0,
      played: 0,
      currentTime: 0,
      duration: 5,
      onCanplay(callback) { callbacks.canplay = callback },
      onPlay(callback) { callbacks.play = callback },
      onPause(callback) { callbacks.pause = callback },
      onTimeUpdate(callback) { callbacks.timeupdate = callback },
      onEnded(callback) { callbacks.ended = callback },
      onError(callback) { callbacks.error = callback },
      stop() { this.stopped += 1 },
      pause() { callbacks.pause?.() },
      destroy() { this.destroyed += 1 },
      play() { this.played += 1; callbacks.play?.() },
      emit(name, value) { callbacks[name]?.(value) },
    }
    contexts.push(context)
    return context
  },
}

const factory = new Function('uni', `
  let voiceAudioContext = null
  let voicePlaybackRequestID = 0
  const voicePlayback = { value: { messageID: '', state: 'idle', progress: 0, currentTime: 0, duration: 0, error: '' } }
  ${block}
  return { playVoice, cleanupVoicePlayback, stopVoicePlayback, voiceDurationText, getCurrent: () => voiceAudioContext, getState: () => voicePlayback.value }
`)
const audio = factory(uni)
const message = (url) => ({ clientMsgID: url, soundElem: { sourceUrl: url, duration: 5 } })
const failures = []
const check = (condition, messageText) => { if (!condition) failures.push(messageText) }

await audio.playVoice(message('fixture-one'))
const first = contexts[0]
check(first.played === 1 && audio.getCurrent() === first, 'first voice must start and become current')
check(audio.getState().state === 'playing', 'first voice must expose playing state')
first.duration = Infinity
first.emit('canplay')
check(Number.isFinite(audio.getState().duration), 'infinite browser duration must never enter playback state')
check(!/Infinity|NaN/.test(audio.voiceDurationText(message('fixture-one'))), 'rendered voice duration must never contain Infinity or NaN')

await audio.playVoice(message('fixture-two'))
const second = contexts[1]
check(first.stopped === 1 && first.destroyed === 1, 'starting a second voice must stop and destroy the first')
check(second.played === 1 && audio.getCurrent() === second, 'second voice must become current')
audio.stopVoicePlayback(message('fixture-two'))
check(second.stopped === 1 && second.destroyed === 1 && audio.getCurrent() === null, 'direct stop must release current voice playback')

await audio.playVoice(message('fixture-two-ended'))
const ended = contexts[2]

first.emit('error', { errMsg: 'late error' })
check(audio.getCurrent() === ended && ended.destroyed === 0, 'late callback from old voice must not destroy the current voice')

ended.emit('ended')
check(ended.stopped === 1 && ended.destroyed === 1 && audio.getCurrent() === null, 'ended current voice must release resources')
check(audio.getState().state === 'idle', 'ended voice must return to idle state')

if (failures.length) {
  console.error(`Chat voice cleanup tests: FAIL (${failures.length})`)
  failures.forEach((failure) => console.error(`- ${failure}`))
  process.exit(1)
}
console.log('Chat voice cleanup tests: PASS')
