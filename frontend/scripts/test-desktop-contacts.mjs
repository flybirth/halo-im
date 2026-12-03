import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'
import { test } from 'node:test'
import { parse, compileScript, compileTemplate } from '@vue/compiler-sfc'

const accessSource = await readFile(new URL('../utils/accessError.js', import.meta.url), 'utf8')
const moduleSource = (await readFile(new URL('../desktop/services/desktopContacts.js', import.meta.url), 'utf8'))
  .replace(/import \{ accessErrorMessage \} from '\.\.\/\.\.\/utils\/accessError\.js'\r?\n/, `${accessSource.replace(/^export /gm, '')}\n`)
const { createContactBusinessAdapters, createDesktopContactsService, readAllDesktopContacts, normalizeContacts, contactData, filterContacts, contactErrorMessage, createContactRequestScope } = await import(`data:text/javascript;base64,${Buffer.from(moduleSource).toString('base64')}`)
const response = (data) => ({ errCode: 0, data })
const friend = { friendUserID: 'friend-a', nickname: '测试朋友', remark: '工作联系人' }
const group = { groupID: 'group-a', groupName: '测试群', memberCount: 2 }

function fixture(overrides = {}) {
  let owner = 'owner-a'
  let ready = true
  const calls = []
  const sdk = {
    getFriendList: async () => response([friend]),
    getBlackList: async () => response([]),
    getJoinedGroupList: async () => response([group]),
    getSpecifiedGroupsInfo: async () => response([group]),
    checkFriend: async ([id]) => response([{ userID: id, result: 1 }]),
    getOneConversation: async (params) => { calls.push(['conversation', params]); return response({ conversationID: 'conversation-a', userID: params.sourceID }) },
    deleteFriend: async (id) => { calls.push(['remove', id]); return response(null) },
    addBlack: async (params) => { calls.push(['block', params]); return response(null) },
    removeBlack: async (id) => { calls.push(['unblock', id]); return response(null) },
    getFriendApplicationListAsApplicant: async () => response([]),
    addFriend: async (params) => { calls.push(['add', params]); return response(null) },
    joinGroup: async (params) => { calls.push(['join', params]); return response(null) },
    ...overrides.sdk,
  }
  const userApi = {
    getUserInfo: async () => ({ code: 0, data: { nickname: '测试朋友', registration_no_masked: '123****890', presence: { visible: false } } }),
    searchUser: async (keyword) => { calls.push(['search', keyword]); return { code: 0, data: { data: [{ user_id: 'friend-a', nickname: '测试朋友' }] } } },
    updateFriendRemark: async (id, value) => { calls.push(['remark', id, value]); return { code: 0, data: null } },
    ...overrides.userApi,
  }
  const groupApi = {
    resolveGroupInviteCode: async (inviteCode) => { calls.push(['resolve', inviteCode]); return { code: 0, data: { group_id: 'group-b', group_name: '邀请群', join_approval: 1 } } },
    createGroup: async (data) => { calls.push(['create', data]); return { code: 0, data: { group_id: 'new-group' } } },
    ...overrides.groupApi,
  }
  return {
    calls,
    setOwner: (value) => { owner = value },
    setReady: (value) => { ready = value },
    service: createDesktopContactsService({ sdk, userApi, groupApi, getOwner: () => owner, getMembership: overrides.getMembership || (async (id) => id === 'group-a'), isReady: () => ready, hiddenIDs: () => ['official'], isProtected: (id) => id === 'official' }),
  }
}

test('business adapter retains authenticated contracts and suppresses legacy raw error toasts', async () => {
  const calls = []
  const { userApi, groupApi } = createContactBusinessAdapters({
    get: async (...args) => { calls.push(['GET', ...args]) },
    post: async (...args) => { calls.push(['POST', ...args]) },
  })
  await userApi.getUserInfo('friend-a')
  await userApi.searchUser('complete-account')
  await userApi.updateFriendRemark('friend-a', '备注')
  await groupApi.resolveGroupInviteCode('ABC123')
  await groupApi.createGroup({ name: '测试群', member_ids: ['friend-a'] })
  assert.deepEqual(calls, [
    ['GET', '/front/api/user/info', { user_id: 'friend-a' }, { silent: true }],
    ['GET', '/front/api/user/search', { keyword: 'complete-account', page: 1, page_size: 20 }, { silent: true }],
    ['POST', '/front/api/user/friend_remark', { friend_user_id: 'friend-a', remark: '备注' }, { silent: true }],
    ['POST', '/front/api/group/resolve_invite_code', { invite_code: 'ABC123' }, { silent: true }],
    ['POST', '/front/api/group/create', { name: '测试群', member_ids: ['friend-a'] }, { silent: true }],
  ])
})

test('normalizes SDK/string envelopes, deduplicates contacts and hides official/retired accounts', () => {
  const data = JSON.stringify({ data: [{ friendInfo: friend }, friend, { userID: 'official', nickname: '官方客服' }, { userID: '', nickname: '无效' }] })
  assert.equal(normalizeContacts(data, 'friend', ['official']).length, 1)
  assert.equal(normalizeContacts(data, 'friend', ['official'])[0].name, '工作联系人')
  assert.equal(normalizeContacts([{ userID: 'raw-technical-id' }])[0].name, 'LINKX 用户')
  assert.equal(normalizeContacts([group], 'group')[0].subtitle, '2 位成员')
  assert.throws(() => normalizeContacts({ data: { unexpected: [] } }), /INVALID_RESPONSE/)
  assert.throws(() => contactData({ errCode: 1002, data: [] }), (error) => error.errCode === 1002)
})

test('local filtering does not expose/search raw internal IDs', () => {
  const rows = normalizeContacts([friend])
  assert.equal(filterContacts(rows, '工作').length, 1)
  assert.equal(filterContacts(rows, '测试').length, 1)
  assert.equal(filterContacts(rows, 'friend-a').length, 0)
})

test('network and SDK failures remain failures, with Chinese-only customer text', async () => {
  const f = fixture({ sdk: { getFriendList: async () => { throw new Error('Network timeout txSecret=secret') } } })
  await assert.rejects(f.service.list('friend'), /Network timeout/)
  assert.equal(contactErrorMessage(new Error('Network timeout txSecret=secret')), '网络连接不稳定，请稍后重试')
  assert.equal(contactErrorMessage({ msgKey: 'group.not_member', message: 'You are not a member of this group' }), '你已不在这个群聊中')
  assert.equal(contactErrorMessage({ message: 'You can only call friends' }), '只能与好友通话')
  assert.equal(contactErrorMessage({ errCode: 1002, errMsg: 'NoPermissionError' }), '当前没有操作权限，请刷新后重试')
  assert.equal(contactErrorMessage({ errCode: 1506, errMsg: 'TokenKickedError' }), '聊天连接已失效，请重新登录')
  assert.equal(contactErrorMessage(new Error('TokenKickedError')), '聊天连接已失效，请重新登录')
  assert.equal(contactErrorMessage({ errCode: 1501, errMsg: 'TokenExpiredError' }), '登录状态已过期，请重新登录')
  assert.equal(contactErrorMessage(new Error('https://internal/path?secret=123')), '操作未完成，请稍后重试')
})

test('scope cancels stale detail/search results on tab change, owner change and unmount', () => {
  let owner = 'a'
  const scope = createContactRequestScope(() => owner)
  const first = scope.capture()
  assert.equal(first(), true)
  scope.invalidate()
  assert.equal(first(), false)
  const second = scope.capture()
  owner = 'b'
  assert.equal(second(), false)
  const third = scope.capture()
  scope.dispose()
  assert.equal(third(), false)
})

test('SDK cold-start refuses requests until the active session is ready', async () => {
  const f = fixture()
  f.setReady(false)
  await assert.rejects(f.service.list('friend'), /SESSION_NOT_READY/)
  f.setReady(true)
  assert.equal((await f.service.list('friend')).length, 1)
})

test('account change after awaited relationship validation cannot mutate the next account', async () => {
  let release
  const pending = new Promise((resolve) => { release = resolve })
  const f = fixture({ sdk: { checkFriend: () => pending } })
  const save = f.service.remark({ id: 'friend-a' }, '新备注')
  f.setOwner('owner-b')
  release(response([{ userID: 'friend-a', result: 1 }]))
  await assert.rejects(save, /STALE_OWNER/)
  assert.deepEqual(f.calls, [])
})

test('deactivated or unmounted workspace cannot continue a delayed mutation', async () => {
  let release
  const pending = new Promise((resolve) => { release = resolve })
  const f = fixture({ sdk: { checkFriend: () => pending } })
  const remove = f.service.remove({ id: 'friend-a' })
  f.setReady(false)
  release(response([{ userID: 'friend-a', result: 1 }]))
  await assert.rejects(remove, /SESSION_NOT_READY/)
  assert.deepEqual(f.calls, [])
})

test('friend detail respects business profile and fresh relationship/blacklist', async () => {
  const f = fixture()
  const detail = await f.service.detail({ ...normalizeContacts([friend])[0] })
  assert.equal(detail.isFriend, true)
  assert.equal(detail.isBlocked, false)
  assert.equal(detail.profile.registration_no_masked, '123****890')
  assert.equal(detail.profile.presence.visible, false)
})

test('group-origin contact profile and add action recheck server privacy before disclosure or mutation', async () => {
  const target = { id: 'friend-a', kind: 'friend', name: '群昵称', raw: {}, sourceGroupID: 'group-a' }
  const hidden = fixture({ userApi: { getUserInfo: async () => ({ code: 0, data: { nickname: '隐藏姓名', group_profile_visible: 0, can_add_from_group: 0 } }) } })
  await assert.rejects(hidden.service.detail(target), /GROUP_PROFILE_HIDDEN/)
  await assert.rejects(hidden.service.add(target, '你好'), /GROUP_ADD_CLOSED/)
  assert.equal(hidden.calls.length, 0)
  const visible = fixture({ userApi: { getUserInfo: async () => ({ code: 0, data: { nickname: '允许查看', group_profile_visible: 1, can_add_from_group: 0 } }) } })
  assert.equal((await visible.service.detail(target)).canAdd, false)
})

test('opening a contact checks relationship before requesting the original conversation contract', async () => {
  const f = fixture()
  await f.service.conversation({ id: 'friend-a', kind: 'friend' })
  assert.deepEqual(f.calls, [['conversation', { sourceID: 'friend-a', sessionType: 1 }]])
  const blocked = fixture({ sdk: { getBlackList: async () => response([{ userID: 'friend-a' }]) } })
  await assert.rejects(blocked.service.conversation({ id: 'friend-a', kind: 'friend' }), /BLOCKED/)
  assert.deepEqual(blocked.calls, [])
  const removed = fixture({ sdk: { checkFriend: async () => response([{ userID: 'friend-a', result: 0 }]) } })
  await assert.rejects(removed.service.conversation({ id: 'friend-a', kind: 'friend' }), /NOT_FRIEND/)
})

test('left groups cannot be opened even when a stale group card remains visible', async () => {
  const f = fixture({ getMembership: async () => false })
  await assert.rejects(f.service.conversation({ id: 'group-a', kind: 'group' }), /NOT_MEMBER/)
  await assert.rejects(f.service.detail({ id: 'group-a', kind: 'group' }), /NOT_MEMBER/)
  assert.deepEqual(f.calls, [])
  const current = fixture()
  await current.service.conversation({ id: 'group-a', kind: 'group' })
  assert.deepEqual(current.calls, [['conversation', { sourceID: 'group-a', sessionType: 3 }]])
})

test('friend remark, delete and blacklist use established contracts and protect special/self accounts', async () => {
  const f = fixture()
  await f.service.remark({ id: 'friend-a' }, '  新备注  ')
  await f.service.remove({ id: 'friend-a' })
  await f.service.block({ id: 'friend-a' }, true)
  await f.service.block({ id: 'friend-a' }, false)
  assert.deepEqual(f.calls, [['remark', 'friend-a', '新备注'], ['remove', 'friend-a'], ['block', { toUserID: 'friend-a' }], ['unblock', 'friend-a']])
  await assert.rejects(f.service.remove({ id: 'official' }), /PROTECTED_CONTACT/)
  await assert.rejects(f.service.block({ id: 'owner-a' }, true), /PROTECTED_CONTACT/)
  await assert.rejects(f.service.remark({ id: 'friend-a' }, '名'.repeat(33)), /INVALID_REMARK/)
})

test('exact account search and friend requests do not bypass privacy or resend pending requests', async () => {
  const f = fixture({ sdk: { checkFriend: async () => response([{ userID: 'friend-a', result: 0 }]) } })
  assert.equal((await f.service.search('  12345678 ')).length, 1)
  assert.equal(await f.service.add({ id: 'friend-a' }), 'sent')
  assert.deepEqual(f.calls, [['search', '12345678'], ['add', { toUserID: 'friend-a', reqMsg: '请求添加你为好友' }]])
  const pending = fixture({ sdk: { checkFriend: async () => response([{ result: 0 }]), getFriendApplicationListAsApplicant: async () => response([{ toUserID: 'friend-a', handleResult: 0 }]) } })
  assert.equal(await pending.service.add({ id: 'friend-a' }), 'pending')
  assert.deepEqual(pending.calls, [])
})

test('group invitation validates a fresh server rule and does not treat pending approval as joined', async () => {
  const f = fixture()
  const invitation = await f.service.resolveInvite('abc123')
  assert.equal(invitation.inviteCode, 'ABC123')
  assert.equal(await f.service.join(invitation), 'pending')
  assert.deepEqual(f.calls.at(-1), ['join', { groupID: 'group-b', reqMsg: '申请加入群聊', joinSource: 4 }])
  await assert.rejects(f.service.resolveInvite('bad'), /INVALID_INVITE/)
  const closed = fixture({ groupApi: { resolveGroupInviteCode: async () => ({ code: 0, data: { group_id: 'group-b', join_approval: 2 } }) } })
  await assert.rejects(closed.service.join(invitation), /JOIN_CLOSED/)
  assert.deepEqual(closed.calls, [])
})

test('group creation only accepts fresh non-blocked friend selections and does not silently truncate names', async () => {
  const f = fixture()
  await f.service.create(' 测试群 ', ['friend-a', 'friend-a'])
  assert.deepEqual(f.calls, [['create', { name: '测试群', member_ids: ['friend-a'] }]])
  await assert.rejects(f.service.create('测试群', ['stranger']), /INVALID_MEMBERS/)
  await assert.rejects(f.service.create('群'.repeat(31), ['friend-a']), /INVALID_NAME/)
  const blocked = fixture({ sdk: { getBlackList: async () => response([{ userID: 'friend-a' }]) } })
  await assert.rejects(blocked.service.create('测试群', ['friend-a']), /INVALID_MEMBERS/)
  assert.deepEqual(blocked.calls, [])
})

test('desktop uses installed SDK offset/count paging past 999 for friends, groups and blacklist', async () => {
  for (const [kind, method, legacy] of [['friend', 'getFriendListPage', 'getFriendList'], ['group', 'getJoinedGroupListPage', 'getJoinedGroupList'], ['black', 'getBlackList', 'getBlackList']]) {
    const records = Array.from({ length: 1107 }, (_, index) => kind === 'group' ? { groupID: `g${index}`, groupName: `合成群${index}` } : { userID: `u${index}`, nickname: `合成用户${index}` })
    const pages = []
    const f = fixture({ sdk: { [legacy]: async () => { throw new Error('must not use capped legacy wrapper') }, IMSDK: { [method]: async ({ offset, count }) => { pages.push({ offset, count }); return response(records.slice(offset, offset + count)) } } } })
    const result = await f.service.list(kind)
    assert.equal(result.length, records.length); assert.ok(result.some(row => row.id === (kind === 'group' ? 'g1106' : 'u1106')))
    assert.deepEqual(pages, Array.from({ length: 12 }, (_, index) => ({ offset: index * 100, count: 100 })))
  }
})

test('full terminal pages request the next empty page, with hidden filtering only after pagination', async () => {
  const values = Array.from({ length: 1000 }, (_, index) => ({ userID: index === 0 ? 'official' : `u${index}`, nickname: '合成用户' })), offsets = []
  const f = fixture({ sdk: { IMSDK: { getFriendListPage: async ({ offset, count }) => { offsets.push(offset); return response(values.slice(offset, offset + count)) } } } })
  const result = await f.service.list('friend')
  assert.equal(result.length, 999); assert.ok(result.some(row => row.id === 'u999'))
  assert.deepEqual(offsets, Array.from({ length: 11 }, (_, index) => index * 100))
})

test('repeated/moving pages fail explicitly instead of looping forever or publishing a partial list', async () => {
  let calls = 0
  const page = Array.from({ length: 100 }, (_, index) => ({ userID: `u${index}` }))
  const f = fixture({ sdk: { IMSDK: { getFriendListPage: async () => { calls++; return response(page) } } } })
  await assert.rejects(f.service.list('friend'), error => error.code === 'LIST_CHANGED')
  assert.equal(calls, 2); assert.match(contactErrorMessage({ code: 'LIST_CHANGED' }), /保留原列表/)
})

test('malformed or failed later pages never become a successful short complete list', async () => {
  const first = Array.from({ length: 100 }, (_, index) => ({ userID: `u${index}` }))
  for (const second of [response([null]), response({ rows: [] }), { errCode: 1002, data: [] }, response([{ nickname: '缺少身份' }])]) {
    let calls = 0
    const f = fixture({ sdk: { IMSDK: { getFriendListPage: async () => ++calls === 1 ? response(first) : second } } })
    await assert.rejects(f.service.list('friend')); assert.equal(calls, 2)
  }
})

test('missing pagination support refuses a full legacy page and reports the limitation explicitly', async () => {
  const f = fixture({ sdk: { getFriendList: async () => response(Array.from({ length: 999 }, (_, index) => ({ userID: `u${index}` }))) } })
  await assert.rejects(f.service.list('friend'), error => error.code === 'LIST_PAGINATION_UNAVAILABLE')
  assert.match(contactErrorMessage({ code: 'LIST_PAGINATION_UNAVAILABLE' }), /无法加载完整通讯录/)
  assert.deepEqual(await readAllDesktopContacts({ getFriendList: async () => response([]) }, 'friend', call => call()), [])
})

test('owner/readiness changes during a later page stop pagination before any subsequent request', async () => {
  for (const change of ['owner', 'ready']) {
    let resolvePage, calls = 0
    const first = Array.from({ length: 100 }, (_, index) => ({ userID: `u${index}` }))
    const f = fixture({ sdk: { IMSDK: { getFriendListPage: async () => { calls++; return calls === 1 ? response(first) : new Promise(resolve => { resolvePage = resolve }) } } } })
    const pending = f.service.list('friend'); for (let index = 0; index < 8; index++) await Promise.resolve()
    assert.equal(calls, 2); if (change === 'owner') f.setOwner('other'); else f.setReady(false)
    resolvePage(response(first.map(row => ({ userID: `later-${row.userID}` }))))
    await assert.rejects(pending); assert.equal(calls, 2)
  }
})

test('group creation includes later-page friends and relationship checks honor later-page blacklists', async () => {
  const friends = Array.from({ length: 1005 }, (_, index) => ({ userID: `u${index}`, nickname: '合成用户' }))
  const black = Array.from({ length: 1001 }, (_, index) => ({ userID: index === 1000 ? 'friend-a' : `blocked${index}` }))
  const f = fixture({ sdk: { IMSDK: { getFriendListPage: async ({ offset, count }) => response(friends.slice(offset, offset + count)), getBlackList: async ({ offset, count }) => response(black.slice(offset, offset + count)) } } })
  await f.service.create('完整名单群', ['u1004'])
  assert.deepEqual(f.calls, [['create', { name: '完整名单群', member_ids: ['u1004'] }]])
  await assert.rejects(f.service.conversation({ id: 'friend-a', kind: 'friend' }), error => error.code === 'BLOCKED')
  assert.equal(f.calls.some(row => row[0] === 'conversation'), false)
})

test('new desktop component compiles independently with semantic split-view, accessible modal and no raw identifier rendering', async () => {
  const filename = fileURLToPath(new URL('../desktop/components/DesktopContacts.vue', import.meta.url))
  const source = await readFile(filename, 'utf8')
  const { descriptor, errors } = parse(source, { filename })
  assert.deepEqual(errors, [])
  const script = compileScript(descriptor, { id: 'desktop-contacts-test' })
  const template = compileTemplate({ source: descriptor.template.content, filename, id: 'desktop-contacts-test', compilerOptions: { bindingMetadata: script.bindings } })
  assert.deepEqual(template.errors, [])
  assert.match(source, /aria-modal="true"/)
  assert.match(source, /scope\.dispose\(\)/)
  assert.match(source, /var\(--linkx-font-sans\)/)
  assert.doesNotMatch(descriptor.template.content, /\{\{\s*(?:contact|selected|detail)\.(?:id|userID|groupID)\s*\}\}/)
  assert.doesNotMatch(source, /fixtures?|https?:\/\/fonts\./i)
})

test('clear preserves SDK cutoff-aware metadata while remove clears shared state before notifying the workspace', async () => {
  const source = await readFile(new URL('../desktop/components/DesktopContacts.vue', import.meta.url), 'utf8')
  const body = source.slice(source.indexOf('function managementChanged(result)'), source.indexOf('defineExpose({ openTab, openRoute })'))
  assert.match(body, /^function managementChanged\(result\)/)
  const calls = [], props = { active: true }
  const store = {
    conversationList: [{ conversationID: 'conversation-a', unreadCount: 7, latestMsg: 'old', isPinned: false }],
    markConversationReadLocally: id => calls.push(['read', id]),
    removeConversation: id => calls.push(['remove', id]),
    updateConversations: patch => calls.push(['update', patch]),
  }
  const change = new Function('props', 'conversations', 'contacts', 'detail', 'resetSelection', 'emit', 'loadList', `${body};return managementChanged`)(props, store, {}, { value: null }, () => {}, (...args) => calls.push(['emit', ...args]), () => {})
  for (const kind of ['clear', 'remove']) {
    calls.length = 0
    const result = { kind, conversationID: 'conversation-a', ...(kind === 'clear' ? { minSeq: 5 } : {}) }
    change(result)
    assert.deepEqual(calls, [
      ...(kind === 'remove' ? [['read', 'conversation-a'], ['remove', 'conversation-a']] : []),
      ['emit', 'changed', result],
    ])
  }
  calls.length = 0
  change({ kind: 'conversation', conversationID: 'conversation-a', patch: { isPinned: true } })
  assert.deepEqual(calls[0], ['update', { conversationID: 'conversation-a', isPinned: true }], 'Do not mark untouched stale preview/unread fields as fresh updates')
  calls.length = 0; props.active = false
  change({ kind: 'remove', conversationID: 'conversation-a' })
  assert.deepEqual(calls, [], 'Hidden workspace must ignore obsolete management callbacks')
})
