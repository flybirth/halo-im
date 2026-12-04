import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { extractIMArray, normalizeIMObject, unwrapIMData } from '../utils/imResponse.js'

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
const strip = source => source.replace(/^import[\s\S]*?from\s+['"][^'"]+['"]\s*\n/gm, '').replace(/export /g, '')
const deferred = () => { let resolve; let reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no }); return { promise, resolve, reject } }
const tick = () => new Promise(resolve => setImmediate(resolve))
const ok = data => ({ errCode: 0, data })

function fixture() {
  const state = { owner: 'one', sdkOwner: 'one', session: 's1', hidden: false }
  const events = new Map(), timers = new Map(), calls = [], queues = new Map()
  let timerID = 0
  const pending = name => { const item = deferred(); if (!queues.has(name)) queues.set(name, []); queues.get(name).push(item); return item }
  const invoke = (name, value) => (...args) => { calls.push([name, ...args]); return queues.get(name)?.shift()?.promise || Promise.resolve(typeof value === 'function' ? value() : value) }
  const user = { selfInfo: { userID: 'one', nickname: '原资料' }, isSyncing: false }
  const conversation = { currentConversation: { conversationID: 'c' }, chatViewActive: true, conversationList: [], getConversationList: invoke('list', []), getUnReadCount: invoke('unread', 0), getCurrentMemberInGroup: invoke('member', null), markConversationReadLocally: id => calls.push(['markLocal', id]), applyUnreadCount: count => calls.push(['unread-event', count]), isMessageForCurrentConversation: () => true }
  const message = { updateMessageUploadProgress: (...args) => calls.push(['progress', ...args]), pushNewMessage: (...args) => calls.push(['message', ...args]) }
  const sdk = { on: (name, fn) => events.set(name, fn), getSelfUserInfo: invoke('self', () => ok({ userID: state.owner })), markConversationMessageAsRead: invoke('markSDK', ok(null)) }
  const mocks = { IMSDK: sdk, CbEvents: new Proxy({}, { get: (_, name) => name }), getIMUserID: () => state.owner, getAuthSessionID: () => state.session, getLoginUserIDSync: () => state.sdkOwner, getLoginUserID: () => state.sdkOwner,
    setCurrentUserID: id => { calls.push(['setOwner', id]); state.sdkOwner = id }, useUserStore: () => user, useConversationStore: () => conversation, useMessageStore: () => message, useContactStore: () => ({}), useCallStore: () => ({ handleSignalMessage() {} }),
    refreshSession: invoke('refresh', () => ({ user_id: state.owner, im_token: 'synthetic' })), logoutSDK: invoke('logout', null), loginSDK: invoke('login', null), recoverIMConnection: invoke('reconnect', null), exitExpiredSession: (...args) => calls.push(['exit', ...args]),
    notifySyncComplete: () => calls.push(['complete']), notifySyncFailed: () => calls.push(['failed']), extractIMArray, unwrapIMData, updateUnreadBadge: value => calls.push(['badge', value]), shouldPlayMessageSound: () => false, playMessageNotificationSound() {}, isAndroidRuntimeForeground: () => true, enqueueGroupInviteNotice() {}, logIMError() {},
    setTimeout: (fn, ms) => { timers.set(++timerID, { fn, ms }); return timerID }, clearTimeout: id => timers.delete(id), document: { get hidden() { return state.hidden } }, console: { log() {}, warn() {}, error() {} }, uni: { showToast() {} },
  }
  const hold = new Function(...Object.keys(mocks), `${strip(read('composables/useIMListener.js'))}\nsetupIMListeners(); return holdIMSyncEvents;`)(...Object.values(mocks))
  return { state, user, conversation, calls, pending, hold, emit: (name, value) => events.get(name)(value), async timers(ms) { const selected = [...timers].filter(([, item]) => item.ms === ms); for (const [id, item] of selected) { timers.delete(id); await item.fn() } }, timerCount: () => timers.size }
}

test('registration applies early sync only after committing the matching business session', async () => {
  const h = fixture()
  Object.assign(h.state, { owner: '', sdkOwner: '' })
  const release = h.hold('one')
  h.emit('OnSyncServerStart')
  h.emit('OnSyncServerFinish')
  assert.equal(h.calls.length, 0)
  Object.assign(h.state, { owner: 'one', sdkOwner: 'one' })
  release(true)
  await tick()
  assert.equal(h.user.isSyncing, false)
  assert.ok(h.calls.some(([name]) => name === 'complete'))
})

test('sync self-info cannot replace SDK identity after business account/session/SDK change', async () => {
  for (const change of [h => { h.state.owner = 'two' }, h => { h.state.session = 's2' }, h => { h.state.sdkOwner = 'two' }]) {
    const h = fixture(), pending = h.pending('self'); const sync = h.emit('OnSyncServerFinish'); change(h); pending.resolve(ok({ userID: 'one' })); await sync
    assert.ok(!h.calls.some(([name]) => ['setOwner', 'list', 'unread', 'complete'].includes(name)))
  }
})
test('mismatched self-info fails closed without setting SDK identity or releasing sync as ready', async () => {
  const h = fixture(), pending = h.pending('self'); const sync = h.emit('OnSyncServerFinish'); pending.resolve(ok({ userID: 'other' })); await sync
  assert.ok(h.calls.some(([name]) => name === 'failed')); assert.ok(!h.calls.some(([name]) => ['setOwner', 'list', 'complete'].includes(name)))
})
test('newer sync start invalidates previous finish and valid same-owner finish hydrates normally', async () => {
  const h = fixture(), pending = h.pending('self'); const old = h.emit('OnSyncServerFinish'); h.emit('OnSyncServerStart'); pending.resolve(ok({ userID: 'one' })); await old
  assert.ok(!h.calls.some(([name]) => name === 'complete')); await h.emit('OnSyncServerFinish'); assert.equal(h.calls.filter(([name]) => name === 'complete').length, 1)
})
test('sync completion after a list await cannot mark a replacement session ready', async () => {
  const h = fixture(), pending = h.pending('list'); const sync = h.emit('OnSyncServerFinish'); await tick(); h.state.session = 'new'; pending.resolve([]); await sync
  assert.ok(!h.calls.some(([name]) => name === 'complete'))
})
test('self-info events unwrap data and accept only the current authenticated SDK owner', () => {
  const h = fixture(); h.emit('OnSelfInfoUpdated', ok({ userID: 'other', nickname: '旧资料' })); h.emit('OnSelfInfoUpdated', { nickname: '无归属' }); assert.equal(h.user.selfInfo.nickname, '原资料')
  h.emit('OnSelfInfoUpdated', ok({ userID: 'one', nickname: '新资料' })); assert.equal(h.user.selfInfo.nickname, '新资料'); assert.equal(h.user.selfInfo.data, undefined)
  h.state.sdkOwner = 'other'; h.emit('OnSelfInfoUpdated', { userID: 'one', nickname: '错位事件' }); assert.equal(h.user.selfInfo.nickname, '新资料')
})
test('token recovery cannot logout/login a replacement account or expire it from an old rejection', async () => {
  for (const reject of [false, true]) { const h = fixture(), pending = h.pending('refresh'); h.emit('OnUserTokenExpired'); h.state.owner = 'two'; h.state.session = 's2'; h.state.sdkOwner = 'two'; if (reject) pending.reject({ authSessionInvalid: true }); else pending.resolve({ user_id: 'one', im_token: 'synthetic' }); await tick(); assert.ok(!h.calls.some(([name]) => ['logout', 'login', 'exit'].includes(name))); assert.equal(h.timerCount(), 0) }
})
test('token logout await and retry timer retain the exact business session', async () => {
  const h = fixture(), logout = h.pending('logout'); h.emit('OnUserTokenExpired'); await tick(); h.state.session = 's2'; logout.resolve(); await tick(); assert.ok(!h.calls.some(([name]) => name === 'login'))
  const second = fixture(), refresh = second.pending('refresh'); second.emit('OnUserTokenExpired'); refresh.reject(Error('network')); await tick(); second.state.session = 's2'; await second.timers(3000); assert.equal(second.calls.filter(([name]) => name === 'refresh').length, 1)
})
test('upload debounce and unread timer never publish across owner or visibility changes', async () => {
  const h = fixture(); h.emit('OnProgress', ok({ clientMsgID: 'm', progress: 60 })); h.state.session = 's2'; await h.timers(100); assert.ok(!h.calls.some(([name]) => name === 'progress'))
  for (const change of [f => { f.state.hidden = true }, f => { f.conversation.chatViewActive = false }, f => { f.conversation.currentConversation = { conversationID: 'other' } }, f => { f.state.session = 'new' }]) {
    const f = fixture(); f.emit('OnRecvNewMessages', ok([{ clientMsgID: 'm', sessionType: 1, sendID: 'peer', recvID: 'one', contentType: 101 }])); change(f); await f.timers(120); assert.ok(!f.calls.some(([name]) => name === 'markSDK'))
  }
})
test('mark-read rejects SDK error envelopes and ignores late results on hidden pages', async () => {
  for (const hidden of [false, true]) { const h = fixture(), pending = h.pending('markSDK'); h.emit('OnRecvNewMessages', ok([{ clientMsgID: 'm', sessionType: 1, sendID: 'peer', recvID: 'one', contentType: 101 }])); const timer = h.timers(120); h.state.hidden = hidden; pending.resolve({ errCode: hidden ? 0 : 1002 }); await timer; assert.ok(!h.calls.some(([name]) => name === 'markLocal')) }
})
test('direct messages whose sender and recipient belong to another account are ignored', () => { const h = fixture(); h.emit('OnRecvNewMessages', ok([{ clientMsgID: 'm', sessionType: 1, sendID: 'peer', recvID: 'old-user', contentType: 101 }])); assert.ok(!h.calls.some(([name]) => name === 'message')) })

function storeFixture() {
  const state = { owner: 'one', session: 's1', sdkOwner: 'one' }, queues = new Map(), calls = [], badges = [], timers = []
  const pending = name => { const item = deferred(); if (!queues.has(name)) queues.set(name, []); queues.get(name).push(item); return item }
  const request = (name, fallback) => (...args) => { calls.push([name, ...args]); return queues.get(name)?.shift()?.promise || Promise.resolve(ok(fallback)) }
  const mocks = { defineStore: (_, setup) => setup, ref: value => ({ value }), IMSDK: { getConversationListSplit: request('list', []), getTotalUnreadMsgCount: request('unread', 0), getSpecifiedGroupsInfo: request('groups', []), getSpecifiedGroupMembersInfo: request('members', []) },
    getConversationHistoryClearBoundary: () => 0, getConversationHistoryClearedIDs: () => [], conversationAfterHistoryClear: value => value,
    getIMUserID: () => state.owner, getAuthSessionID: () => state.session, getLoginUserIDSync: () => state.sdkOwner, conversationSort: rows => rows, SessionType: { Single: 1, Group: 3 }, useContactStore: () => ({ friendList: [{ userID: 'peer' }] }), isRetiredCustomerService: () => false, extractIMArray, normalizeIMObject, unwrapIMData, updateUnreadBadge: value => badges.push(value), readGroupMembership: () => ({ member: null }), getAuthoritativeGroupMembership: request('membership', true), setTimeout: fn => { timers.push(fn) },
  }
  const store = new Function(...Object.keys(mocks), `${strip(read('store/conversation.js'))}\nreturn useConversationStore()`)(...Object.values(mocks))
  return { store, state, calls, badges, pending, runTimers() { for (const fn of timers.splice(0)) fn() } }
}
test('conversation and unread methods self-guard account/session/SDK/reset even without listener', async () => {
  for (const method of ['getConversationList', 'getUnReadCount']) for (const invalidate of [h => { h.state.owner = 'two' }, h => { h.state.session = 's2' }, h => { h.state.sdkOwner = 'two' }, h => h.store.resetConversationState()]) {
    const h = storeFixture(), pending = h.pending(method === 'getConversationList' ? 'list' : 'unread'); const task = h.store[method](); invalidate(h); pending.resolve(ok(method === 'getConversationList' ? [{ conversationID: 'old' }] : 100)); await task
    assert.deepEqual(h.store.conversationList.value, []); assert.equal(h.store.unReadCount.value, 0); assert.ok(h.badges.every(value => value === 0))
  }
})
test('newer list/unread requests win; error and retry cannot mutate a new session', async () => {
  const h = storeFixture(), old = h.pending('unread'); const first = h.store.getUnReadCount(); const fresh = h.pending('unread'); const second = h.store.getUnReadCount(); fresh.resolve(ok(3)); await second; old.resolve(ok(99)); await first; assert.equal(h.store.unReadCount.value, 3)
  const broken = h.pending('list'); const task = h.store.getConversationList(); broken.reject(Error('network')); await tick(); h.state.session = 'new'; h.runTimers(); await task; assert.equal(h.calls.filter(([name]) => name === 'list').length, 1)
})
test('conversation requests never query for mismatched SDK owner and replace previous account cache', async () => {
  const h = storeFixture(); h.state.sdkOwner = 'other'; await h.store.getConversationList(); await h.store.getUnReadCount(); assert.equal(h.calls.length, 0)
  h.state.sdkOwner = 'one'; await h.store.getConversationList(); h.store.conversationList.value = [{ conversationID: 'old' }]; h.state.owner = h.state.sdkOwner = 'two'; h.state.session = 's2'; const pending = h.pending('list'); const task = h.store.getConversationList(); assert.deepEqual(h.store.conversationList.value, []); pending.resolve(ok([{ conversationID: 'new' }])); await task; assert.equal(h.store.conversationList.value[0].conversationID, 'new')
})

test('group read HTTP helper captures owner/session/token before origin initialization and never sends old scope with new token',async()=>{
  for(const field of ['owner','session','token']){
    const state={owner:'one',session:'s1',token:'token-one'},ready=deferred(),requests=[]
    const deps={config:{initializeRuntimeOrigin:()=>ready.promise,getApiUrl:()=> 'https://synthetic.invalid'},getIMUserID:()=>state.owner,getAuthSessionID:()=>state.session,getIMToken:()=>state.token,uni:{request:p=>requests.push(p)}}
    const readStatus=new Function(...Object.keys(deps),`${strip(read('api/openim.js'))}\nreturn getGroupMessageReadStatus`)(...Object.values(deps))
    const task=readStatus({conversationID:'c',groupID:'g',seq:1});state[field]='replaced';ready.resolve();await assert.rejects(task,/登录状态/);assert.equal(requests.length,0)
  }
})
test('group read HTTP response after owner/token/session/origin change is never exposed',async()=>{
  for(const field of ['owner','session','token','origin']){
    const state={owner:'one',session:'s1',token:'token-one',origin:'https://synthetic.invalid'},requests=[]
    const deps={config:{initializeRuntimeOrigin:async()=>{},getApiUrl:()=>state.origin},getIMUserID:()=>state.owner,getAuthSessionID:()=>state.session,getIMToken:()=>state.token,uni:{request:p=>requests.push(p)}}
    const readStatus=new Function(...Object.keys(deps),`${strip(read('api/openim.js'))}\nreturn getGroupMessageReadStatus`)(...Object.values(deps))
    const task=readStatus({conversationID:'c',groupID:'g',seq:1});await tick();assert.equal(requests[0].header.token,'token-one');state[field]='replaced';requests[0].success({statusCode:200,data:{errCode:0,data:{clientMsgID:'m'}}});await assert.rejects(task,/改变/)
  }
})

test('conversation list preserves newer changed fields and additions without dropping unrelated snapshot rows',async()=>{
  const h=storeFixture();h.store.addNewConversations({conversationID:'c',latestMsg:'before',unreadCount:1,isPinned:false})
  const waiting=h.pending('list'),loading=h.store.getConversationList()
  h.store.updateConversations({conversationID:'c',latestMsg:'new realtime',unreadCount:3})
  h.store.addNewConversations({conversationID:'added',latestMsg:'new conversation',unreadCount:1})
  waiting.resolve(ok([{conversationID:'c',latestMsg:'stale',unreadCount:1,isPinned:true},{conversationID:'unrelated',latestMsg:'server row'}]));await loading
  const rows=h.store.conversationList.value,c=rows.find(row=>row.conversationID==='c')
  assert.equal(c.latestMsg,'new realtime');assert.equal(c.unreadCount,3);assert.equal(c.isPinned,true)
  assert.deepEqual(new Set(rows.map(row=>row.conversationID)),new Set(['c','unrelated','added']))
})

test('in-flight snapshot cannot resurrect removed conversations or restore cleared preview/unread fields',async()=>{
  const h=storeFixture();h.store.addNewConversations([{conversationID:'removed',latestMsg:'secret'},{conversationID:'clear',latestMsg:'old',unreadCount:5,groupAtType:1}])
  const waiting=h.pending('list'),loading=h.store.getConversationList()
  h.store.removeConversation('removed');h.store.updateConversations({conversationID:'clear',latestMsg:'',latestMsgSendTime:0,unreadCount:0,groupAtType:0})
  waiting.resolve(ok([{conversationID:'removed',latestMsg:'secret'},{conversationID:'clear',latestMsg:'old',latestMsgSendTime:100,unreadCount:5,groupAtType:1,showName:'server name'},{conversationID:'new-page-item'}]));await loading
  const rows=h.store.conversationList.value;assert.equal(rows.some(row=>row.conversationID==='removed'),false)
  assert.deepEqual(rows.find(row=>row.conversationID==='clear'),{conversationID:'clear',latestMsg:'',latestMsgSendTime:0,unreadCount:0,groupAtType:0,showName:'server name'})
  assert.equal(rows.some(row=>row.conversationID==='new-page-item'),true)
})

test('explicit new event can re-add a removed conversation and survives a preceding list snapshot',async()=>{
  const h=storeFixture(),waiting=h.pending('list'),loading=h.store.getConversationList();h.store.removeConversation('c');h.store.addNewConversations({conversationID:'c',latestMsg:'new after delete',unreadCount:1});waiting.resolve(ok([{conversationID:'c',latestMsg:'stale',unreadCount:0}]));await loading
  assert.equal(h.store.conversationList.value[0].latestMsg,'new after delete');assert.equal(h.store.conversationList.value[0].unreadCount,1)
})

test('empty SDK cache response and delayed retry do not discard newer conversation mutations',async()=>{
  const empty=storeFixture(),pending=empty.pending('list'),load=empty.store.getConversationList();empty.store.addNewConversations({conversationID:'new',latestMsg:'event'});pending.reject({errCode:10006,errMsg:'Cannot convert undefined or null to object'});await load;assert.equal(empty.store.conversationList.value[0].conversationID,'new')
  const h=storeFixture(),failed=h.pending('list'),loading=h.store.getConversationList();failed.reject(Error('offline'));await tick();h.store.addNewConversations({conversationID:'new',latestMsg:'before retry',unreadCount:3});const retry=h.pending('list');h.runTimers();await tick();retry.resolve(ok([{conversationID:'new',latestMsg:'older',unreadCount:0}]));await loading;assert.equal(h.store.conversationList.value[0].latestMsg,'before retry')
})

test('local read and newer SDK total count supersede previously pending unread queries',async()=>{
  for(const kind of ['local','event']){
    const h=storeFixture();h.store.addNewConversations({conversationID:'c',unreadCount:7});h.store.unReadCount.value=10;const pending=h.pending('unread'),loading=h.store.getUnReadCount()
    if(kind==='local')h.store.markConversationReadLocally('c');else h.store.applyUnreadCount(3)
    pending.resolve(ok(10));await loading;assert.equal(h.store.unReadCount.value,3);assert.equal(h.badges.at(-1),3)
  }
  const h=storeFixture();h.store.unReadCount.value=3;for(const value of [null,undefined,'',true,-1,NaN,1.5])h.store.applyUnreadCount(value);assert.equal(h.store.unReadCount.value,3)
})

test('owned SDK unread events use the versioned store entry and mismatch cannot overwrite the badge',()=>{
  const h=fixture(),actualStore=storeFixture();h.conversation.applyUnreadCount=actualStore.store.applyUnreadCount
  h.emit('OnTotalUnreadMessageCountChanged',ok(4));assert.equal(actualStore.store.unReadCount.value,4);assert.deepEqual(actualStore.badges,[4])
  h.state.sdkOwner='other';h.emit('OnTotalUnreadMessageCountChanged',ok(99));assert.equal(actualStore.store.unReadCount.value,4);assert.deepEqual(actualStore.badges,[4])
})
