import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import './test-app-network-recovery.mjs'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const app = readFileSync(path.join(root, 'App.vue'), 'utf8')
const sdk = readFileSync(path.join(root, 'composables/useIMSDK.js'), 'utf8')
const listener = readFileSync(path.join(root, 'composables/useIMListener.js'), 'utf8')
const conversations = readFileSync(path.join(root, 'pages/conversation/list/index.vue'), 'utf8')
const conversationStore = readFileSync(path.join(root, 'store/conversation.js'), 'utf8')

assert.match(app, /visibilitychange/, 'H5 must recover after a hidden tab becomes visible')
assert.match(app, /pageshow/, 'H5 must recover after browser back-forward cache restoration')
assert.match(app, /addEventListener\('online'/, 'H5 must recover when network connectivity returns')
assert.match(app, /addEventListener\('online'[\s\S]*?recoverRuntime\(\{ resetSession: true \}\)/, 'a real network outage must bypass the SDK incremental reconnect path with corrupt seq state')
assert.match(app, /recoveryInFlight/, 'overlapping browser lifecycle events must share one recovery transaction')
assert.match(app, /Promise\.allSettled\([\s\S]*?getConversationList[\s\S]*?getUnReadCount[\s\S]*?initContactData[\s\S]*?pollCallStatus/, 'runtime recovery must independently refresh product-critical data')
assert.match(app, /onShow\(\(\) => \{[\s\S]*?if \(!isLoggedIn\(\) \|\| authInProgress\.value\) \{[\s\S]*?return[\s\S]*?startStatusPolling\(\)/, 'every authenticated foreground resume must restore durable incoming-call polling after startup authentication settles')
assert.doesNotMatch(app, /callPollingReady/, 'call polling readiness must not depend on an auto-login-only in-memory flag')

assert.match(sdk, /async function recoverIMConnection/, 'SDK recovery must be reusable outside initial login')
assert.match(sdk, /if \(resetSession\) return reloginForRecovery\(\)/, 'network recovery must support a serialized clean session rebuild')
assert.match(sdk, /IMSDK\.forceReconnect\(\)/, 'an apparently logged-in SDK must actively rebuild a stale socket')
assert.match(sdk, /if \(_recoveryPromise\)/, 'SDK reconnect requests must be serialized')
assert.match(sdk, /Number\(response\?\.data \?\? response/, 'login status must normalize the SDK response envelope')
assert.match(sdk, /waitForSyncResult/, 'forced reconnect must wait for an explicit SDK sync outcome')
assert.match(sdk, /result\.status === 'finished'/, 'only a completed server sync may finish forced recovery')
assert.match(sdk, /reloginForRecovery\(\)/, 'failed or timed-out incremental sync must rebuild the SDK session once')
assert.match(sdk, /await IMSDK\.logout\(\)[\s\S]*?loginSDK\(userID, token, \{ requireSync: true \}\)/, 'recovery must reset corrupt SDK sync state before a strict login')
assert.match(sdk, /const userID = getIMUserID\(\)[\s\S]*?const token = getIMToken\(\)/, 'controlled relogin must retain persisted business credentials')

assert.doesNotMatch(conversations, /conversationLoadStatus\.value === 'idle'/, 'returning to the inbox must not skip refresh solely because cached data exists')
assert.match(conversations, /getUnReadCount\(\)/, 'returning to the inbox must refresh its unread badge')
assert.match(conversationStore, /function markConversationReadLocally\(conversationID\)[\s\S]*?unreadCount:\s*0[\s\S]*?updateUnreadBadge\(unReadCount\.value\)/, 'reading a conversation must atomically clear its local unread count and tab badge')
assert.match(conversations, /await markConversationMessageAsRead\(conv\.conversationID\)[\s\S]*?conversationStore\.markConversationReadLocally\(conv\.conversationID\)/, 'opening an unread conversation must clear the tab badge immediately after the SDK accepts the read action')
assert.match(conversationStore, /function isMessageForCurrentConversation[\s\S]*?conversationID[\s\S]*?SessionType\.Group[\s\S]*?groupID[\s\S]*?userID/, 'incoming messages must match the open conversation by id, not an empty group id')
assert.match(listener, /chatViewActive[\s\S]*?isMessageForCurrentConversation\(msg\)[\s\S]*?chatViewActive/, 'unread conversations must not be marked read while the chat page is not visible')
assert.match(conversations, /if \(isSyncing\.value\) return/, 'direct inbox entry must not query OpenIM before auto-login synchronization completes')
assert.match(conversations, /if \(!isLoggedIn\(\)\)[\s\S]*?reLaunch\(\{ url: '\/pages\/login\/index' \}\)/, 'direct unauthenticated inbox entry must return to login instead of showing a false load failure')

const syncFinishStart = listener.indexOf('onOwned(Events.OnSyncServerFinish,')
const syncFinishEnd = listener.indexOf('onOwned(Events.OnSyncServerFailed,', syncFinishStart)
const syncFinishHandler = listener.slice(syncFinishStart, syncFinishEnd)
assert.ok(syncFinishStart >= 0 && syncFinishEnd > syncFinishStart, 'IM listener must expose a server-sync completion handler')
const successReady = syncFinishHandler.indexOf('notifySyncComplete()')
const successUnlock = syncFinishHandler.lastIndexOf('userStore.isSyncing = false', successReady)
const refreshStart = syncFinishHandler.indexOf('conversationStore.getConversationList()')
assert.ok(refreshStart >= 0 && successUnlock > refreshStart, 'successful sync must refresh the inbox before releasing loading; identity-failure exits may release it earlier')
assert.ok(successReady > successUnlock, 'pending login must resume only after synchronized conversations are visible')
assert.match(syncFinishHandler.slice(refreshStart, successReady), /if \(!current\(\)\) return/, 'hydration must recheck its original session before publishing sync success')

console.log('H5 runtime recovery contract: PASS')
