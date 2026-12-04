import assert from 'node:assert/strict'
import { test } from 'node:test'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { createDesktopCompiler, desktopStylesPlugin } from '../desktop/build/native-controls.mjs'
import { createContactManagement, createManagementBusiness, applicationKey, managementMember, managementError } from '../desktop/services/desktopContactManagement.js'
const ok = (data) => ({ errCode: 0, data })
const person = (id, role = 3) => ({ im_user_id: id, role, group_nickname: '', display_name: `合成 ${id}`, masked_name: '合**', allows_group_profile_entry: 1 })
const deferred = () => { let resolve; const promise = new Promise((yes) => { resolve = yes }); return { promise, resolve } }
function fixture() {
  let owner = 'me'; let context = 'A'; let active = true; let ready = true; let sdkOwner = 'me'; let joined = true
  const calls = []; let roster = [person('me', 1), person('other', 3)]; let restricted = false
  const application = { fromUserID: 'other', toUserID: 'me', createTime: 10, handleResult: 0 }
  const groupApplication = { groupID: 'group', userID: 'other', reqTime: 11, handleResult: 0 }
  const sdk = {
    getLoginUserIDSync: () => sdkOwner, isIMSessionReady: () => ready,
    getSpecifiedGroupsInfo: async () => ok([{ groupID: 'group', groupName: '合成群', status: 0, notification: '公告' }]),
    getFriendList: async () => ok([{ userID: 'other', nickname: '其他人' }, { userID: 'hidden' }]), getBlackList: async () => ok([]),
    getOneConversation: async ({ sourceID, sessionType }) => ok({ conversationID: 'conversation', conversationType: sessionType, ...(sessionType === 3 ? { groupID: sourceID } : { userID: sourceID }), isPinned: false, recvMsgOpt: 0 }),
    getFriendApplicationListAsRecipient: async () => ok([application]), getGroupApplicationListAsRecipient: async () => ok([groupApplication]),
  }
  for (const name of ['setConversation', 'clearConversationAndDeleteAllMsg', 'deleteConversationAndDeleteAllMsg', 'quitGroup', 'acceptFriendApplication', 'refuseFriendApplication', 'acceptGroupApplication', 'refuseGroupApplication']) sdk[name] = async (params) => { calls.push([name, params]); return ok(null) }
  sdk.clearConversationAndDeleteAllMsg = async conversationID => { calls.push(['clearConversationAndDeleteAllMsg', conversationID]); return ok({ conversationID, minSeq: 5 }) }
  const api = {
    detail: async () => ({ code: 0, data: { group_id: 'group', name: '合成群', join_approval: 1 } }),
    members: async (_id, page) => ({ code: 0, data: { data: roster, current_page: page, last_page: 1, total: roster.length, member_friend_add_disabled: restricted ? 1 : 0 } }),
    inviteCode: async () => ok({ invite_code: 'ABC123' }), profile: async () => ok({ nickname: '其他人', group_profile_visible: 1, can_add_from_group: 1 }),
    searchInvite: async () => ok([{ user_id: 'found', nickname: '找到的人' }]),
    action: async (...args) => { calls.push(['action', ...args]); return ok({ joined: true }) },
    setting: async (...args) => { calls.push(['setting', ...args]); return ok(null) },
  }
  const service = createContactManagement({ sdk, api, getOwner: () => owner, getContext: () => context, current: () => active, getMembership: async () => joined, hiddenIDs: () => ['hidden'] })
  return { service, calls, sdk, api, application, groupApplication, setOwner(value) { owner = value }, setContext(value) { context = value }, setActive(value) { active = value }, setReady(value) { ready = value }, setSdkOwner(value) { sdkOwner = value }, setJoined(value) { joined = value }, setRoster(value) { roster = value }, setRestricted(value) { restricted = value } }
}
test('business adapter uses original group/chat/privacy contracts only', async () => {
  const calls = []; const api = createManagementBusiness({ get: async (...args) => { calls.push(['get', ...args]) }, post: async (...args) => { calls.push(['post', ...args]) } })
  await api.members('g', 2); await api.profile('u', 'g'); await api.searchInvite('g', 'account'); await api.action('g', 'discovery', { allow: 0 }); await api.setting({ conversationID: 'c', conversationType: 3 }, 'mute', true)
  assert.deepEqual(calls, [
    ['get', '/front/api/group/members', { group_id: 'g', page: 2, page_size: 100 }, { silent: true }],
    ['get', '/front/api/user/info', { user_id: 'u', group_id: 'g' }, { silent: true }],
    ['get', '/front/api/user/searchByGroup', { groupId: 'g', keyword: 'account' }, { silent: true }],
    ['post', '/front/api/group/set_member_friend_add', { group_id: 'g', allow: 0 }, { silent: true }],
    ['post', '/front/api/chat/set_mute', { chat_id: 'c', chat_type: 2, is_muted: 1 }, { silent: true }],
  ])
  assert.throws(() => api.action('g', 'arbitrary', {}), /不可用/)
})
test('loads actual group detail and fresh paginated business role, masks identity when restricted', async () => {
  const f = fixture(); f.setRestricted(true); const result = await f.service.group('group')
  assert.equal(result.role, 100); assert.equal(result.page.items[1].name, '合**'); assert.equal(result.page.items[1].canProfile, false)
  assert.equal(result.joinMode, 1); assert.equal(result.announcement, '公告')
  assert.equal(managementMember({ ...person('x'), group_nickname: '群昵称' }, true).name, '群昵称')
})
test('authoritative left group and invalid member policy fail closed', async () => {
  const f = fixture(); f.setJoined(false); await assert.rejects(f.service.groupAction('group', 'name', '新名字'), /不在这个群/); assert.equal(f.calls.length, 0)
  f.setJoined(true); f.api.members = async () => ok({ data: [], current_page: 1, last_page: 1 }); await assert.rejects(f.service.group('group'), /暂时无法读取/)
})
test('each write rechecks fresh actor and target role; stale owner UI cannot grant admin', async () => {
  const f = fixture(); await f.service.group('group'); f.setRoster([person('me', 3), person('other', 3)])
  await assert.rejects(f.service.groupAction('group', 'admin', true, 'other'), /仅群主/)
  await assert.rejects(f.service.groupAction('group', 'name', '新群'), /管理权限/); assert.equal(f.calls.length, 0)
  f.setRoster([person('me', 2), person('other', 2)]); await assert.rejects(f.service.groupAction('group', 'remove', null, 'other'), /不能对该成员/)
})
test('fresh member roles can be on later pages; repeated page data is rejected', async () => {
  const f = fixture(); f.api.members = async (_id, page) => ok({ data: page === 1 ? [person('other')] : [person('me', 1)], current_page: page, last_page: 2, member_friend_add_disabled: 0 })
  await f.service.groupAction('group', 'transfer', null, 'other'); assert.deepEqual(f.calls[0], ['action', 'group', 'transfer', { user_id: 'other' }])
  f.api.members = async (_id, page) => ok({ data: [person('other')], current_page: page, last_page: 2, member_friend_add_disabled: 0 })
  await assert.rejects(f.service.groupAction('group', 'name', '名称'), /列表已变化/)
})
test('group rules, metadata, mute and admin preserve original payloads', async () => {
  const f = fixture()
  for (const [action, value, target, values] of [
    ['name', '新群', '', { name: '新群' }], ['nickname', '', '', { nickname: '' }], ['announcement', '新公告', '', { announcement: '新公告' }],
    ['join', 2, '', { join_mode: 2 }], ['discovery', true, '', { allow: 0 }], ['allMute', true, '', { is_muted: true }],
    ['mute', 600, 'other', { user_id: 'other', is_muted: true, muted_seconds: 600 }], ['admin', true, 'other', { user_id: 'other', is_admin: 1 }],
  ]) { await f.service.groupAction('group', action, value, target); assert.deepEqual(f.calls.at(-1), ['action', 'group', action, values]) }
  await assert.rejects(f.service.groupAction('group', 'mute', -1, 'other'), /禁言时长/)
})
test('owner cannot quit until transfer; normal member cannot dissolve', async () => {
  const f = fixture(); await assert.rejects(f.service.groupAction('group', 'quit'), /先转让/)
  assert.equal((await f.service.groupAction('group', 'dissolve')).kind, 'dismissed')
  f.setRoster([person('me', 3)]); await assert.rejects(f.service.groupAction('group', 'dissolve'), /仅群主/)
  assert.equal((await f.service.groupAction('group', 'quit')).kind, 'left'); assert.deepEqual(f.calls.at(-1), ['quitGroup', 'group'])
})
test('group avatar upload validates file, fresh manager role and exact original group upload fields', async () => {
  const calls = []; const api = createManagementBusiness({ get() {}, post() {}, upload: async (...args) => { calls.push(args); return ok({ group_id: 'group', avatar: '/uploads/group.png' }) } })
  const f = fixture(); f.api.avatar = api.avatar; const file = { type: 'image/png', size: 12, name: 'image.png' }
  assert.equal((await f.service.avatar('group', file)).avatar, '/uploads/group.png'); assert.deepEqual(calls[0], ['/front/api/group/upload_avatar', file, { group_id: 'group' }])
  await assert.rejects(f.service.avatar('group', { ...file, type: 'text/html' }), /请选择/)
  f.setRoster([person('me', 3)]); await assert.rejects(f.service.avatar('group', file), /管理员/); assert.equal(calls.length, 1)
})
test('actor/context/visibility/SDK owner invalidation blocks writes after awaits', async () => {
  for (const invalidate of [f => f.setOwner('other'), f => f.setContext('B'), f => f.setActive(false), f => f.setSdkOwner('other'), f => f.setReady(false), f => f.service.dispose()]) {
    const f = fixture(); const wait = deferred(); f.api.members = () => wait.promise
    const pending = f.service.groupAction('group', 'name', '新名字'); await Promise.resolve(); await Promise.resolve(); invalidate(f)
    wait.resolve(ok({ data: [person('me', 1)], current_page: 1, last_page: 1, member_friend_add_disabled: 0 }))
    await assert.rejects(pending); assert.equal(f.calls.length, 0)
  }
})
test('mutations are serialized while in flight', async () => {
  const f = fixture(); const wait = deferred(); f.api.action = () => wait.promise
  const pending = f.service.groupAction('group', 'name', '新名字')
  await assert.rejects(f.service.groupAction('group', 'announcement', '公告'), /上一项/)
  wait.resolve(ok(null)); await pending
})
test('invitation has per-person partial results without implicit replay', async () => {
  const f = fixture(); f.api.action = async (_g, action, values) => { f.calls.push([action, values]); if (values.user_id === 'bad') throw new Error('network internal token'); return ok(null) }
  const result = await f.service.invite('group', [{ id: 'other', name: '好友' }, { id: 'bad', name: '失败好友' }])
  assert.equal(result[0].ok, true); assert.equal(result[1].ok, false); assert.equal(f.calls.length, 2); assert.ok(!result[1].error.includes('token'))
  assert.equal((await f.service.inviteCandidates('group')).length, 1)
})

test('group invitation reads all friend and blacklist pages including candidates beyond 999', async () => {
  const f = fixture(), pages = [], friends = Array.from({ length: 1008 }, (_, index) => ({ userID: `u${index}`, nickname: `合成${index}` }))
  const blacklist = Array.from({ length: 1001 }, (_, index) => ({ userID: index === 1000 ? 'u1007' : `blocked${index}` }))
  f.sdk.IMSDK = {
    getFriendListPage: async ({ offset, count }) => { pages.push(['friend', offset, count]); return ok(friends.slice(offset, offset + count)) },
    getBlackList: async ({ offset, count }) => { pages.push(['black', offset, count]); return ok(blacklist.slice(offset, offset + count)) },
  }
  f.sdk.getFriendList = async () => { throw new Error('capped wrapper must not be used') }
  f.sdk.getBlackList = async () => { throw new Error('capped wrapper must not be used') }
  const result = await f.service.inviteCandidates('group')
  assert.ok(result.some(row => row.id === 'u1006')); assert.ok(!result.some(row => row.id === 'u1007'))
  assert.equal(result.length, 1007); assert.equal(pages.length, 22)
})

test('invitation list does not continue pagination after the group dialog context changes', async () => {
  const f = fixture(), delayed = deferred(); let pages = 0
  f.sdk.IMSDK = { getFriendListPage: async () => { pages++; return pages === 1 ? ok(Array.from({ length: 100 }, (_, index) => ({ userID: `u${index}` }))) : delayed.promise } }
  const pending = f.service.inviteCandidates('group'); for (let index = 0; index < 12; index++) await Promise.resolve()
  assert.equal(pages, 2); f.setContext('replacement'); delayed.resolve(ok([]))
  await assert.rejects(pending, error => error.stale === true); assert.equal(pages, 2)
})
test('group source profile revalidates privacy and never returns hidden profile', async () => {
  const f = fixture(); f.api.profile = async () => ok({ nickname: 'private', group_profile_visible: 0 }); await assert.rejects(f.service.profile('other', 'group'), /关闭群内资料入口/)
})
test('friend applications validate recipient and pending record before original SDK command', async () => {
  const f = fixture(); const result = await f.service.handleApplication('friend', f.application, true)
  assert.equal(result.handleResult, 1); assert.deepEqual(f.calls[0], ['acceptFriendApplication', { toUserID: 'other', handleMsg: '已同意' }])
  f.application.handleResult = 1; await assert.rejects(f.service.handleApplication('friend', f.application, false), /已被处理/)
})
test('group approval reconciles membership without treating a delayed projection as rejection', async () => {
  const f = fixture(); f.api.action = async () => { throw new Error('projection unavailable') }
  const result = await f.service.handleApplication('group', f.groupApplication, true)
  assert.equal(result.handleResult, 1); assert.equal(result.syncPending, true)
  assert.deepEqual(f.calls[0], ['acceptGroupApplication', { groupID: 'group', fromUserID: 'other', handleMsg: '已同意' }])
  f.setRoster([person('me', 3)]); await assert.rejects(f.service.handleApplication('group', f.groupApplication, false), /管理权限/)
})
test('SDK nested error envelope does not produce success', async () => {
  const f = fixture(); f.sdk.acceptFriendApplication = async () => ({ errCode: 1002, data: null }); await assert.rejects(f.service.handleApplication('friend', f.application, true))
  assert.equal(managementError({ message: 'secret internal stack' }), '操作未完成，请稍后重试')
})
test('conversation toggle dual-writes and compensates SDK only under same owner/context', async () => {
  const f = fixture(); const target = { userID: 'other', conversationID: 'conversation' }
  assert.deepEqual((await f.service.conversationAction(target, 'pin', true)).patch, { isPinned: true })
  assert.deepEqual(f.calls[0], ['setConversation', { conversationID: 'conversation', isPinned: true }])
  f.api.setting = async () => { throw new Error('network') }; f.calls.length = 0
  await assert.rejects(f.service.conversationAction(target, 'mute', true)); assert.deepEqual(f.calls, [['setConversation', { conversationID: 'conversation', recvMsgOpt: 2 }], ['setConversation', { conversationID: 'conversation', recvMsgOpt: 0 }]])
  f.api.setting = async () => { f.setContext('B'); throw new Error('network') }; f.calls.length = 0
  await assert.rejects(f.service.conversationAction(target, 'pin', true)); assert.equal(f.calls.length, 1)
})
test('conversation cleanup binds exact conversation identity', async () => {
  const f = fixture(); await assert.rejects(f.service.conversationAction({ userID: 'other', conversationID: 'wrong' }, 'clear'), /已变化/); assert.equal(f.calls.length, 0)
  assert.equal((await f.service.conversationAction({ userID: 'other' }, 'clear')).kind, 'clear')
  assert.deepEqual(f.calls.at(-1), ['clearConversationAndDeleteAllMsg', 'conversation'])
  await f.service.conversationAction({ userID: 'other' }, 'remove'); assert.deepEqual(f.calls.at(-1), ['deleteConversationAndDeleteAllMsg', 'conversation'])
})
test('original management SFC compiles via native desktop control pipeline', () => {
  const filename = fileURLToPath(new URL('../desktop/components/DesktopContactManager.vue', import.meta.url))
  const source = readFileSync(new URL('../desktop/components/DesktopContactManager.vue', import.meta.url), 'utf8')
  const compiler = createDesktopCompiler(); const transformed = desktopStylesPlugin().transform(source, filename); const { descriptor, errors } = compiler.parse(transformed.code, { filename })
  assert.deepEqual(errors, []); const result = compiler.compileScript(descriptor, { id: 'management-test', inlineTemplate: true }); assert.ok(result.content.includes('data-pc-native'))
})
