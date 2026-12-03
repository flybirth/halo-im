import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const chat = readFileSync(path.join(root, 'pages/conversation/chat/index.vue'), 'utf8')

assert.match(chat, /class="composer-voice-button"/, 'microphone must be a first-level composer action')
assert.match(chat, /:aria-label="[^"]*切换到语音输入/, 'voice entry must have a discoverable label')
assert.match(chat, /v-else[\s\S]*?class="hold-to-talk"/, 'voice mode must replace the text field with a hold-to-talk control')
assert.match(chat, /@touchstart[^\n]*beginVoiceGesture/, 'touch recording must start on press')
assert.match(chat, /@touchmove[^\n]*moveVoiceGesture/, 'touch recording must support upward cancellation')
assert.match(chat, /@touchend[^\n]*finishVoiceGesture/, 'touch recording must finish and send on release')
assert.match(chat, /@touchcancel[^\n]*cancelVoiceGesture/, 'interrupted touch recording must cancel safely')
assert.match(chat, /上滑取消/, 'recording UI must explain upward cancellation')
assert.match(chat, /recordingSeconds/, 'recording UI must expose elapsed time')
assert.match(chat, /voiceRecordState[^\n]*(?:requesting|recording|sending|error)/, 'recording must model permission, active, sending and error feedback')
assert.match(chat, /class="voice-playback-progress"/, 'voice bubble must expose playback progress')
assert.match(chat, /voicePlayback\.value\.messageID/, 'playback state must be associated with one message')
assert.match(chat, /voicePlayback\.value\.state/, 'playback must model loading, playing, paused and error states')
assert.match(chat, /onCanplay/, 'playback must react when media becomes playable')
assert.match(chat, /onPlay/, 'playback must expose playing state')
assert.match(chat, /onPause/, 'playback must expose paused state')
assert.match(chat, /onTimeUpdate/, 'playback must update progress')
assert.match(chat, /onError/, 'playback must expose user-visible failure state')
assert.match(chat, /Number\.isFinite\(seconds\)/, 'voice duration must reject Infinity and NaN values')
assert.match(chat, /class="voice-stop-button"/, 'active voice playback must expose a direct stop action')
assert.match(chat, /\.bubble-self \.voice-control-icon\s*\{\s*filter:\s*none/, 'outgoing voice controls must retain their blue source color on the light bubble')
assert.match(chat, /\.bubble-self \.voice-playback-state\s*\{[\s\S]*?color:\s*#526a91;[\s\S]*?opacity:\s*1;/, 'outgoing voice status must use a readable muted-blue foreground')
assert.match(chat, /\.bubble-self \.msg-voice,[\s\S]*?\.bubble-self \.voice-duration,[\s\S]*?color:\s*#214579;/, 'outgoing voice content and duration must use a dark-blue foreground')
assert.match(chat, /function stopVoicePlayback/, 'voice stop action must release playback state')
assert.match(chat, /@input="handleComposerInput"/, 'group composer must react when the user types an at sign')
assert.match(chat, /class="mention-shortcut"/, 'group composer must expose a first-level mention action')
assert.match(chat, /createTextAtMessage/, 'group mentions must be sent as structured at-text messages')
assert.match(chat, /\.composer-voice-button[\s\S]*?width:\s*44px[\s\S]*?height:\s*44px/, 'microphone target must be at least 44 CSS px')
assert.match(chat, /\.hold-to-talk[\s\S]*?(?:min-height|height):\s*44px/, 'hold-to-talk target must be at least 44 CSS px')

console.log('Chat voice interaction contract: PASS')
