import { accessErrorMessage } from '../../utils/accessError.js'

// Browser workspace adapter. Dependencies are injected so the existing SDK,
// business authentication and privacy rules remain the only data sources.
function failure(code) {
  const error = new Error(code)
  error.code = code
  return error
}

// Same published business contracts as api/user.js and api/group.js. Suppress
// the legacy request client's raw server toast; the workspace renders its own
// bounded Chinese error state while retaining the shared auth/session client.
export function createContactBusinessAdapters({ get, post }) {
  const options = { silent: true }
  return {
    userApi: {
      getUserInfo: (id, groupID = '') => get('/front/api/user/info', { user_id: id, ...(groupID ? { group_id: groupID } : {}) }, options),
      searchUser: (keyword) => get('/front/api/user/search', { keyword, page: 1, page_size: 20 }, options),
      updateFriendRemark: (id, remark) => post('/front/api/user/friend_remark', { friend_user_id: id, remark }, options),
    },
    groupApi: {
      resolveGroupInviteCode: (code) => post('/front/api/group/resolve_invite_code', { invite_code: code }, options),
      createGroup: (data) => post('/front/api/group/create', data, options),
    },
  }
}

export function contactData(response) {
  let value = response
  for (let depth = 0; depth < 8; depth += 1) {
    if (typeof value === 'string') {
      try { value = JSON.parse(value) } catch { throw failure('INVALID_RESPONSE') }
      continue
    }
    if (!value || Array.isArray(value) || typeof value !== 'object') return value
    if (value.errCode !== undefined && Number(value.errCode) !== 0) throw value
    if (value.code !== undefined && Number(value.code) !== 0) throw value
    if (!Object.prototype.hasOwnProperty.call(value, 'data')) return value
    value = value.data
  }
  throw failure('INVALID_RESPONSE')
}

function arrayData(response) {
  const value = contactData(response)
  if (!Array.isArray(value)) throw failure('INVALID_RESPONSE')
  return value.filter((item) => item && typeof item === 'object')
}

// @openim/client-sdk 3.8.3 exposes these methods with { offset, count } and
// returns ApiResponse<T[]> (lib/core/api/{friend,group}.d.ts). The shared mobile
// wrappers request only the first 999 entries, so desktop must not use them as
// proof that a list is complete. Keep one owner/context guard across every page.
export async function readAllDesktopContacts(sdk, kind, request) {
  const methods = { friend: ['getFriendListPage', 'getFriendList'], group: ['getJoinedGroupListPage', 'getJoinedGroupList'], black: ['getBlackList', 'getBlackList'] }
  const names = methods[kind]
  if (!names) throw failure('INVALID_RESPONSE')
  const [pagedName, legacyName] = names
  const paged = typeof sdk.IMSDK?.[pagedName] === 'function' ? sdk.IMSDK
    : kind !== 'black' && typeof sdk[pagedName] === 'function' ? sdk : null
  if (!paged) {
    if (typeof sdk[legacyName] !== 'function') throw failure('LIST_PAGINATION_UNAVAILABLE')
    const values = arrayData(await request(() => sdk[legacyName]()))
    // Older injected SDKs can confirm a short first page only. A full legacy
    // page is ambiguous and must produce an explicit error, never truncation.
    if (values.length >= 999) throw failure('LIST_PAGINATION_UNAVAILABLE')
    return values
  }
  const count = 100, result = [], seen = new Set()
  for (let offset = 0; ; offset += count) {
    const page = contactData(await request(() => paged[pagedName]({ offset, count })))
    if (!Array.isArray(page) || page.some((item) => !item || Array.isArray(item) || typeof item !== 'object')) throw failure('INVALID_RESPONSE')
    if (page.length > count) throw failure('LIST_CHANGED')
    for (const record of page) {
      const value = record.friendInfo || record.blackInfo || record
      const id = String(kind === 'group' ? value.groupID || value.group_id || '' : value.friendUserID || value.userID || value.user_id || '')
      // Overlapping pages mean offset pagination moved while reading. Keeping
      // the prior complete UI and asking to refresh is safer than hiding gaps.
      if (!id || seen.has(id)) throw failure('LIST_CHANGED')
      seen.add(id); result.push(record)
    }
    if (page.length < count) return result
  }
}

export function normalizeContacts(response, kind = 'friend', hiddenIDs = []) {
  const hidden = new Set(hiddenIDs.map(String))
  const seen = new Set()
  return arrayData(response).flatMap((record) => {
    const value = record.friendInfo || record.blackInfo || record
    const id = String(kind === 'group' ? value.groupID || value.group_id || '' : value.friendUserID || value.userID || value.user_id || '')
    if (!id || seen.has(id) || (kind !== 'group' && hidden.has(id))) return []
    seen.add(id)
    const name = String(kind === 'group' ? value.groupName || value.group_name || '未命名群聊' : value.remark || value.nickname || value.username || 'LINKX 用户')
    return [{
      id, kind, name,
      avatar: String(value.faceURL || value.avatar || ''),
      subtitle: kind === 'group'
        ? (Number.isFinite(Number(value.memberCount)) ? `${Math.max(0, Number(value.memberCount))} 位成员` : '群聊')
        : String(value.remark && value.nickname ? value.nickname : value.signature || (kind === 'black' ? '已加入黑名单' : 'LINKX 联系人')),
      raw: value,
    }]
  }).sort((a, b) => a.name.localeCompare(b.name, 'zh-CN', { sensitivity: 'base' }))
}

export function filterContacts(contacts, keyword) {
  const query = String(keyword || '').trim().toLocaleLowerCase()
  if (!query) return contacts
  return contacts.filter((contact) => [contact.name, contact.raw?.nickname, contact.raw?.remark, contact.raw?.registration_no_masked]
    .some((value) => String(value || '').toLocaleLowerCase().includes(query)))
}

export function contactErrorMessage(error, fallback = '操作未完成，请稍后重试') {
  const access = accessErrorMessage(error)
  if (access) return access
  const code = String(error?.code ?? error?.errCode ?? error?.statusCode ?? '')
  const source = `${code} ${error?.errMsg || error?.message || ''}`
  if (code === 'STALE_OWNER') return '登录状态已变更，请重新打开通讯录'
  if (code === 'SESSION_NOT_READY') return '通讯录正在连接，请稍后重试'
  if (code === 'NOT_FRIEND') return '好友关系已变更，请刷新通讯录'
  if (code === 'BLOCKED') return '请先移出黑名单，再进行此操作'
  if (code === 'NOT_MEMBER') return '你已不在这个群聊中'
  if (code === 'JOIN_CLOSED') return '这个群聊已关闭主动申请'
  if (code === 'INVALID_INVITE') return '请输入 6 位群邀请码'
  if (code === 'INVALID_NAME') return '请输入 1 至 30 个字的群聊名称'
  if (code === 'INVALID_MEMBERS') return '请从当前好友中选择至少一位群成员'
  if (code === 'INVALID_REMARK') return '备注不能超过 32 个字'
  if (code === 'INVALID_SEARCH') return '请输入完整 LINKX 号或账号'
  if (code === 'PROTECTED_CONTACT') return '这个联系人不支持此操作'
  if (code === 'GROUP_PROFILE_HIDDEN') return '该成员已关闭群内资料入口，请使用完整 LINKX 号精确搜索'
  if (code === 'GROUP_ADD_CLOSED') return '群内添加入口已关闭，请使用完整 LINKX 号精确搜索'
  if (code === 'LIST_CHANGED') return '通讯录在加载时发生变化，已保留原列表，请刷新重试'
  if (code === 'LIST_PAGINATION_UNAVAILABLE') return '当前连接无法加载完整通讯录，请重新连接后重试；未将部分名单当作完整列表'
  if (code === '1506' || /TokenKickedError/i.test(source)) return '聊天连接已失效，请重新登录'
  if (['1501', '1502', '1507'].includes(code) || /401|token.*expir|token.*invalid|not.*login/i.test(source)) return '登录状态已过期，请重新登录'
  if (/1002|permission|forbidden/i.test(source)) return '当前没有操作权限，请刷新后重试'
  if (/timeout|network|offline|connection|socket/i.test(source)) return '网络连接不稳定，请稍后重试'
  return fallback
}

export function createContactRequestScope(getOwner) {
  let generation = 0
  let disposed = false
  return {
    capture() {
      const owner = String(getOwner() || '')
      const current = generation
      return () => !disposed && Boolean(owner) && owner === String(getOwner() || '') && current === generation
    },
    invalidate() { generation += 1 },
    dispose() { disposed = true; generation += 1 },
  }
}

export function createDesktopContactsService({ sdk, userApi, groupApi, getOwner, getMembership, hiddenIDs = () => [], isProtected = () => false, isReady = () => true, getContext = () => '' }) {
  function operation() {
    const owner = String(getOwner() || '')
    const context = getContext()
    const assertCurrent = () => {
      if (!owner || owner !== String(getOwner() || '') || context !== getContext()) throw failure('STALE_OWNER')
      if (sdk.getLoginUserIDSync && String(sdk.getLoginUserIDSync() || '') !== owner) throw failure('STALE_OWNER')
      if (!isReady()) throw failure('SESSION_NOT_READY')
    }
    assertCurrent()
    const request = async (call) => {
      assertCurrent()
      const result = await call()
      assertCurrent()
      // SDK errors can be resolved envelopes rather than rejected Promises.
      contactData(result)
      return result
    }
    return { owner, request, assertCurrent }
  }
  async function relation(id, op) {
    const [checks, blacklist] = await Promise.all([
      op.request(() => sdk.checkFriend([id])),
      readAllDesktopContacts(sdk, 'black', op.request),
    ])
    const check = arrayData(checks).find((entry) => !entry.userID || String(entry.userID) === id)
    if (!check || ![0, 1].includes(Number(check.result))) throw failure('INVALID_RESPONSE')
    return {
      isFriend: Number(check.result) === 1,
      isBlocked: normalizeContacts(blacklist, 'black').some((entry) => entry.id === id),
    }
  }
  function assertEditable(id, owner) {
    if (!id || id === owner || isProtected(id)) throw failure('PROTECTED_CONTACT')
  }
  async function assertFriend(id, op) {
    const state = await relation(id, op)
    if (state.isBlocked) throw failure('BLOCKED')
    if (!state.isFriend) throw failure('NOT_FRIEND')
    return state
  }
  async function membership(id, op) {
    // A cached SDK group list may still include a group after leaving it.
    // Reuse the established authenticated full-membership endpoint.
    if (typeof getMembership !== 'function') throw failure('INVALID_RESPONSE')
    const joined = await op.request(() => getMembership(id, op.owner))
    if (typeof joined !== 'boolean') throw failure('INVALID_RESPONSE')
    return joined
  }

  return {
    async list(kind) {
      const op = operation()
      return normalizeContacts(await readAllDesktopContacts(sdk, kind, op.request), kind, hiddenIDs())
    },
    async detail(contact) {
      const op = operation()
      if (contact.kind === 'group') {
        const [joined, response] = await Promise.all([
          membership(contact.id, op),
          op.request(() => sdk.getSpecifiedGroupsInfo([contact.id])),
        ])
        if (!joined) throw failure('NOT_MEMBER')
        const found = normalizeContacts(response, 'group').find((item) => item.id === contact.id)
        if (!found) throw failure('INVALID_RESPONSE')
        if (Number(found.raw.status) === 2) throw failure('NOT_MEMBER')
        return { ...found, isMember: true }
      }
      const [profile, state] = await Promise.all([
        op.request(() => userApi.getUserInfo(contact.id, contact.sourceGroupID)),
        contact.id === op.owner ? Promise.resolve({ isFriend: false, isBlocked: false }) : relation(contact.id, op),
      ])
      const data = contactData(profile)
      if (!data || typeof data !== 'object' || Array.isArray(data)) throw failure('INVALID_RESPONSE')
      if (contact.sourceGroupID && Number(data.group_profile_visible) !== 1) throw failure('GROUP_PROFILE_HIDDEN')
      return { ...contact, name: contact.raw?.remark || data.nickname || contact.name, profile: data, ...state, canAdd: !contact.sourceGroupID || Number(data.can_add_from_group) === 1, isSelf: contact.id === op.owner, isProtected: isProtected(contact.id) }
    },
    async conversation(contact) {
      const op = operation()
      if (contact.kind === 'group') {
        if (!await membership(contact.id, op)) throw failure('NOT_MEMBER')
      } else {
        await assertFriend(contact.id, op)
      }
      const result = contactData(await op.request(() => sdk.getOneConversation({ sourceID: contact.id, sessionType: contact.kind === 'group' ? 3 : 1 })))
      if (!result?.conversationID) throw failure('INVALID_RESPONSE')
      return result
    },
    async remark(contact, value) {
      const op = operation()
      assertEditable(contact.id, op.owner)
      const remark = String(value || '').trim()
      if (remark.length > 32) throw failure('INVALID_REMARK')
      await assertFriend(contact.id, op)
      await op.request(() => userApi.updateFriendRemark(contact.id, remark))
      return remark
    },
    async remove(contact) {
      const op = operation()
      assertEditable(contact.id, op.owner)
      await assertFriend(contact.id, op)
      await op.request(() => sdk.deleteFriend(contact.id))
    },
    async block(contact, blocked) {
      const op = operation()
      assertEditable(contact.id, op.owner)
      if (blocked) await op.request(() => sdk.addBlack({ toUserID: contact.id }))
      else await op.request(() => sdk.removeBlack(contact.id))
    },
    async search(keyword) {
      const op = operation()
      const query = String(keyword || '').trim()
      if (!query || query.length > 64) throw failure('INVALID_SEARCH')
      return normalizeContacts(await op.request(() => userApi.searchUser(query)), 'friend', hiddenIDs()).filter((item) => item.id !== op.owner)
    },
    async add(contact, message) {
      const op = operation()
      assertEditable(contact.id, op.owner)
      if (contact.sourceGroupID) {
        const profile = contactData(await op.request(() => userApi.getUserInfo(contact.id, contact.sourceGroupID)))
        if (Number(profile?.group_profile_visible) !== 1 || Number(profile?.can_add_from_group) !== 1) throw failure('GROUP_ADD_CLOSED')
      }
      const state = await relation(contact.id, op)
      if (state.isBlocked) throw failure('BLOCKED')
      if (state.isFriend) return 'friend'
      const pending = arrayData(await op.request(() => sdk.getFriendApplicationListAsApplicant()))
        .some((item) => item.toUserID === contact.id && Number(item.handleResult) === 0)
      if (pending) return 'pending'
      await op.request(() => sdk.addFriend({ toUserID: contact.id, reqMsg: String(message || '请求添加你为好友').trim().slice(0, 128) }))
      return 'sent'
    },
    async resolveInvite(value) {
      const op = operation()
      const code = String(value || '').trim().toUpperCase()
      if (!/^[A-Z0-9]{6}$/.test(code)) throw failure('INVALID_INVITE')
      const group = contactData(await op.request(() => groupApi.resolveGroupInviteCode(code)))
      if (!group?.group_id || ![0, 1, 2].includes(Number(group.join_approval))) throw failure('INVALID_RESPONSE')
      return { ...group, inviteCode: code }
    },
    async join(invitation) {
      const op = operation()
      const fresh = contactData(await op.request(() => groupApi.resolveGroupInviteCode(invitation.inviteCode)))
      if (!fresh?.group_id || fresh.group_id !== invitation.group_id || ![0, 1, 2].includes(Number(fresh.join_approval))) throw failure('INVALID_RESPONSE')
      if (Number(fresh.join_approval) === 2) throw failure('JOIN_CLOSED')
      if (await membership(fresh.group_id, op)) return 'joined'
      await op.request(() => sdk.joinGroup({ groupID: fresh.group_id, reqMsg: '申请加入群聊', joinSource: 4 }))
      return Number(fresh.join_approval) === 1 ? 'pending' : 'joined'
    },
    async create(name, selectedIDs) {
      const op = operation()
      const title = String(name || '').trim()
      if (!title || title.length > 30) throw failure('INVALID_NAME')
      const selected = [...new Set(selectedIDs.map(String))]
      const [friends, blacks] = await Promise.all([
        readAllDesktopContacts(sdk, 'friend', op.request), readAllDesktopContacts(sdk, 'black', op.request),
      ])
      const blocked = new Set(normalizeContacts(blacks, 'black').map((item) => item.id))
      const allowed = new Set(normalizeContacts(friends, 'friend', hiddenIDs()).filter((item) => item.id !== op.owner && !blocked.has(item.id)).map((item) => item.id))
      if (!selected.length || selected.some((id) => !allowed.has(id))) throw failure('INVALID_MEMBERS')
      return contactData(await op.request(() => groupApi.createGroup({ name: title, member_ids: selected })))
    },
  }
}
