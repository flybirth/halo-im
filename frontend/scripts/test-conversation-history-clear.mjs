import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createConversationHistoryClear, createHistoryClearPost, historyMessageSurvivesClear, conversationAfterHistoryClear, registerHistoryClearSnapshot, collectHistoryClearSnapshot } from '../utils/conversationHistoryClear.js'
import * as responses from '../utils/imResponse.js'

globalThis.fetch = async () => { throw Error('Offline fixture forbids network') }
globalThis.WebSocket = class { constructor() { throw Error('Offline fixture forbids sockets') } }
globalThis.window = {}
let checks = 0, code = 0
const test = async (name, action) => { await action(); checks++; console.log(`PASS ${name}`) }
const deferred = () => { let resolve, reject; const promise = new Promise((a, b) => { resolve = a; reject = b }); return { resolve, reject, promise } }
try {
  const { getSDK, LoginStatus } = await import('@openim/client-sdk')
  const version = JSON.parse(readFileSync(new URL('../node_modules/@openim/client-sdk/package.json', import.meta.url))).version
  const fixture = (options = {}) => {
    const sdk = getSDK(); sdk.loginStatus = LoginStatus.Logged; sdk.userID = 'synthetic-owner'
    sdk.sendHttpRequest = async () => { throw Error('SDK transport forbidden in offline fixture') }
    sdk.sendReqWaitResp = async () => { throw Error('SDK socket forbidden in offline fixture') }
    const cache = sdk.messageTrigger.cache, requests = [], events = []
    const old = { clientMsgID: 'old', seq: 4, sendTime: 40 }
    const selected = { conversationID: 'selected', userID: 'peer', showName: '合成用户', latestMsg: JSON.stringify(old), latestMsgSendTime: 40, unreadCount: 2, isPinned: true, recvMsgOpt: 2, draftText: '草稿' }
    const other = { conversationID: 'other', latestMsg: 'untouched', unreadCount: 3 }
    cache.setCachedConversations([selected, other]); cache.addCachedMaxReadSeq('selected', { maxSeq: 4, hasReadSeq: 2, maxSeqTime: 40 }); cache.addCachedMaxReadSeq('other', { maxSeq: 3, hasReadSeq: 0, maxSeqTime: 30 })
    cache.addMessagesToCache('selected', [old]); cache.addMessagesToCache('other', [{ seq: 1, clientMsgID: 'other-message' }]); cache.setTotalUnreadCount(5, 'fixture')
    sdk.triggerEvent = event => events.push(event)
    const owner = { owner: 'synthetic-owner', sdkOwner: 'synthetic-owner', session: 'session-one', origin: 'https://offline.invalid', ready: true }
    let serial = 0
    const adapter = createConversationHistoryClear({ sdk, sdkVersion: options.version || version, confirmedMessageIDs: options.confirmedMessageIDs, identity: () => ({ ...owner }), operationID: () => `offline-${++serial}`, post: async (url, data, context) => {
      requests.push({ url, data, owner: context.owner })
      if (options.post) return options.post(url, data, context)
      return url === '/msg/clear_conversation_msg' ? {} : { conversations: [{ conversationID: 'selected', ownerUserID: 'synthetic-owner', minSeq: 5 }] }
    } })
    return { sdk, cache, requests, events, owner, adapter, selected, other }
  }
  await test('installed H5 SDK lacks clear but supplies the exact declared compatibility cache APIs', () => {
    const f = fixture(); assert.equal(version, '3.8.3'); assert.equal(typeof f.sdk.clearConversationAndDeleteAllMsg, 'undefined')
    assert.equal(typeof f.cache.clearCachedConversationMessages, 'function'); assert.equal(typeof f.sdk.messageTrigger.getOneConversationAndTryChange, 'function')
  })
  await test('one existing per-conversation RPC; preserve conversation metadata and all other history', async () => {
    const f = fixture(), result = await f.adapter.clear('selected')
    assert.deepEqual(f.requests.map(r => [r.url, r.data]), [['/msg/clear_conversation_msg', { userID: 'synthetic-owner', conversationIDs: ['selected'] }], ['/conversation/get_conversations', { ownerUserID: 'synthetic-owner', conversationIDs: ['selected'] }]])
    assert.equal(result.data.minSeq, 5); assert.equal(f.adapter.boundary('selected'), 5)
    const current = f.cache.getCachedConversation('selected')
    assert.equal(current.isPinned, true); assert.equal(current.recvMsgOpt, 2); assert.equal(current.draftText, '草稿'); assert.equal(current.showName, '合成用户'); assert.equal(current.latestMsg, ''); assert.equal(current.unreadCount, 0)
    assert.equal(f.cache.getTotalUnreadCount(), 3); assert.equal(f.cache.getCachedMessageByClientMsgIDs('selected', ['old']).length, 0)
    assert.equal(f.cache.getCachedMessageByClientMsgIDs('other', ['other-message']).length, 1); assert.deepEqual(f.cache.getCachedConversation('other'), f.other)
  })
  await test('invalid target, owner, readiness and unknown SDK capability fail before every write', async () => {
    for (const id of ['', ' ', ['selected'], ' selected']) { const f = fixture(); await assert.rejects(f.adapter.clear(id), /会话信息/); assert.equal(f.requests.length, 0) }
    for (const patch of [{ owner: '' }, { sdkOwner: 'foreign' }, { session: '' }, { ready: false }]) { const f = fixture(); Object.assign(f.owner, patch); await assert.rejects(f.adapter.clear('selected')); assert.equal(f.requests.length, 0) }
    const f = fixture({ version: 'unknown' }); await assert.rejects(f.adapter.clear('selected'), /暂不支持安全/); assert.equal(f.requests.length, 0)
    const g = fixture(); g.cache.clearCachedConversationMessages = undefined; await assert.rejects(g.adapter.clear('selected'), /暂不支持安全/); assert.equal(g.requests.length, 0)
  })
  await test('failed clear leaves SDK metadata, history, unread and boundary untouched', async () => {
    const f = fixture({ post: async () => { throw Error('synthetic network') } })
    await assert.rejects(f.adapter.clear('selected'), /清空未完成/); assert.equal(f.requests.length, 1)
    assert.equal(f.cache.getCachedConversation('selected').unreadCount, 2); assert.equal(f.cache.getCachedMessageByClientMsgIDs('selected', ['old']).length, 1); assert.equal(f.adapter.boundary('selected'), 0)
  })
  await test('concurrent duplicate cannot issue a second destructive request', async () => {
    const d = deferred(), f = fixture({ post: async url => url === '/msg/clear_conversation_msg' ? d.promise : { conversations: [{ conversationID: 'selected', ownerUserID: 'synthetic-owner', minSeq: 5 }] } })
    const task = f.adapter.clear('selected'); await assert.rejects(f.adapter.clear('selected'), /正在清空/); assert.equal(f.requests.length, 1); d.resolve({}); await task
  })
  await test('read-after-ACK failure retries only read, never clears subsequently received messages', async () => {
    let fail = true
    const f = fixture({ post: async url => { if (url === '/msg/clear_conversation_msg') return {}; if (fail) throw Error('synthetic read failure'); return { conversations: [{ conversationID: 'selected', ownerUserID: 'synthetic-owner', minSeq: 5 }] } } })
    await assert.rejects(f.adapter.clear('selected'), e => e.serverCleared && /状态刷新/.test(e.message)); assert.equal(f.cache.getCachedMessageByClientMsgIDs('selected', ['old']).length, 1)
    fail = false; await f.adapter.clear('selected'); assert.equal(f.requests.filter(r => r.url === '/msg/clear_conversation_msg').length, 1)
  })
  await test('foreign or malformed readback never clears a cache or reports success', async () => {
    for (const row of [{ conversationID: 'foreign', ownerUserID: 'synthetic-owner', minSeq: 5 }, { conversationID: 'selected', ownerUserID: 'foreign', minSeq: 5 }, { conversationID: 'selected', ownerUserID: 'synthetic-owner', minSeq: 4 }, { conversationID: 'selected', ownerUserID: 'synthetic-owner', minSeq: 'bad' }]) {
      const f = fixture({ post: async url => url === '/msg/clear_conversation_msg' ? {} : { conversations: [row] } })
      await assert.rejects(f.adapter.clear('selected'), e => e.serverCleared); assert.equal(f.adapter.boundary('selected'), 0); assert.equal(f.cache.getCachedMessageByClientMsgIDs('selected', ['old']).length, 1)
    }
  })
  await test('owner, same-owner session and origin changes suppress old completion', async () => {
    for (const patch of [{ owner: 'other', sdkOwner: 'other' }, { session: 'session-two' }, { origin: 'https://another.invalid' }]) {
      const d = deferred(), f = fixture({ post: async () => d.promise }), task = f.adapter.clear('selected'); Object.assign(f.owner, patch); d.resolve({})
      await assert.rejects(task, e => e.stale); assert.equal(f.requests.length, 1); assert.equal(f.adapter.boundary('selected'), 0); assert.equal(f.cache.getCachedMessageByClientMsgIDs('selected', ['old']).length, 1)
    }
  })
  await test('new message arriving during clear survives authoritative cutoff and retains fresh unread', async () => {
    const d = deferred(), f = fixture({ post: async url => url === '/msg/clear_conversation_msg' ? d.promise : { conversations: [{ conversationID: 'selected', ownerUserID: 'synthetic-owner', minSeq: 5 }] } })
    const task = f.adapter.clear('selected'), latest = { seq: 5, clientMsgID: 'new', sendTime: 50 }
    f.cache.getCachedConversation('selected').latestMsg = JSON.stringify(latest); f.cache.getCachedConversation('selected').unreadCount = 3; f.cache.updateCachedMaxReadSeq('selected', { maxSeq: 5 }); f.cache.setTotalUnreadCount(6, 'fixture')
    d.resolve({}); const result = await task
    assert.equal(f.cache.getCachedConversation('selected').latestMsg, JSON.stringify(latest)); assert.equal(f.cache.getCachedConversation('selected').unreadCount, 1); assert.equal(f.cache.getTotalUnreadCount(), 4)
    assert.deepEqual(result.data.patch, { unreadCount: 1 }); assert.equal(historyMessageSurvivesClear(latest, result.data.minSeq), true); assert.equal(historyMessageSurvivesClear({ seq: 4 }, result.data.minSeq), false)
  })
  await test('boundary predicates reject delayed cleared history but retain new server and pending local messages', () => {
    assert.deepEqual([{ seq: 1 }, { seq: 4 }, { seq: 5 }, { seq: 0, status: 1 }].filter(m => historyMessageSurvivesClear(m, 5)), [{ seq: 5 }, { seq: 0, status: 1 }])
    assert.equal(conversationAfterHistoryClear({ latestMsg: JSON.stringify({ seq: 4 }), unreadCount: 2, isPinned: true }, 5).latestMsg, '')
    const fresh = { latestMsg: JSON.stringify({ seq: 6 }), unreadCount: 1 }; assert.equal(conversationAfterHistoryClear(fresh, 5), fresh)
    const stale = conversationAfterHistoryClear({ latestMsg: JSON.stringify({ seq: 4 }), unreadCount: 4 }, 5, fresh)
    assert.equal(stale.latestMsg, fresh.latestMsg); assert.equal(stale.unreadCount, 1)
    assert.deepEqual(conversationAfterHistoryClear({ isPinned: true }, 5), { isPinned: true })
  })
  await test('real HTTP bridge sends only exact authenticated RPC and requires explicit success ACK', async () => {
    const captured = { owner: 'synthetic-owner', sdkOwner: 'synthetic-owner', session: 's1', origin: 'https://offline.invalid', token: 'synthetic-token', ready: true }
    let request
    const post = createHistoryClearPost({ identity: () => captured, request: value => { request = value } })
    const task = post('/msg/clear_conversation_msg', { userID: captured.owner, conversationIDs: ['selected'] }, captured, 'operation')
    assert.equal(request.url, 'https://offline.invalid/msg/clear_conversation_msg'); assert.equal(request.method, 'POST')
    assert.deepEqual(request.header, { 'Content-Type': 'application/json', token: 'synthetic-token', operationID: 'operation' }); assert.equal(request.timeout, 15000)
    request.success({ statusCode: 200, data: { errCode: 0, data: { confirmed: true } } }); assert.deepEqual(await task, { confirmed: true })
    for (const response of [{ statusCode: 500, data: { errCode: 1000 } }, { statusCode: 502, data: 'gateway failure' }, { statusCode: 200, data: '<html>' }, { statusCode: 200, data: {} }, { statusCode: 200, data: { errCode: null } }]) {
      const unknown = post('/msg/clear_conversation_msg', {}, captured, 'operation'); request.success(response); await assert.rejects(unknown, error => error.outcomeUnknown)
    }
    for (const response of [{ statusCode: 401, data: {} }, { statusCode: 403, data: {} }, { statusCode: 200, data: { errCode: 1002 } }]) {
      const rejected = post('/msg/clear_conversation_msg', {}, captured, 'operation'); request.success(response); await assert.rejects(rejected, error => error.requestRejected)
    }
    const timeout = post('/msg/clear_conversation_msg', {}, captured, 'operation'); request.fail(); await assert.rejects(timeout, error => error.outcomeUnknown)
    await assert.rejects(post('/msg/user_clear_all_msg', {}, captured, 'operation'), error => error.stale)
  })
  await test('HTTP bridge rejects owner/session/token/origin replacement before dispatch and after response', async () => {
    for (const patch of [{ owner: 'foreign' }, { sdkOwner: 'foreign' }, { session: 's2' }, { token: 'replacement' }, { origin: 'https://elsewhere.invalid' }, { ready: false }]) {
      const captured = { owner: 'one', sdkOwner: 'one', session: 's1', origin: 'https://offline.invalid', token: 'synthetic', ready: true }, state = { ...captured }, calls = []
      const post = createHistoryClearPost({ identity: () => state, request: options => calls.push(options) })
      const task = post('/msg/clear_conversation_msg', {}, captured, 'op'); Object.assign(state, patch)
      calls[0].success({ statusCode: 200, data: { errCode: 0 } }); await assert.rejects(task, error => error.stale)
      await assert.rejects(post('/msg/clear_conversation_msg', {}, captured, 'op'), error => error.stale); assert.equal(calls.length, 1)
    }
  })
  await test('unknown destructive outcome is never retried as a second write', async () => {
    const f = fixture({ post: async url => { if (url === '/msg/clear_conversation_msg') throw Object.assign(Error('unknown'), { outcomeUnknown: true }); return { conversations: [{ conversationID: 'selected', ownerUserID: 'synthetic-owner', minSeq: 5 }] } } })
    await assert.rejects(f.adapter.clear('selected'), error => error.outcomeUnknown && !error.serverCleared)
    await f.adapter.clear('selected'); assert.equal(f.requests.filter(row => row.url === '/msg/clear_conversation_msg').length, 1)
    assert.equal(f.adapter.boundary('selected'), 5)
  })
  await test('readback crossing a session replacement never edits the replacement cache', async () => {
    const d = deferred(), f = fixture({ post: async url => url === '/msg/clear_conversation_msg' ? {} : d.promise })
    const task = f.adapter.clear('selected'); await Promise.resolve(); f.owner.session = 'new-login'
    f.cache.getCachedConversation('selected').showName = '新会话'
    d.resolve({ conversations: [{ conversationID: 'selected', ownerUserID: 'synthetic-owner', minSeq: 5 }] })
    await assert.rejects(task, error => error.stale); assert.equal(f.cache.getCachedConversation('selected').latestMsg, f.selected.latestMsg); assert.equal(f.cache.getCachedConversation('selected').showName, '新会话')
    assert.equal(f.adapter.boundary('selected'), 0)
  })
  await test('installed cached-row trigger applies and emits synchronously without entering its HTTP fallback', async () => {
    const f = fixture(), row = f.cache.getCachedConversation('selected'), task = f.sdk.messageTrigger.getOneConversationAndTryChange('selected', 'offline', { latestMsg: '', unreadCount: 0 })
    assert.equal(f.cache.getCachedConversation('selected'), row); assert.equal(row.latestMsg, ''); assert.equal(f.events.length, 1)
    await task
  })
  await test('a synchronous unread listener replacing the owner cannot trigger a replacement-account update', async () => {
    const f = fixture(); let conversations = 0
    f.sdk.triggerEvent = event => {
      if (event.event === 'OnTotalUnreadMessageCountChanged') { f.owner.session = 'replacement'; f.cache.setCachedConversations([{ ...f.selected, showName: 'replacement' }]) }
      if (event.event === 'OnConversationChanged') conversations++
    }
    await assert.rejects(f.adapter.clear('selected'), error => error.stale); assert.equal(conversations, 0)
    assert.equal(f.cache.getCachedConversation('selected').showName, 'replacement')
  })
  await test('actual message store filters delayed history and ACK using server cutoff, preserving pending/new messages', async () => {
    let boundary = 0, history = async () => ({ data: { messageList: [{ clientMsgID: 'old', seq: 4 }], isEnd: true } })
    const source = readFileSync(new URL('../store/message.js', import.meta.url), 'utf8').replace(/^import[^\n]+\r?\n/gm, '').replace('export const ', 'const ')
    const deps = { defineStore: (_, setup) => setup, ref: value => ({ value }), IMSDK: { getAdvancedHistoryMessageList: (...args) => history(...args) }, getConversationHistoryClearBoundary: () => boundary, getConversationHistoryClearedIDs: () => [], historyMessageSurvivesClear, ...responses, logIMError: () => ({ userMessage: '合成错误' }) }
    const store = new Function(...Object.keys(deps), `${source}\nreturn useMessageStore()`)(...Object.values(deps))
    await store.getHistoryMessageList({ conversationID: 'selected' }); store.pushNewMessage({ clientMsgID: 'new', seq: 5 }); store.pushNewMessage({ clientMsgID: 'pending', seq: 0, status: 1 })
    const d = deferred(); history = () => d.promise; const read = store.getHistoryMessageList({ conversationID: 'selected' })
    boundary = 5; store.clearConversationMessages('selected', 5)
    d.resolve({ data: { messageList: [{ clientMsgID: 'old', seq: 4 }, { clientMsgID: 'unseen-old', seq: 3 }], isEnd: true } }); const result = await read
    assert.deepEqual(result.messageList, []); assert.deepEqual(store.historyMessageList.value.map(row => row.clientMsgID), ['new', 'pending'])
    store.updateOneMessage('pending', { seq: 4, status: 2 }); assert.deepEqual(store.historyMessageList.value.map(row => row.clientMsgID), ['new'])
    store.pushNewMessage({ clientMsgID: 'late-old', seq: 2 }); assert.equal(store.historyMessageList.value.length, 1)
  })
  await test('shared message store consumes scoped seq0 IDs across clear, delayed history, cache, echo and ACK', async () => {
    let minSeq = 0, ids = [], owner = 'one', queries = []
    const old = { clientMsgID: 'old-zero', seq: 0, status: 2 }
    let history = async () => ({ data: { messageList: [old], isEnd: true } })
    const source = readFileSync(new URL('../store/message.js', import.meta.url), 'utf8').replace(/^import[^\n]+\r?\n/gm, '').replace('export const ', 'const ')
    const deps = { defineStore: (_, setup) => setup, ref: value => ({ value }), IMSDK: { getAdvancedHistoryMessageList: (...args) => history(...args) },
      getConversationHistoryClearBoundary: cid => owner === 'one' && cid === 'selected' ? minSeq : 0,
      getConversationHistoryClearedIDs: cid => { queries.push(cid); return owner === 'one' && cid === 'selected' ? ids : [] },
      historyMessageSurvivesClear, ...responses, logIMError: () => ({ userMessage: '合成错误' }) }
    const store = new Function(...Object.keys(deps), `${source}\nreturn useMessageStore()`)(...Object.values(deps))
    await store.getHistoryMessageList({ conversationID: 'selected' })
    store.pushNewMessage({ clientMsgID: 'pending', seq: 0, status: 1 })
    store.pushNewMessage({ clientMsgID: 'new-during-clear', seq: 0, status: 2 })
    store.pushNewMessage({ clientMsgID: 'positive-proof', seq: 5, status: 2 })
    const delayed = deferred(); history = () => delayed.promise
    const reading = store.getHistoryMessageList({ conversationID: 'selected', startClientMsgID: 'older' })
    minSeq = 5; ids = ['old-zero', 'positive-proof']; store.clearConversationMessages('selected', 5)
    delayed.resolve({ data: { messageList: [old], isEnd: true } }); assert.deepEqual((await reading).messageList, [])
    assert.deepEqual(store.historyMessageList.value.map(value => value.clientMsgID), ['pending', 'new-during-clear', 'positive-proof'])
    store.pushNewMessage(old); assert.equal(store.historyMessageList.value.length, 3)
    // Even a previously cleared ID is retained once authoritative positive
    // sequence proves it lies on the surviving side of the server boundary.
    store.pushNewMessage({ ...old, seq: 6 }); assert.equal(store.historyMessageList.value.at(-1).seq, 6)
    ids = [...ids, 'pending']; store.updateOneMessage('pending', { status: 2, seq: 0 })
    assert.equal(store.historyMessageList.value.some(value => value.clientMsgID === 'pending'), false)
    store.resetMessageState(); history = async () => ({ data: { messageList: [], isEnd: true } })
    await store.getHistoryMessageList({ conversationID: 'selected' }); assert.deepEqual(store.historyMessageList.value.map(value => value.clientMsgID), ['new-during-clear', 'positive-proof', 'old-zero'])
    await store.getHistoryMessageList({ conversationID: 'other' }); store.pushNewMessage(old)
    assert.equal(store.historyMessageList.value.at(-1).clientMsgID, 'old-zero'); assert.ok(queries.every(cid => cid === 'selected'))
    // Scoped service getters stop exposing the prior account's ID set; the
    // store does not retain that set in a second unscoped cache.
    owner = 'replacement'; store.clearConversationMessages('selected'); await store.getHistoryMessageList({ conversationID: 'selected' }); store.pushNewMessage(old)
    assert.equal(store.historyMessageList.value.at(-1).clientMsgID, 'old-zero')
    store.clearConversationMessages('selected', 0); assert.deepEqual(store.historyMessageList.value, [])
    assert.doesNotMatch(source, /registerHistoryClearSnapshot/, 'Unattributed shared cache must not register a snapshot provider')
  })
  await test('production wiring retains native method and uses bounded desktop clear, never global deletion', () => {
    const wrapper = readFileSync(new URL('../composables/useIMSDK.js', import.meta.url), 'utf8')
    const block = wrapper.slice(wrapper.indexOf('export async function clearConversationAndDeleteAllMsg'), wrapper.indexOf('export function getConversationHistoryClearBoundary'))
    assert.match(block, /return historyClear\.clear\(conversationID\)/); assert.match(block, /#ifndef H5[\s\S]*IMSDK\.clearConversationAndDeleteAllMsg\(\{ conversationID \}\)/)
    assert.doesNotMatch(block, /deleteAllMsgFromLocalAndSvr|deleteConversationAndDeleteAllMsg\(/)
    assert.match(wrapper, /sdkVersion: openIMPackage\.version/)
    const workspace = readFileSync(new URL('../desktop/components/DesktopMessages.vue', import.meta.url), 'utf8'); assert.match(workspace, /session\.clearConversation\(id,event\.minSeq,event\.clearedMessageIDs\)/)
  })
  await test('confirmed zero-sequence IDs are snapshotted before clear; later ACK and pending are preserved', async () => {
    let ids = ['sent-without-sequence']
    const d = deferred(), f = fixture({ confirmedMessageIDs: () => ids, post: async url => url === '/msg/clear_conversation_msg' ? d.promise : { conversations: [{ conversationID: 'selected', ownerUserID: 'synthetic-owner', minSeq: 5 }] } })
    f.cache.getCachedConversation('selected').latestMsg = JSON.stringify({ clientMsgID: ids[0], seq: 0, status: 2 })
    const task = f.adapter.clear('selected'); ids = [...ids, 'later-ack']; d.resolve({})
    const result = await task
    assert.deepEqual(result.data.clearedMessageIDs, ['sent-without-sequence'])
    assert.equal(f.cache.getCachedConversation('selected').latestMsg, '')
    assert.equal(historyMessageSurvivesClear({ clientMsgID: 'sent-without-sequence', seq: 0, status: 2 }, 5, result.data.clearedMessageIDs), false)
    assert.equal(historyMessageSurvivesClear({ clientMsgID: 'later-ack', seq: 0, status: 2 }, 5, result.data.clearedMessageIDs), true)
    assert.equal(historyMessageSurvivesClear({ clientMsgID: 'pending', seq: 0, status: 1 }, 5, result.data.clearedMessageIDs), true)
    assert.equal(conversationAfterHistoryClear({ latestMsg: JSON.stringify({ clientMsgID: 'sent-without-sequence', seq: 0, status: 2 }) }, 5, null, result.data.clearedMessageIDs).latestMsg, '')
    assert.deepEqual(f.adapter.clearedMessageIDs('selected'), ['sent-without-sequence'])
    f.owner.session = 'replacement'; assert.deepEqual(f.adapter.clearedMessageIDs('selected'), [])
  })
  await test('snapshot providers are detachable and cannot contribute another owner/session', () => {
    const release = registerHistoryClearSnapshot(context => context.owner === 'owner' && context.session === 'session' ? ['confirmed'] : [])
    assert.deepEqual(collectHistoryClearSnapshot({ owner: 'owner', session: 'session' }), ['confirmed'])
    assert.deepEqual(collectHistoryClearSnapshot({ owner: 'other', session: 'session' }), [])
    release(); assert.deepEqual(collectHistoryClearSnapshot({ owner: 'owner', session: 'session' }), [])
  })
  console.log(`Conversation history clear: ${checks} groups passed; installed SDK + inert transport only, no accounts or server writes.`)
} catch (error) { console.error(error); code = 1 }
process.exit(code)
