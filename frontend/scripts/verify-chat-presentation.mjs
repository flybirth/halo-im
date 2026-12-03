import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { parseMessageByType } from '../utils/imCommon.js'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const chat = readFileSync(path.join(root, 'pages/conversation/chat/index.vue'), 'utf8')

assert.match(chat, /height:\s*100vh[\s\S]*?height:\s*100dvh/, 'chat must use a 100vh fallback followed by 100dvh')
assert.match(chat, /\.message-list\s*\{[\s\S]*?flex:\s*1;[\s\S]*?min-height:\s*0;[\s\S]*?overflow:\s*hidden;/, 'the message list must shrink when a multi-row attachment drawer opens')
assert.doesNotMatch(chat, /#f46f4c|rgba\(244\s*,\s*111\s*,\s*76|#f57c5d|#e85b39|#fff0e9/i, 'chat must not contain coral branding')
assert.doesNotMatch(chat, /<text[^>]*class="(?:call-icon|settings-icon|action-icon|emoji-btn)"[^>]*>\s*(?:语|视|设|图|拍|文|表)\s*<\/text>/, 'chat must not use single Chinese characters as icons')
assert.equal((chat.match(/v-if="canStartCall"/g) || []).length, 2, 'one-to-one call actions must exclude official customer service')
assert.match(chat, /const canStartCall = computed\([\s\S]*?localCallAccessDenied\([\s\S]*?isOfficialCustomerService/, 'call actions must reuse the shared friend, block and official gate')
assert.match(chat, /v-if="!isCurrentOfficialService"[\s\S]*?class="composer-voice-button"/, 'official customer service must not expose voice recording')
assert.match(chat, /isCurrentOfficialService\.value && msg\?\.contentType === MessageType\.Sound/, 'official customer service voice restriction must also be enforced before send')
assert.doesNotMatch(chat, />\s*位置\s*</, 'location attachment is outside the accepted scope')
assert.match(chat, /\.chatroom-uikit-h5 \.chat-tool-button \{ width:\s*44px; height:\s*44px; min-width:\s*44px; min-height:\s*44px;/, 'H5 chat header actions must keep the 44px touch target in the final redesign override')
assert.match(chat, /\.chatroom-uikit-h5 \.emoji-btn \{ width:\s*24px; height:\s*24px;[\s\S]*?padding:\s*4px;/, 'the H5 emoji action must remain inside the reference composer field')
assert.match(chat, /class="composer-send"[^>]*@click="sendText"/, 'the multi-line composer must expose an explicit send action')
assert.match(chat, /<textarea[\s\S]*?@keydown="handleComposerKeydown"/, 'the shared H5 and App composer must support desktop Enter handling')
assert.doesNotMatch(chat, /<textarea[\s\S]*?@confirm="sendText"/, 'mobile textarea Return must insert a line break instead of sending')
assert.equal((chat.match(/:maxlength="-1"/g) || []).length, 1, 'the shared H5 and App composer must accept complete pasted clipboard text')
assert.match(chat, /function messageTextForClipboard[\s\S]*?textElem\?\.content\?\.text[\s\S]*?atTextElem\?\.text/, 'message copying must resolve the complete text payload through one shared path')
assert.doesNotMatch(chat, /function messageTextForClipboard[\s\S]{0,300}?(?:slice|substring|substr)\(/, 'message copying must never truncate the clipboard payload')
assert.match(chat, /:aria-label="voiceMode \? '切换到文字输入' : '切换到语音输入'"[\s\S]*?:src="voiceMode \? '\/static\/icons\/keyboard\.png' : '\/static\/icons\/mic\.png'"/, 'the trailing composer action must switch between voice and keyboard modes')
assert.match(chat, /\.chatroom-uikit-h5 \.plus-btn \{ width:\s*32px; height:\s*32px; min-width:\s*32px!important; min-height:\s*32px!important; flex-basis:\s*32px; padding:\s*6px;/, 'the H5 attachment action must use the reference fixed leading control')
assert.match(chat, /\.chatroom-uikit-h5 \.composer-field \{[\s\S]*?min-height:\s*36px;[\s\S]*?background:\s*var\(--chatroom-field\)/, 'the H5 composer must use the reference slate capsule')
assert.match(chat, /\.chatroom-uikit-h5 \.chat-input \{[\s\S]*?min-height:\s*22px!important;[\s\S]*?background:\s*transparent!important/, 'the input must remain transparent inside the composer capsule')
assert.match(chat, /\.chat-input \{[\s\S]*?min-height:\s*22px;[\s\S]*?max-height:\s*88px;/, 'the composer must start at one line and cap around four lines')
assert.match(chat, /\.chatroom-uikit-h5 \.chat-input-area \{ max-height: 88px; overflow-y: auto/, 'H5 composer overflow must scroll after the max height')
assert.match(chat, /\.chat-footer[\s\S]*?safe-area-inset-bottom/, 'composer must account for the bottom safe area')
assert.match(chat, /\.chatroom-uikit-h5 \.bubble-self \{[\s\S]*?color:\s*#fff;[\s\S]*?background:\s*var\(--chatroom-primary\)/, 'H5 outgoing bubbles must use the redesign reference blue surface')
assert.match(chat, /\.app-message-bubble\.is-self \.quoted-card\s*\{[\s\S]*?border-left-color:\s*rgba\(255,255,255,[^)]+\)[\s\S]*?background:\s*rgba\(255,255,255,[^)]+\)/, 'App outgoing quote cards must use a translucent white surface on the blue bubble')
assert.match(chat, /\.app-message-bubble\.is-self \.quoted-author\s*\{\s*color:\s*#fff[\s\S]*?\.app-message-bubble\.is-self \.quoted-preview\s*\{\s*color:\s*rgba\(255,255,255,[^)]+\)/, 'App outgoing quote metadata must retain readable white contrast')
assert.match(chat, /\.notification-text[\s\S]*?background:\s*transparent/, 'system notices must not look like action pills')
assert.match(chat, /v-if="isNotificationMsg\(msg\)" class="message-item notification-message"[\s\S]*?class="h5-outer-avatar"[\s\S]*?class="bubble"[\s\S]*?\[\{\{ getNotificationText\(msg\) \}\}\]/, 'H5 system notifications must use the reference incoming-message bubble')
assert.match(chat, /\.chatroom-uikit-h5 \.time-text[\s\S]*?background:\s*rgba\(226,232,240,\.64\)/, 'H5 time dividers must use the redesign reference quiet capsule')
assert.match(chat, /['"]bubble-emoji-only['"]/, 'emoji-only messages must be able to shed the text bubble')
assert.match(chat, /function shouldShowMessageStatus[\s\S]*?return hasGroupReadStats\(msg\)/, 'group sent messages without read statistics must not repeat a noisy sent label')
assert.match(chat, /@input="handleComposerInput"/, 'typing an at sign must open group mention selection')
assert.match(chat, /function isMessageMentioningMe[\s\S]*?isAtSelf === true[\s\S]*?atUserList\.includes\(selfUserID\)/, 'incoming group messages that mention the current user must use SDK mention metadata')
assert.match(chat, /\.msg-at-text\.mentions-me \.app-message-text,[\s\S]*?color:\s*#1558ff/, 'messages that mention the current user must use a distinct brand-blue foreground')
assert.match(chat, /\.chatroom-uikit-h5 \.mention-shortcut \{ width:\s*24px; height:\s*24px;/, 'the group mention shortcut must fit the reference composer structure')
assert.match(chat, /v-if="msg\.sendID !== getLoginUserIDSync\(\)"[\s\S]*?class="h5-outer-avatar"/, 'H5 must render avatars only for incoming messages')
assert.doesNotMatch(chat, /v-if="msg\.sendID === getLoginUserIDSync\(\)"[\s\S]{0,160}?h5-outer-avatar/, 'H5 self messages must not render an avatar')
assert.match(chat, /\.chatroom-uikit-h5 \.action-bar \{[\s\S]*?grid-template-columns:\s*repeat\(4,minmax\(0,1fr\)\)/, 'the attachment drawer must use the reference four-column layout')
assert.match(chat, /class="voice-stop-button"/, 'voice playback must expose a direct stop control')
assert.doesNotMatch(chat, /Math\.max\(currentTime,\s*Number\(context\.duration/, 'voice playback must not admit an infinite media duration')
assert.match(chat, /#ifdef APP-PLUS[\s\S]*?<MyAvatar[\s\S]*?:src="appMessageAvatar\(msg\)"[\s\S]*?#endif/, 'App message rows must render sender avatars')
assert.match(chat, /function appMessageAvatar[\s\S]*?currentConversation\.value\?\.faceURL/, 'App message avatars must recover from current conversation data')
assert.doesNotMatch(chat, /<text class="msg-text">\[自定义消息\]<\/text>/, 'H5 custom messages must use the shared business-message parser')
assert.doesNotMatch(chat, /red.?packet|红包|api\/wallet|api\/redPacket/i, 'chat must not retain wallet or red-packet product behavior')
assert.doesNotMatch(chat, /class="action-item"[^>]*@click="toggleVoiceMode"/, 'the attachment drawer must not expose a duplicate voice entry')
assert.match(chat, /v-if="isGroup" class="action-item" @click="openGroupInvite"[\s\S]*?reference-user-plus-blue\.png[\s\S]*?>邀请</, 'every group member must have a trailing attachment-drawer invite entry')
assert.match(chat, /function openGroupInvite\(\)[\s\S]*?!groupID \|\| !isGroup\.value[\s\S]*?mode=invite/, 'the group invite entry must not require a manager role')
assert.equal((chat.match(/@touchstart="beginMessageGesture\(msg, \$event\)"/g) || []).length, 2, 'H5 and App message bubbles must track touch starts for gesture disambiguation')
assert.equal((chat.match(/@touchmove="moveMessageGesture\(msg, \$event\)"/g) || []).length, 2, 'H5 and App message bubbles must track movement before longpress')
assert.match(chat, /MESSAGE_LONGPRESS_MOVE_THRESHOLD\s*=\s*12/, 'message longpress must use a movement threshold')
assert.match(chat, /function onLongPress\(msg\)\s*\{\s*if \(messageGesture\.key === messageGestureKey\(msg\) && messageGesture\.moved\) return/, 'a moved message gesture must never open the longpress action sheet')

const callMessage = (data, type = 200) => ({
  contentType: 110,
  customElem: { type, data: JSON.stringify(data) },
})
assert.equal(
  parseMessageByType(callMessage({ customType: 200, callType: 'c101', result: 'hangup', duration: 6 })),
  '语音通话 · 已接通 00:06',
  'connected voice calls must show their business result and duration',
)
assert.equal(
  parseMessageByType(callMessage({ customType: 200, callType: 'c100', result: 'cancel', duration: 0 })),
  '视频通话 · 未接通',
  'cancelled video calls must be presented as unanswered',
)
assert.equal(
  parseMessageByType(callMessage({ data: JSON.stringify({ customType: 200, callType: 100, result: 'hangup', duration: 599 }) })),
  '视频通话 · 已接通 09:59',
  'native OpenIM nested custom payloads must retain call semantics',
)
assert.equal(
  parseMessageByType({
    contentType: 110,
    customElem: JSON.stringify({
      data: '?',
      extension: JSON.stringify({
        type: 200,
        data: JSON.stringify({ call_type: 101, result: 'no_reply', duration_seconds: 0 }),
      }),
    }),
  }),
  '语音通话 · 未接通',
  'App native string custom elements must render the same call semantics as H5',
)
assert.match(chat, /app-message-bubble[\s\S]*?is-call-record[\s\S]*?isCallRecordMessage\(msg\)[\s\S]*?callRecordTitle\(msg\)[\s\S]*?callRecordResult\(msg\)/, 'App call history must use the same business card fields as H5')
assert.match(chat, /isCallRecordMessage\(msg\)[\s\S]*?callRecordTitle\(msg\)[\s\S]*?callRecordResult\(msg\)/, 'chat must render persistent voice and video call records')
assert.match(chat, /v-if="groupAnnouncement" class="group-announcement-banner"[^>]*?@click="showGroupAnnouncement"[\s\S]*?群公告[\s\S]*?\{\{ groupAnnouncement \}\}/, 'group chats must pin the current announcement content above message history')
assert.match(chat, /const groupAnnouncement\s*=\s*computed\([\s\S]*?currentGroup\?\.notification/, 'the pinned announcement must react to the authoritative current-group state')
assert.match(chat, /function showGroupAnnouncement\([\s\S]*?uni\.showModal\([\s\S]*?content:\s*groupAnnouncement\.value/, 'members must be able to open the complete pinned announcement')
assert.equal((chat.match(/class="msg-call-record"[^>]*@click\.stop="redialCall\(msg\)"/g) || []).length, 2, 'H5 and App call-history cards must both support one-tap redial')
assert.match(chat, /async function redialCall\(msg\)[\s\S]*?callRecordData\(msg\)\.callType[\s\S]*?startCall\(/, 'call-history redial must reuse the real voice/video calling flow')
assert.match(chat, /通话时长 \$\{minutes\}:\$\{seconds\}/, 'connected calls must render their duration')

console.log('Chat presentation contract: PASS')
