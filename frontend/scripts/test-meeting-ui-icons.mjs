import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const required = ['mic', 'mic-off', 'cam', 'cam-off', 'members', 'chat', 'more', 'hangup', 'share', 'invite', 'speaker', 'speaker-off', 'flip', 'mute-all', 'video', 'door', 'calendar', 'copy', 'delete', 'chevron-left', 'shield']

for (const name of required) {
  const png = path.join(root, 'static/meeting-icons', `${name}.png`)
  const drawable = path.join(root, 'uni_modules/Linkx-TRTC/utssdk/app-android/res/drawable', `meeting_ic_${name.replace(/-/g, '_')}.png`)
  assert.ok(existsSync(png), `missing static icon ${name}.png`)
  assert.ok(existsSync(drawable), `missing android drawable meeting_ic_${name.replace(/-/g, '_')}.png`)
}

const entry = readFileSync(path.join(root, 'pages/meeting/entry.vue'), 'utf8')
assert.match(entry, /static\/meeting-icons\/video\.png/)
assert.match(entry, /:value="code"[\s\S]*?inputmode="numeric"[\s\S]*?maxlength="9"[\s\S]*?@input="onJoinCodeInput"/, 'meeting numbers use a pasteable native input rather than a custom keypad')
const inputHandler = entry.match(/function onJoinCodeInput\(event\) \{[^]*?\n\}/)?.[0]
assert.ok(inputHandler)
for (const [value, expected] of [['123 456 789', '123456789'], ['12x34-56', '123456'], ['12345678900', '123456789'], ['', '']]) {
  const code = { value: 'old' }
  new Function('code', 'event', `${inputHandler};onJoinCodeInput(event)`)(code, { detail: { value } })
  assert.equal(code.value, expected)
}
assert.match(entry, /:disabled="loading \|\| code\.length < 6" @click="join"/, 'join remains disabled until a complete number is present')
assert.match(entry, /#2f7cff/)
assert.match(entry, /#f2f3f5/)

const room = readFileSync(path.join(root, 'pages/meeting/room.vue'), 'utf8')
assert.match(room, /static\/meeting-icons\/hangup\.png/)
assert.match(room, /static\/meeting-icons\/mic-off\.png/)
assert.match(room, /leaveDirect\(true\)/)

const android = readFileSync(path.join(root, 'uni_modules/Linkx-TRTC/utssdk/app-android/session.uts'), 'utf8')
assert.match(android, /meeting_ic_hangup/)
assert.match(android, /#F2F3F5/)
assert.match(android, /showNativeMeetingLeaveConfirm/)
assert.match(android, /ensureNativeMeetingDiscussion/)
assert.match(android, /meetingColumn/)
assert.match(android, /meetingAvatarBand/)
assert.match(android, /meeting-copy-code/)
assert.match(android, /meeting_ic_shield/)
assert.match(android, /showNativeMeetingInvite/)
assert.match(android, /meetingMoreCell/)
assert.match(android, /meeting-discussion-at/)
assert.match(android, /搜索成员/)

const ios = readFileSync(path.join(root, 'uni_modules/Linkx-TRTC/utssdk/app-ios/session.uts'), 'utf8')
assert.match(ios, /\/static\/meeting-icons\//)
assert.match(ios, /hangup\.png/)
assert.match(ios, /#F2F3F5/)
assert.match(ios, /copy-code/)
assert.match(ios, /meetingNativeMode \? 4/)
assert.match(ios, /var tileHeight: CGFloat = this\.meetingNativeMode \? tileWidth : 148\.0/, 'meeting participant tiles must follow available width rather than a fixed obsolete height')
assert.match(ios, /const avatarSize: CGFloat = this\.meetingNativeMode \? \(compactAvatars \? 40\.0 : 52\.0\) : 72\.0/, 'compact meeting avatars must fit the responsive tile')
assert.match(ios, /const avatarY: CGFloat = this\.meetingNativeMode \? \(\(height - 20\.0 - avatarSize\) \/ 2\.0\)/, 'meeting avatar layout must reserve name space and center within the actual tile')
assert.match(ios, /copy-invite/)
assert.match(ios, /leave-end/)
assert.match(ios, /邀请加入/)

console.log('Meeting UI icon and light-theme contract: PASS')
