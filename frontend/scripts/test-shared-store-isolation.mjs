import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'

// Run the actual Pinia setup bodies, replacing only imports with isolated refs
// and transport promises. No login, SDK singleton, storage or business network.
const deferred = () => { let resolve; let reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no }); return { promise, resolve, reject } }
const ok = (data) => ({ errCode: 0, data })
function fixture(kind) {
  let owner = 'one'; let session = 'session-one'; let sdkOwner = 'one'
  const badges = []; const calls = []; const queues = new Map()
  const names = ['sdkGetSelfUserInfo', 'getProfile', 'sdkGetFriendList', 'sdkGetBlackList', 'sdkGetJoinedGroupList', 'sdkGetFriendApplicationListAsRecipient', 'sdkGetFriendApplicationListAsApplicant', 'sdkGetGroupApplicationListAsRecipient', 'sdkGetGroupApplicationListAsApplicant']
  const mocks = { defineStore: (_name, setup) => setup, ref: value => ({ value }), getIMUserID: () => owner, getAuthSessionID: () => session, getLoginUserIDSync: () => sdkOwner, getHiddenCustomerServiceUserIDs: () => ['hidden'], updateContactApplicationBadge: (value) => badges.push(value) }
  for (const name of names) mocks[name] = () => {
    calls.push(name)
    const next = queues.get(name)?.shift()
    if (next) return next.promise
    if (name === 'getProfile') return Promise.resolve({ code: 0, data: { user_id: owner, nickname: '当前账号' } })
    if (name === 'sdkGetSelfUserInfo') return Promise.resolve(ok({ userID: owner, nickname: 'SDK 账号' }))
    return Promise.resolve(ok([]))
  }
  const source = readFileSync(new URL(`../store/${kind}.js`, import.meta.url), 'utf8').replace(/^import[\s\S]*?from\s+['"][^'"]+['"]\s*\r?\n/gm, '').replace('export const ', 'const ')
  const factory = new Function(...Object.keys(mocks), `${source}\nreturn ${kind === 'user' ? 'useUserStore' : 'useContactStore'}()`)
  const store = factory(...Object.values(mocks))
  return { store, calls, badges, owner(value) { owner = value }, session(value) { session = value }, sdkOwner(value) { sdkOwner = value }, pending(name) { const item = deferred(); if (!queues.has(name)) queues.set(name, []); queues.get(name).push(item); return item } }
}

test('user profile ignores delayed response after account change, same-account session change, or reset', async () => {
  for (const invalidate of [f => f.owner('two'), f => f.session('session-two'), f => f.store.resetUserState()]) {
    const f = fixture('user'); const im = f.pending('sdkGetSelfUserInfo'); const business = f.pending('getProfile')
    const pending = f.store.getSelfInfo(); invalidate(f)
    im.resolve(ok({ userID: 'one', nickname: '旧昵称' })); business.resolve({ code: 0, data: { user_id: 'one', nickname: '旧资料' } }); await pending
    assert.deepEqual(f.store.selfInfo.value, {})
  }
})
test('same account logout/login reset cannot resurrect old profile even when tokens and ID repeat', async () => {
  const f = fixture('user'); const old = f.pending('getProfile'); const pending = f.store.getSelfInfo()
  f.store.resetUserState(); await f.store.getSelfInfo(); old.resolve({ code: 0, data: { user_id: 'one', nickname: '之前账号旧请求' } }); await pending
  assert.equal(f.store.selfInfo.value.nickname, '当前账号')
})
test('profile latest request wins over earlier completion without throwing away independent business profile', async () => {
  const f = fixture('user'); const old = f.pending('getProfile'); const pending = f.store.getSelfInfo()
  await f.store.getSelfInfo(); old.resolve({ code: 0, data: { nickname: '迟到旧资料' } }); await pending
  assert.equal(f.store.selfInfo.value.nickname, '当前账号')
  f.sdkOwner(''); await f.store.getSelfInfo(); assert.equal(f.store.selfInfo.value.nickname, '当前账号')
})
test('SDK/HTTP error objects and mismatched user identities never become profile fields', async () => {
  const f = fixture('user'); const im = f.pending('sdkGetSelfUserInfo'); const business = f.pending('getProfile'); const pending = f.store.getSelfInfo()
  im.resolve(ok({ userID: 'wrong', nickname: '不属于我' })); business.resolve({ code: 401, data: { nickname: '错误对象' } }); await pending
  assert.deepEqual(f.store.selfInfo.value, { userID: 'one' })
  const second = f.pending('getProfile'); const pending2 = f.store.getSelfInfo(); second.resolve({ code: 0, data: { user_id: 'wrong', nickname: '其他人' } }); await pending2
  assert.notEqual(f.store.selfInfo.value.nickname, '其他人')
})
test('contact SDK requests never start for logged out or mismatched SDK owner', async () => {
  for (const set of [f => f.owner(''), f => f.sdkOwner('two')]) { const f = fixture('contact'); set(f); await f.store.initContactData(); assert.deepEqual(f.calls, []); assert.deepEqual(f.store.friendList.value, []) }
})
test('all five contact snapshots ignore account/session/reset invalidation after await', async () => {
  const cases = [
    ['getFriendList', 'sdkGetFriendList', 'friendList', [{ friendUserID: 'friend', nickname: '旧好友' }]],
    ['getBlackList', 'sdkGetBlackList', 'blackList', [{ userID: 'black' }]],
    ['getGroupList', 'sdkGetJoinedGroupList', 'groupList', [{ groupID: 'group' }]],
    ['getFriendApplicationList', 'sdkGetFriendApplicationListAsRecipient', 'recvFriendApplications', [{ fromUserID: 'friend', toUserID: 'one', handleResult: 0 }]],
    ['getGroupApplicationList', 'sdkGetGroupApplicationListAsRecipient', 'recvGroupApplications', [{ groupID: 'group', userID: 'friend', handleResult: 0 }]],
  ]
  for (const [method, sdk, field, data] of cases) for (const invalidate of [f => f.owner('two'), f => f.session('session-two'), f => f.store.resetContactState(), f => f.sdkOwner('two')]) {
    const f = fixture('contact'); const wait = f.pending(sdk); const pending = f.store[method](); invalidate(f); wait.resolve(ok(data)); await pending
    assert.deepEqual(f.store[field].value, [], `${method} leaked previous identity`)
    assert.ok(f.badges.every(value => value === 0), 'stale applications must not set the badge')
  }
})
test('initial contact bootstrap cannot restore old lists after same-account reset and reload', async () => {
  const f = fixture('contact'); const oldFriends = f.pending('sdkGetFriendList'); const oldGroup = f.pending('sdkGetJoinedGroupList'); const pending = f.store.initContactData()
  f.store.resetContactState(); await f.store.initContactData()
  oldFriends.resolve(ok([{ friendUserID: 'old' }])); oldGroup.resolve(ok([{ groupID: 'old' }])); await pending
  assert.deepEqual(f.store.friendList.value, []); assert.deepEqual(f.store.groupList.value, [])
})
test('newer same-resource requests take precedence and malformed snapshots preserve known good data', async () => {
  const f = fixture('contact'); const old = f.pending('sdkGetFriendList'); const pending = f.store.getFriendList()
  const fresh = f.pending('sdkGetFriendList'); const pending2 = f.store.getFriendList(); fresh.resolve(ok([{ friendUserID: 'fresh' }, { friendUserID: 'hidden' }])); await pending2
  old.resolve(ok([{ friendUserID: 'old' }])); await pending
  assert.deepEqual(f.store.friendList.value, [{ friendUserID: 'fresh' }])
  const malformed = f.pending('sdkGetFriendList'); const pending3 = f.store.getFriendList(); malformed.resolve({ errCode: 1002, data: [] }); await pending3
  assert.deepEqual(f.store.friendList.value, [{ friendUserID: 'fresh' }])
})
test('live friend/group/blacklist mutations invalidate prior snapshots so deletion is not resurrected', async () => {
  for (const [load, sdk, remove, field, record, id] of [
    ['getFriendList', 'sdkGetFriendList', 'removeFriend', 'friendList', { friendUserID: 'friend' }, 'friend'],
    ['getBlackList', 'sdkGetBlackList', 'removeBlack', 'blackList', { userID: 'black' }, 'black'],
    ['getGroupList', 'sdkGetJoinedGroupList', 'removeGroup', 'groupList', { groupID: 'group' }, 'group'],
  ]) {
    const f = fixture('contact'); f.store[field].value = [record]; const wait = f.pending(sdk); const pending = f.store[load](); f.store[remove](id); wait.resolve(ok([record])); await pending
    assert.deepEqual(f.store[field].value, [])
  }
})
test('friend applications publish atomically only when both directions validate', async () => {
  const f = fixture('contact'); const received = f.pending('sdkGetFriendApplicationListAsRecipient'); const sent = f.pending('sdkGetFriendApplicationListAsApplicant'); const pending = f.store.getFriendApplicationList()
  received.resolve(ok([{ fromUserID: 'a', handleResult: 0 }])); await Promise.resolve(); assert.deepEqual(f.store.recvFriendApplications.value, [])
  sent.resolve({ errCode: 1002, data: [] }); await assert.rejects(pending); assert.deepEqual(f.store.recvFriendApplications.value, []); assert.equal(f.badges.length, 0)
})
test('approval event and reset protect resolved-group map and badge against stale list', async () => {
  const f = fixture('contact'); const application = { groupID: 'g', userID: 'person', reqTime: 123, handleResult: 0 }; f.store.recvGroupApplications.value = [application]
  const wait = f.pending('sdkGetGroupApplicationListAsRecipient'); const pending = f.store.getGroupApplicationList(); f.store.resolveGroupApplication(application, 1)
  wait.resolve(ok([application])); await pending; assert.equal(f.store.recvGroupApplications.value[0].handleResult, 1)
  f.store.resetContactState(); const fresh = f.pending('sdkGetGroupApplicationListAsRecipient'); const pending2 = f.store.getGroupApplicationList(); fresh.resolve(ok([application])); await pending2
  assert.equal(f.store.recvGroupApplications.value[0].handleResult, 0); assert.equal(f.badges.at(-1), 1)
})
test('owner change clears old cached state before loading another account', async () => {
  const f = fixture('contact'); await f.store.getFriendList(); f.store.friendList.value = [{ friendUserID: 'old' }]
  f.owner('two'); f.session('session-two'); f.sdkOwner('two'); const wait = f.pending('sdkGetFriendList'); const pending = f.store.getFriendList()
  assert.deepEqual(f.store.friendList.value, []); wait.resolve(ok([{ friendUserID: 'new' }])); await pending; assert.equal(f.store.friendList.value[0].friendUserID, 'new')
})
