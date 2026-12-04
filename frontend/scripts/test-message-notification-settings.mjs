import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const read = (relativePath) => fs.readFileSync(path.join(root, relativePath), 'utf8')

const api = read('api/chatSetting.js')
const listener = read('composables/useIMListener.js')
const sound = read('services/message-sound.js')
const single = read('pages/conversation/singleSettings/index.vue')
const group = read('pages/conversation/groupSettings/index.vue')
const audioPath = path.join(root, 'static/audio/message-notification.wav')

assert.match(api, /export function setMute\(data\)/)
assert.match(api, /\/front\/api\/chat\/set_mute/)
assert.match(listener, /shouldPlayMessageSound/)
assert.match(listener, /playMessageNotificationSound\(\)/)
assert.match(sound, /contentType === 1403/)
assert.match(sound, /recvMsgOpt \|\| 0\) !== 2/)
assert.ok(fs.existsSync(audioPath), 'message notification audio asset must exist')
assert.ok(fs.statSync(audioPath).size > 44, 'message notification audio asset must not be empty')

for (const [name, page, chatType] of [['single', single, 1], ['group', group, 2]]) {
  assert.match(page, /消息免打扰/, `${name} settings should show mute switch`)
  assert.match(page, /const isMuted = ref\(false\)/)
  assert.match(page, /recvMsgOpt: nextRecvMsgOpt/)
  assert.match(page, /recvMsgOpt: previousRecvMsgOpt/)
  assert.match(page, /chatSettingApi\.setMute/)
  assert.match(page, new RegExp(`chat_type: ${chatType}`))
}

console.log('message notification and mute settings contract passed')
