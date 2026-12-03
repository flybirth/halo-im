import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const frontend = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const repository = path.resolve(frontend, '..')
const readFrontend = (file) => readFileSync(path.join(frontend, file), 'utf8')
const readRepository = (file) => readFileSync(path.join(repository, file), 'utf8')

const chat = readFrontend('pages/conversation/chat/index.vue')
const messageStore = readFrontend('store/message.js')
const listener = readFrontend('composables/useIMListener.js')
const attachmentCache = readFrontend('utils/attachmentCache.js')
const singleSettings = readFrontend('pages/conversation/singleSettings/index.vue')
const conversationList = readFrontend('pages/conversation/list/index.vue')
const request = readFrontend('api/request.js')
const authSession = readFrontend('services/auth-session.js')
const backendSession = readRepository('backend/app/service/AuthSessionService.php')
const backendUser = readRepository('backend/app/controller/UserController.php')
const notification = readRepository('openim-server/config/notification.yml')

assert.match(chat, /class="mention-member mention-all" @click="selectMentionAll"/, '@所有人 must be visible in the group member selector')
assert.match(chat, /function selectMentionAll[\s\S]*?getAtAllTag\(\)/, '@所有人 must use the SDK all-member tag')
assert.doesNotMatch(chat, /function selectMentionAll[\s\S]{0,300}?(?:owner|admin|manager)/i, '@所有人 must not be role restricted')

assert.match(chat, /<textarea[\s\S]*?:auto-height="true"/, 'the composer must wrap onto multiple lines')
assert.match(chat, /@linechange="handleComposerLineChange"/, 'composer height must follow line count like WeChat')
assert.match(chat, /COMPOSER_MAX_HEIGHT = 88/, 'composer growth must stop at four lines')
assert.match(chat, /function handleComposerLineChange[\s\S]*?clampComposerHeight/, 'line changes must clamp between one line and the max height')
assert.match(chat, /MESSAGE_LONGPRESS_MOVE_THRESHOLD[\s\S]*?Math\.hypot/, 'long press must be cancelled after a drag')
assert.match(chat, /handleMessageListTouchMove[\s\S]*?hideComposerKeyboard/, 'dragging the message list must dismiss the keyboard')
assert.match(messageStore, /MAX_ACTIVE_MESSAGES[\s\S]*?mergeMessages/, 'message memory must be bounded and deduplicated')
assert.match(chat, /MESSAGE_RENDER_WINDOW\s*=\s*160[\s\S]*?validMessageList\.value\.slice/, 'the chat must render a bounded message window')
assert.match(listener, /pendingUploadProgress[\s\S]*?100\)/, 'upload progress updates must be throttled')
assert.match(attachmentCache, /REMOTE_CACHE_CONCURRENCY\s*=\s*3/, 'attachment downloads must have a concurrency limit')

assert.match(chat, /createStickerPayload[\s\S]*?createCustomMessage/, 'stickers must use the stable custom-message protocol')
assert.doesNotMatch(chat, /createFaceMessage/, 'stickers must not depend on an unstable face index')

assert.match(singleSettings, />好友备注</, 'single-chat settings must expose friend remarks')
assert.match(singleSettings, /updateFriendRemark[\s\S]*?updateFriendProfile/, 'remark changes must update both backend and conversation state')
assert.match(listener, /OnJoinedGroupAdded[\s\S]*?enqueueGroupInviteNotice/, 'group invitation events must create a home notice')
assert.match(conversationList, /pendingGroupInviteNotice[\s\S]*?openInvitedGroup/, 'the conversation home must show and open invitation notices')
assert.match(readFrontend('utils/groupInviteNotice.js'), /detectJoinedGroupInvites[\s\S]*?knownIDs/, 'cold start must detect groups joined while the app was offline')
assert.match(notification, /memberInvited:[\s\S]*?offlinePush:[\s\S]*?enable:\s*true/, 'offline group invitation notification must be enabled')

assert.match(request, /refreshSession\(\)[\s\S]*?if \(!current\(\)\)[\s\S]*?performRequest\(options, true, current\)/, 'current-session legacy 401 responses must refresh and replay once while preserving the captured owner guard')
assert.match(authSession, /if \(refreshPromise && refreshIdentity === identity\)\s*\{\s*if \(!forceIMToken \|\| refreshForcesIMToken\) return refreshPromise/, 'parallel refreshes must share one promise only within the same owner/session/token identity')
assert.match(backendSession, /refresh_token_hash[\s\S]*?hashToken[\s\S]*?rotate/, 'refresh tokens must be hashed and rotated')
assert.match(backendSession, /365 \* 24 \* 3600/, 'long-lived sessions must default to 365 days')
assert.match(backendUser, /'token_version'\s*=>[\s\S]*?'session_id'\s*=>/, 'access tokens must bind to a revocable session and token version')

console.log('Nine IM issues modification contract: PASS')
