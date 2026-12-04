import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import './test-app-network-recovery.mjs'
import './test-im-listener-ownership.mjs'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const read = (file) => readFileSync(path.join(root, file), 'utf8')

const app = read('App.vue')
const badge = read('utils/appBadge.js')
const storage = read('utils/storage.js')
const request = read('api/request.js')
const sessionExit = read('utils/sessionExit.js')
const settings = read('pages/profile/settings/index.vue')
const conversations = read('store/conversation.js')
const contacts = read('store/contact.js')
const listener = read('composables/useIMListener.js')
const chat = read('pages/conversation/chat/index.vue')
const browser = read('pages/discover/browser/index.vue')
const manifest = JSON.parse(read('manifest.json'))

assert.match(app, /uni\.onNetworkStatusChange/, 'App must observe native connectivity changes')
assert.match(app, /if \(!isConnected\)[\s\S]*?appWasOffline = true/, 'App must remember a real offline transition')
// The existing stable-network branch also retries public config while logged
// out. Real-source transition tests above verify rebuild/no-rebuild behavior.
assert.match(app, /if \(!appWasOffline\) \{[\s\S]*?return[\s\S]*?recoverRuntime\(\{ resetSession: true \}\)/, 'App must rebuild the IM session when connectivity returns')

assert.match(badge, /plus\.runtime\.setBadgeNumber\(value\)/, 'App unread count must update the launcher badge')
assert.match(conversations, /updateUnreadBadge\(unReadCount\.value\)/, 'initial unread refresh must use the shared App badge path')
assert.match(conversations, /resetConversationState\(\)[\s\S]*?unReadCount\.value = 0[\s\S]*?updateUnreadBadge\(0\)/, 'conversation reset must clear stale App badges')
// The imported real-source ownership tests invoke the actual SDK listener and
// conversation store together, asserting both unread state and badge calls.
// This versioned entry also prevents an earlier unread query overwriting it.
assert.match(listener, /OnTotalUnreadMessageCountChanged[\s\S]*?applyUnreadCount\(unwrapIMData\(result\)\)/, 'live unread events must use the versioned shared App badge path')

assert.match(storage, /export function clearClientStorage\(\)[\s\S]*?uni\.clearStorageSync\(\)/, 'logout must clear native uni storage')
assert.match(storage, /clearAuth\(\)[\s\S]*?clearUnreadBadge\(\)/, 'authentication invalidation must clear the App badge')
assert.match(badge, /updateContactApplicationBadge[\s\S]*?index:\s*1[\s\S]*?removeTabBarBadge\(\{\s*index:\s*1/, 'contact applications must update the contacts tab badge')
assert.match(contacts, /syncApplicationBadge\(\)[\s\S]*?pendingFriendCount[\s\S]*?pendingGroupCount[\s\S]*?updateContactApplicationBadge/, 'friend and group applications must share the contacts tab badge')
assert.match(request, /data\.code === 401[\s\S]*?exitExpiredSession\(/, 'expired sessions must use the shared session exit')
assert.match(sessionExit, /clearClientStorage\(\)/, 'shared session exit must clear native client storage')
assert.match(settings, /performLogout\(\)[\s\S]*?clearClientStorage\(\)/, 'manual logout must clear native client storage')
assert.doesNotMatch(request, /localStorage\.clear|sessionStorage\.clear/, 'request handling must not depend on browser-only storage APIs')
assert.doesNotMatch(settings, /localStorage\.clear|sessionStorage\.clear/, 'settings logout must not depend on browser-only storage APIs')

const appListMarker = chat.indexOf('class="app-message-line"')
const appListStart = chat.lastIndexOf('<!-- #ifdef APP-PLUS -->', appListMarker)
const appListEnd = chat.indexOf('<!-- #endif -->', appListMarker)
assert.ok(appListMarker >= 0 && appListStart >= 0 && appListEnd > appListMarker, 'App message template must remain isolated')
const appMessages = chat.slice(appListStart, appListEnd)
assert.match(appMessages, /MessageType\.AtText[\s\S]*?atTextElem\?\.quoteMessage/, 'App must render quoted at-messages')
assert.match(appMessages, /MessageType\.Quote[\s\S]*?quoteElem\?\.quoteMessage/, 'App must render quote messages')
assert.match(appMessages, /MessageType\.Face[\s\S]*?faceElem\?\.data/, 'App must render standalone face messages')
assert.match(appMessages, /Number\(msg\.status\) === 3[\s\S]*?resendMessage\(msg\)/, 'App failed messages must support tap-to-resend')
assert.match(appMessages, /shouldShowMessageStatus\(msg\)[\s\S]*?messageStatusText\(msg\)/, 'App must show the same read and send states as H5')
assert.match(appMessages, /hasGroupReadStats\(msg\)[\s\S]*?showGroupReadStats\(msg\)/, 'App group messages must expose read statistics')
assert.doesNotMatch(chat, /function appMessageStatus\(/, 'App must not retain its old send-only status implementation')

assert.match(browser, /onBackPress\(\(\) => \{[\s\S]*?canGoBack\.value[\s\S]*?goBack\(\)[\s\S]*?return true/, 'App hardware back must navigate browser history first')

assert.equal(manifest['app-plus']?.distribute?.splashscreen?.iosStyle, 'storyboard', 'iOS launch screen must remain configured')
assert.ok(manifest['app-plus']?.distribute?.icons?.android?.ldpi, 'Android ldpi icon must remain configured')
assert.ok(manifest['app-plus']?.distribute?.icons?.android?.mdpi, 'Android mdpi icon must remain configured')

console.log('App feature parity contract: PASS')
