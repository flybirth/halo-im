import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const source = readFileSync(new URL('../uni_modules/Linkx-TRTC/utssdk/app-android/session.uts', import.meta.url), 'utf8')
const update = source.split('  updateMeetingMemberOnUIThread(')[1].split('  removeMeetingMember(')[0]
assert.ok(update.includes('this.refreshMeetingAvatarLabelsOnUIThread();'), 'Member updates must refresh existing avatar text')
assert.ok(update.includes('this.refreshMeetingAvatarImagesOnUIThread();'), 'Member updates must apply downloaded avatar images')
assert.ok(update.includes('avatarPath'), 'Android meeting members must accept a local avatar path like iOS')
assert.ok(update.includes('this.refreshMemberLabels();'), 'Video labels must still refresh')
assert.ok(update.includes('this.refreshNativeMeetingMembers();'), 'Open member list must still refresh')
const refresh = source.split('  private refreshMeetingAvatarLabelsOnUIThread() {')[1].split('  private meetingAvatarBitmap(')[0]
for (const field of ['meetingAvatarInitials[i].text', 'meetingAvatarNames[i].text', 'meetingAvatarStates[i].text']) {
  assert.ok(refresh.includes(field), field + ' must be refreshed')
}
assert.ok(refresh.includes('id == this.localUserID'), 'Self name must use the same update path')
assert.ok(refresh.includes('memberStateIDs.indexOf(id)'), 'Match avatars by user id, not member position')
assert.doesNotMatch(refresh, /layoutParams|visibility\s*=|layoutMeetingVideoGrid|addView|removeView/, 'Text updates must not resize or reveal video/shared-screen tiles')
assert.ok(source.includes('BitmapFactory.decodeFile'), 'Android must load the same local avatar file iOS uses')
assert.ok(source.includes('meetingAvatarImages'), 'Native tiles must keep an ImageView for the real avatar')
assert.match(source, /refreshNativeMeetingMembers[\s\S]*meetingAvatarBitmap/, 'Member list rows must reuse the tile avatar bitmap')

const jsBridge = readFileSync(new URL('../services/native-trtc.js', import.meta.url), 'utf8')
assert.match(jsBridge, /member\.avatarLocalPath \|\| ''/, 'Android and iOS must both pass the local avatar path into native tiles')
assert.doesNotMatch(jsBridge, /if \(isIOSAppRuntime\(\)\) args\.push/, 'Avatar path must not be iOS-only')

const room = readFileSync(new URL('../pages/meeting/room.vue', import.meta.url), 'utf8')
assert.match(room, /if \(!isNativeAppRuntime\(\)\) return result/, 'Avatar download must run on Android as well as iOS')
assert.doesNotMatch(room, /if \(!iosNative \|\| !isNativeAppRuntime\(\)\) return result/, 'Android must not skip the meeting avatar download')
console.log('Meeting avatar label refresh contract: PASS')
