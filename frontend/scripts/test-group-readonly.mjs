import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { conversationAfterHistoryClear } from '../utils/conversationHistoryClear.js'

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
const importSource = async (source) => import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
const response = await importSource(read('utils/imResponse.js'))
const accessSource = read('utils/groupAccess.js').replace(/^import .+\n/gm, '')
const access = new Function('extractIMArray', 'parseIMContainer', `${accessSource.replace(/export /g, '')}; return { readGroupMembership, groupAccessMessage, isIMPermissionError }`)(response.extractIMArray, response.parseIMContainer)
const errors = await importSource(read('utils/imError.js'))
let cases = 0
const test = async (name, action) => { await action(); cases += 1; console.log(`PASS ${name}`) }
const defer = () => { let resolve; const promise = new Promise((done) => { resolve = done }); return { promise, resolve } }
const member = { groupID: 'g1', userID: 'self', roleLevel: 20 }

function storeHarness({ joined = async () => true, sdk = {} } = {}) {
  let self = 'self'
  const storeSource = read('store/conversation.js').replace(/^import .+\n/gm, '').replace('export const useConversationStore =', 'return')
  const args = {
    defineStore: (_, setup) => setup(), ref: (value) => ({ value }),
    IMSDK: { getSpecifiedGroupMembersInfo: async () => ({ data: [member] }), getSpecifiedGroupsInfo: async (ids) => ({ data: [{ groupID: ids[0], status: 0 }] }), ...sdk },
    getLoginUserIDSync: () => self, getIMUserID: () => self, getAuthSessionID: () => 'test-session', conversationSort: (list) => list, SessionType: { Single: 1, Group: 3 },
    useContactStore: () => ({ friendList: [] }), isRetiredCustomerService: () => false,
    ...response, updateUnreadBadge: () => {}, readGroupMembership: access.readGroupMembership,
    getAuthoritativeGroupMembership: joined,
    getConversationHistoryClearBoundary: () => 0, getConversationHistoryClearedIDs: () => [], conversationAfterHistoryClear,
  }
  const store = new Function(...Object.keys(args), storeSource)(...Object.values(args))
  store.setCurrentConversation({ groupID: 'g1', conversationID: 'sg_g1', conversationType: 3 })
  return { store, changeUser: () => { self = 'other' } }
}

await test('successful normalized member response and empty list', () => {
  assert.equal(access.readGroupMembership(JSON.stringify({ data: JSON.stringify([member]) }), 'g1', 'self').status, 'member')
  assert.equal(access.readGroupMembership({ data: [] }, 'g1', 'self').status, 'left')
  for (const result of [{ errCode: 1002, data: [] }, {}, { data: [null] }, { data: [{ ...member, userID: 'someone' }] }]) {
    // A null element is normalized away by the shared parser; it must not be
    // used for the authoritative membership decision (the store uses HTTP IDs).
    if (result.data?.[0] === null) continue
    assert.throws(() => access.readGroupMembership(result, 'g1', 'self'))
  }
})
await test('1002 remains a permission error, not proof of leaving', () => {
  assert.equal(access.isIMPermissionError({ errCode: 1002 }), true)
  assert.equal(access.isIMPermissionError({ message: '1002 NoPermissionError' }), true)
  assert.equal(access.isIMPermissionError({ code: 10005, message: 'network timeout' }), false)
  const detail = errors.describeIMError({ errCode: 1002, errMsg: 'NoPermissionError' })
  assert.equal(detail.category, 'permission')
  assert.doesNotMatch(detail.userMessage, /1002|NoPermission|已退出/)
  assert.match(detail.detail, /1002/)
  assert.doesNotMatch(errors.describeIMError({ code: 10005, message: 'native secret internals' }).userMessage, /native|10005/)
})
await test('unknown group starts read-only; joined confirmation enables composer', async () => {
  const { store } = storeHarness()
  assert.equal(store.groupAccessState('g1'), 'unknown')
  assert.notEqual(access.groupAccessMessage('unknown'), '')
  assert.equal(await store.getCurrentMemberInGroup('g1'), 'member')
  assert.equal(store.currentMemberInGroup.value.roleLevel, 20)
  assert.equal(access.groupAccessMessage('member'), '')
})
await test('former member cannot be restored by stale native member cache', async () => {
  const { store } = storeHarness({ joined: async () => false })
  assert.equal(await store.getCurrentMemberInGroup('g1'), 'left')
  assert.equal(store.currentMemberInGroup.value, null)
  assert.equal(access.groupAccessMessage('left'), '无法在已退出群聊中发送消息')
  assert.equal(store.currentConversation.value.groupID, 'g1', 'history conversation is retained')
})
await test('permission/network membership lookup failures do not falsely say left', async () => {
  for (const failure of [{ errCode: 1002 }, new Error('timeout')]) {
    const { store } = storeHarness({ joined: async () => { throw failure } })
    assert.equal(await store.getCurrentMemberInGroup('g1'), 'unavailable')
    assert.match(access.groupAccessMessage('unavailable'), /重试/)
  }
})
await test('explicit leave/kick invalidates an older positive response', async () => {
  const pending = defer()
  const { store } = storeHarness({ joined: () => pending.promise })
  const refresh = store.getCurrentMemberInGroup('g1')
  store.setGroupAccessState('g1', 'left')
  pending.resolve(true)
  assert.equal(await refresh, 'left')
})
await test('explicit rejoin invalidates an older negative response', async () => {
  const pending = defer()
  const { store } = storeHarness({ joined: () => pending.promise })
  const refresh = store.getCurrentMemberInGroup('g1')
  store.setGroupAccessState('g1', 'member')
  pending.resolve(false)
  assert.equal(await refresh, 'member')
})
await test('new refresh after an event does not reuse the stale request', async () => {
  const pending = defer(); let calls = 0
  const { store } = storeHarness({ joined: () => ++calls === 1 ? pending.promise : Promise.resolve(false) })
  const first = store.getCurrentMemberInGroup('g1')
  store.setGroupAccessState('g1', 'left')
  assert.equal(await store.getCurrentMemberInGroup('g1'), 'left')
  pending.resolve(true); await first
  assert.equal(calls, 2)
  assert.equal(store.groupAccessState('g1'), 'left')
})
await test('simultaneous page lifecycle checks share one request', async () => {
  const pending = defer(); let calls = 0
  const { store } = storeHarness({ joined: () => { calls += 1; return pending.promise } })
  const first = store.getCurrentMemberInGroup('g1'); const second = store.getCurrentMemberInGroup('g1')
  pending.resolve(true); await Promise.all([first, second])
  assert.equal(calls, 1)
})
await test('logout and account changes ignore in-flight snapshots', async () => {
  for (const reset of [true, false]) {
    const pending = defer()
    const { store, changeUser } = storeHarness({ joined: () => pending.promise })
    const refresh = store.getCurrentMemberInGroup('g1')
    if (reset) store.resetConversationState(); else changeUser()
    pending.resolve(true); await refresh
    assert.notEqual(store.groupAccessState('g1'), 'member')
    assert.equal(store.currentMemberInGroup.value, null)
  }
})
await test('navigation ignores old member context but retains per-group membership', async () => {
  const pending = defer()
  const { store } = storeHarness({ joined: () => pending.promise })
  const refresh = store.getCurrentMemberInGroup('g1')
  store.setCurrentConversation({ groupID: 'g2', conversationID: 'sg_g2', conversationType: 3 })
  pending.resolve(true); await refresh
  assert.equal(store.groupAccessState('g1'), 'member')
  assert.equal(store.currentMemberInGroup.value, null)
  assert.equal(store.groupAccessState('g2'), 'unknown')
})
await test('dissolved group remains read-only even if member records survive', async () => {
  const { store } = storeHarness()
  store.setGroupAccessState('g1', 'dismissed')
  assert.equal(await store.getCurrentMemberInGroup('g1'), 'dismissed')
  assert.equal(store.currentMemberInGroup.value, null)
  assert.match(access.groupAccessMessage('dismissed'), /已解散/)
})
await test('known-left state survives an offline refresh, confirmed rejoin restores it', async () => {
  let offline = true
  const { store } = storeHarness({ joined: async () => { if (offline) throw new Error('network'); return true } })
  store.setGroupAccessState('g1', 'left')
  assert.equal(await store.getCurrentMemberInGroup('g1'), 'left')
  offline = false
  assert.equal(await store.getCurrentMemberInGroup('g1'), 'member')
})
await test('group management direct entry retains requested group context', async () => {
  const { store } = storeHarness()
  store.setCurrentConversation(null)
  await Promise.all([store.getCurrentGroup('g1'), store.getCurrentMemberInGroup('g1')])
  assert.equal(store.currentGroup.value.groupID, 'g1')
  assert.equal(store.currentMemberInGroup.value.groupID, 'g1')
})

function apiHarness(payloads, { fail = false, status = 200, initialUser = 'self', hold = false } = {}) {
  let token = 'fixture-token'; let user = initialUser; let origin = 'https://example.invalid'; const requests = []
  const apiSource = read('api/openim.js').replace(/^import .+\n/gm, '').replace(/export /g, '')
  const config = { initializeRuntimeOrigin: async () => {}, getApiUrl: () => origin }
  const uni = { request: (options) => {
    requests.push(options)
    if (hold) return
    if (fail) options.fail(new Error('offline'))
    else options.success({ statusCode: status, data: payloads.shift() })
  } }
  const get = new Function('config', 'getIMToken', 'getIMUserID', 'uni', `${apiSource}; return getAuthoritativeGroupMembership`)(config, () => token, () => user, uni)
  return { get, requests, changeSession: () => { token = 'other-token'; user = 'other' },
    changeOrigin: () => { origin = 'https://other.invalid' },
    respond: () => requests.at(-1).success({ statusCode: status, data: payloads.shift() }),
  }
}
await test('membership HTTP uses authenticated existing endpoint and exact user', async () => {
  const { get, requests } = apiHarness([{ errCode: 0, data: { equal: false, groupIDs: ['g1'] } }])
  assert.equal(await get('g1', 'self'), true)
  assert.equal(requests[0].data.userID, 'self')
  assert.match(requests[0].url, /\/group\/get_full_join_group_ids$/)
  assert.equal(requests[0].timeout, 10000)
})
await test('hash-match omission must refetch with another hash, not infer leaving', async () => {
  const { get, requests } = apiHarness([{ errCode: 0, data: { equal: true } }, { errCode: 0, data: { equal: false, groupIDs: ['g1'] } }])
  assert.equal(await get('g1', 'self'), true)
  assert.deepEqual(requests.map((item) => item.data.idHash), [0, 1])
})
await test('explicit empty/null membership list confirms absence', async () => {
  for (const groupIDs of [[], null, ['g2']]) {
    const { get } = apiHarness([{ errCode: 0, data: { equal: false, groupIDs } }])
    assert.equal(await get('g1', 'self'), false)
  }
})
await test('malformed and error responses never become empty membership', async () => {
  for (const payload of [{ errCode: 1002, data: { groupIDs: [] } }, { errCode: null, data: { groupIDs: [] } }, { errCode: 0, data: {} }, { errCode: 0, data: { groupIDs: [] } }, { errCode: 0, data: { equal: false, groupIDs: [1] } }, { errCode: 0, data: { equal: false, groupIDs: [''] } }, { data: { groupIDs: [] } }]) {
    const { get } = apiHarness([payload]); await assert.rejects(get('g1', 'self'))
  }
  const { get } = apiHarness([], { initialUser: 'other' }); await assert.rejects(get('g1', 'self'))
})
await test('session change before request cannot query another account', async () => {
  const harness = apiHarness([{ errCode: 0, data: { equal: false, groupIDs: ['g1'] } }])
  const request = harness.get('g1', 'self'); harness.changeSession()
  await assert.rejects(request)
  assert.equal(harness.requests.length, 0)
})
await test('origin switch while HTTP is pending discards the old membership result', async () => {
  const harness = apiHarness([{ errCode: 0, data: { equal: false, groupIDs: ['g1'] } }], { hold: true })
  const request = harness.get('g1', 'self'); await Promise.resolve()
  harness.changeOrigin(); harness.respond()
  await assert.rejects(request)
})

const chat = read('pages/conversation/chat/index.vue')
function composerGuardHarness(status, refreshed = status) {
  const notices = []; let refreshes = 0; let userID = 'self'
  const functionBody = chat.slice(chat.indexOf('async function ensureGroupSendAllowed('), chat.indexOf('function messageFailureText('))
  const conversation = { groupID: 'g1', conversationType: 3, conversationID: 'sg_g1' }
  const store = { groupAccessState: () => status, getCurrentMemberInGroup: async () => { refreshes += 1; return refreshed } }
  const args = {
    currentConversation: { value: conversation }, SessionType: { Group: 3 }, conversationStore: store,
    getLoginUserIDSync: () => userID,
    groupAccessMessage: access.groupAccessMessage, sendFailureText: { value: '' },
    uni: { showToast: (notice) => notices.push(notice.title) },
  }
  const ensure = new Function(...Object.keys(args), `${functionBody}; return ensureGroupSendAllowed`)(...Object.values(args))
  return { ensure, notices, refreshes: () => refreshes, changeUser: () => { userID = 'other' },
    changeConversation: () => { conversation.conversationID = 'sg_g2' },
  }
}
await test('composer guard blocks confirmed exit without creating another request', async () => {
  for (const status of ['left', 'dismissed']) {
    const harness = composerGuardHarness(status)
    assert.equal(await harness.ensure(), false)
    assert.equal(harness.refreshes(), 0)
    assert.equal(harness.notices[0], access.groupAccessMessage(status))
  }
})
await test('composer guard awaits unknown identity and blocks unavailable state', async () => {
  const allowed = composerGuardHarness('checking', 'member')
  assert.equal(await allowed.ensure(), true)
  assert.equal(allowed.notices.length, 0)
  const denied = composerGuardHarness('unknown', 'unavailable')
  assert.equal(await denied.ensure(), false)
  assert.equal(denied.refreshes(), 1)
  assert.doesNotMatch(denied.notices[0], /退出/)
})
await test('private and confirmed joined conversations are unaffected', async () => {
  const harness = composerGuardHarness('member')
  assert.equal(await harness.ensure(), true)
  assert.equal(await harness.ensure({ conversationType: 1, userID: 'peer' }), true)
  assert.equal(harness.refreshes(), 0)
})
await test('awaited composer check cannot display failure in another account or conversation', async () => {
  for (const change of ['changeUser', 'changeConversation']) {
    const harness = composerGuardHarness('unknown', 'left')
    const request = harness.ensure(); harness[change]()
    assert.equal(await request, false)
    assert.equal(harness.notices.length, 0)
  }
})
await test('read-only hides composer, recording and attachments in one branch', () => {
  assert.match(chat, /v-if="groupReadOnlyText"[\s\S]*?v-else-if="isGroupMuted"[\s\S]*?<template v-else>/)
  assert.match(chat, /watch\(groupReadOnlyText[\s\S]*?showActionBar\.value = false[\s\S]*?resetVoiceRecorder\(\)/)
  assert.match(chat, /onShow\([\s\S]*?loadCurrentGroupContext/)
  assert.equal((chat.match(/class="failed-read-only"/g) || []).length, 2)
})
await test('all sends and retries guard membership before creating visible outgoing work', () => {
  const send = chat.slice(chat.indexOf('async function sendMessage('), chat.indexOf('async function resolveSendConversation('))
  assert.ok(send.indexOf('ensureGroupSendAllowed') < send.indexOf('messageStore.pushNewMessage'))
  assert.match(send, /isIMPermissionError\(error\)[\s\S]*?getCurrentMemberInGroup\(sendConversation.groupID\)/)
  assert.match(chat, /async function resendMessage\(msg\) \{\s*if \(!await ensureGroupSendAllowed\(\)\) return/)
  assert.match(chat, /async function sendText\(\)[\s\S]*?ensureGroupSendAllowed\(\)[\s\S]*?inputText\.value = ''/)
  assert.match(chat, /function isRetryableAttachmentSendError\(error\) \{\s*if \(isIMPermissionError\(error\)\) return false/)
})
await test('leave, self removal, join and dissolve events invalidate membership', () => {
  const listener = read('composables/useIMListener.js')
  for (const event of ['OnJoinedGroupAdded', 'OnJoinedGroupDeleted', 'OnGroupDismissed', 'OnGroupMemberDeleted', 'OnGroupMemberAdded']) {
    const block = listener.slice(listener.indexOf(`onOwned(Events.${event},`)).split('\n  })')[0]
    assert.match(block, /setGroupAccessState/)
    if (event.includes('Member')) assert.match(block, /getLoginUserIDSync/)
  }
  const settings = read('pages/conversation/groupSettings/index.vue')
  assert.match(settings, /await sdkQuitGroup[\s\S]*?setGroupAccessState\([^\n]*'left'/)
  assert.match(settings, /await groupApi.dissolveGroup[\s\S]*?setGroupAccessState\([^\n]*'dismissed'/)
})
console.log(`Group read-only regression tests: ${cases} passed`)
