import { contactData, contactErrorMessage, readAllDesktopContacts } from './desktopContacts.js'

export class ContactManagementError extends Error {
  constructor(message, stale = false) { super(message); this.userMessage = message; this.stale = stale }
}
const fail = (message, stale = false) => { throw new ContactManagementError(message, stale) }
export const managementError = (error) => error?.userMessage || contactErrorMessage(error)
const idOf = (row) => String(row?.im_user_id || row?.userID || row?.friendUserID || '')
function rows(value) { const data = contactData(value); if (!Array.isArray(data)) fail('数据暂时无法读取，请刷新重试'); return data.filter((item) => item && typeof item === 'object') }
// Unlike contactData, preserve a business pagination object's own data field.
function pageData(response) {
  if (response?.code !== undefined && Number(response.code) !== 0) throw response
  if (response?.errCode !== undefined && Number(response.errCode) !== 0) throw response
  const data = response?.code !== undefined || response?.errCode !== undefined ? response.data : response
  if (!data || !Array.isArray(data.data) || ![0, 1].includes(Number(data.member_friend_add_disabled))) fail('群成员资料暂时无法读取，请刷新重试')
  return data
}
export function managementMember(row, restricted) {
  const role = ({ 1: 100, 2: 60, 3: 20 })[Number(row.role)]
  if (!idOf(row) || !role) fail('群成员资料暂时无法读取，请刷新重试')
  return { id: idOf(row), name: String(row.group_nickname || (restricted ? row.masked_name : row.display_name) || '群成员'), avatar: String(row.avatar || ''), role,
    muted: Number(row.mute_until || 0) > Math.floor(Date.now() / 1000),
    canProfile: !restricted && Number(row.allows_group_profile_entry) === 1, nickname: String(row.group_nickname || ''), raw: row }
}
export function applicationKey(item, kind) {
  return kind === 'group' ? `${item.groupID}|${item.userID}|${item.reqTime || item.createTime || 0}` : `${item.fromUserID}|${item.toUserID}|${item.createTime || 0}`
}

/** Existing contracts only. Calls remain under the shared request/auth client. */
export function createManagementBusiness({ get, post, upload }) {
  const options = { silent: true }
  return {
    detail: (groupID) => get('/front/api/group/detail', { group_id: groupID }, options),
    members: (groupID, page = 1) => get('/front/api/group/members', { group_id: groupID, page, page_size: 100 }, options),
    inviteCode: (groupID) => get('/front/api/group/invite_code', { group_id: groupID }, options),
    profile: (userID, groupID) => get('/front/api/user/info', { user_id: userID, ...(groupID ? { group_id: groupID } : {}) }, options),
    avatar: (groupID, file) => { if (!upload) fail('图片上传暂不可用，请重新打开'); return upload('/front/api/group/upload_avatar', file, { group_id: groupID }) },
    searchInvite: (groupID, keyword) => get('/front/api/user/searchByGroup', { keyword, groupId: groupID }, options),
    action: (groupID, action, values) => {
      const routes = { name: 'update_name', nickname: 'set_nickname', announcement: 'announcement', join: 'set_join_approval', discovery: 'set_member_friend_add', allMute: 'set_all_mute', admin: 'set_admin', transfer: 'transfer_owner', mute: 'set_member_mute', remove: 'remove_member', invite: 'add_member', dissolve: 'dissolve', reconcile: 'reconcile_approved_member' }
      if (!routes[action]) fail('此操作暂不可用')
      return post(`/front/api/group/${routes[action]}`, { group_id: groupID, ...values }, options)
    },
    setting: (conversation, key, value) => post(`/front/api/chat/${key === 'pin' ? 'set_pinned' : 'set_mute'}`, { chat_id: conversation.conversationID, chat_type: Number(conversation.conversationType) === 1 ? 1 : 2, [key === 'pin' ? 'is_pinned' : 'is_muted']: value ? 1 : 0 }, options),
  }
}

export function createContactManagement({ sdk, api, getOwner, getContext = () => '', current = () => true, getMembership, hiddenIDs = () => [] }) {
  let disposed = false; let writing = false
  const sdkCall = (name, params) => {
    const target = typeof sdk[name] === 'function' ? sdk : sdk.IMSDK
    if (typeof target?.[name] !== 'function') fail('连接尚未就绪，请重试')
    return target[name](params)
  }
  function operation() {
    const owner = String(getOwner() || ''); const context = getContext()
    const check = () => {
      if (disposed || !owner || owner !== String(getOwner() || '') || !current() || context !== getContext()) fail('页面状态已变更，请重新打开', true)
      if (sdk.getLoginUserIDSync && String(sdk.getLoginUserIDSync() || '') !== owner) fail('账号连接已变更，请重新打开', true)
      if (sdk.isIMSessionReady && !sdk.isIMSessionReady()) fail('正在连接，请稍后重试')
    }
    check()
    return { owner, check, async read(call) { check(); const value = await call(); check(); return value }, async request(call) { return contactData(await this.read(call)) } }
  }
  async function exclusive(callback) {
    if (writing) fail('正在处理上一项操作，请稍候')
    writing = true
    try { return await callback(operation()) } finally { writing = false }
  }
  async function membership(groupID, op) {
    if (!groupID || typeof getMembership !== 'function' || await op.read(() => getMembership(groupID, op.owner)) !== true) fail('你已不在这个群聊中')
  }
  async function memberPage(groupID, page, op) {
    const data = pageData(await op.read(() => api.members(groupID, page)))
    const restricted = Number(data.member_friend_add_disabled) === 1
    const result = data.data.map((row) => managementMember(row, restricted))
    if (new Set(result.map((item) => item.id)).size !== result.length || Number(data.current_page) !== page || !Number.isFinite(Number(data.last_page))) fail('成员列表已变化，请刷新后重试')
    return { items: result, page, lastPage: Number(data.last_page), total: Number(data.total || 0), restricted }
  }
  async function findMembers(groupID, ids, op) {
    const remaining = new Set(ids); const found = new Map(); const seen = new Set()
    for (let page = 1; remaining.size; page += 1) {
      const data = await memberPage(groupID, page, op)
      for (const member of data.items) {
        if (seen.has(member.id)) fail('成员列表已变化，请刷新后重试')
        seen.add(member.id)
        if (remaining.has(member.id)) { found.set(member.id, member); remaining.delete(member.id) }
      }
      if (page >= data.lastPage) break
      if (!data.items.length) fail('成员列表已变化，请刷新后重试')
    }
    return found
  }
  async function role(groupID, op, target = '') {
    await membership(groupID, op)
    const members = await findMembers(groupID, [...new Set([op.owner, target].filter(Boolean))], op)
    const self = members.get(op.owner)
    if (!self) fail('群身份同步中，请刷新后重试')
    if (target && !members.get(target)) fail('该成员已不在群内，请刷新列表')
    return { self, target: members.get(target) }
  }
  async function freshConversation(target, op) {
    const groupID = String(target.groupID || '')
    const userID = String(target.userID || '')
    if (!groupID && !userID) fail('会话信息已失效，请重新打开')
    const conversation = await op.request(() => sdkCall('getOneConversation', { sourceID: groupID || userID, sessionType: groupID ? 3 : 1 }))
    if (!conversation?.conversationID || (target.conversationID && conversation.conversationID !== target.conversationID) || (groupID ? conversation.groupID !== groupID : conversation.userID !== userID)) fail('会话信息已变化，请重新打开')
    return conversation
  }
  async function applications(kind, direction, offset, op) {
    if (!['friend', 'group'].includes(kind) || !['received', 'sent'].includes(direction)) fail('申请类型无效')
    const name = `get${kind === 'friend' ? 'Friend' : 'Group'}ApplicationListAs${direction === 'received' ? 'Recipient' : 'Applicant'}`
    const target = sdk.IMSDK && typeof sdk.IMSDK[name] === 'function' ? sdk.IMSDK : sdk
    const items = rows(await op.read(() => target[name]({ offset, count: 100 })))
    return { items: items.filter((row) => kind === 'group' || !hiddenIDs().includes(direction === 'received' ? row.fromUserID : row.toUserID)), next: offset + items.length, more: items.length === 100 }
  }
  return {
    dispose() { disposed = true },
    async group(groupID) {
      const op = operation(); const context = await role(groupID, op)
      const [business, groups, page] = await Promise.all([op.request(() => api.detail(groupID)), op.read(() => sdkCall('getSpecifiedGroupsInfo', [groupID])).then(rows), memberPage(groupID, 1, op)])
      const group = groups.find((row) => String(row.groupID) === groupID)
      if (!group || Number(group.status) === 2 || !business || typeof business !== 'object') fail('群聊不可用，请刷新列表')
      return { groupID, name: String(business.name || group.groupName || '群聊'), announcement: String(group.notification || business.announcement || ''), avatar: String(business.avatar || group.faceURL || ''), role: context.self.role, nickname: context.self.nickname, muted: Number(group.status) === 3, joinMode: Number(business.join_approval ?? ({ 2: 0, 1: 1, 0: 2 })[Number(group.needVerification)]), restricted: page.restricted, page }
    },
    async members(groupID, page) { const op = operation(); await membership(groupID, op); return memberPage(groupID, page, op) },
    async inviteCode(groupID) { const op = operation(); await membership(groupID, op); const data = await op.request(() => api.inviteCode(groupID)); const code = String(data?.invite_code || ''); if (!/^[A-Z0-9]{6}$/i.test(code)) fail('邀请码暂不可用，请重试'); return code },
    async avatar(groupID, file) {
      return exclusive(async (op) => {
        if (!file || !['image/jpeg', 'image/png', 'image/gif', 'image/webp'].includes(file.type) || !Number.isFinite(file.size) || file.size <= 0 || file.size > 5 * 1024 * 1024) fail('请选择不超过 5 MB 的 JPG、PNG、GIF 或 WebP 图片')
        const { self } = await role(groupID, op); if (self.role < 60) fail('只有群主或管理员可以修改群头像')
        const data = await op.request(() => api.avatar(groupID, file))
        if (!data?.avatar || !/^(https?:\/\/|\/(?!\/))/i.test(data.avatar) || (data.group_id && data.group_id !== groupID)) fail('上传结果暂无法确认，请刷新查看群头像')
        return { kind: 'group', groupID, avatar: data.avatar }
      })
    },
    async inviteCandidates(groupID, keyword = '') {
      const op = operation(); await membership(groupID, op)
      const query = keyword.trim().toLocaleLowerCase()
      const friends = (await readAllDesktopContacts(sdk, 'friend', (call) => op.read(call))).map((row) => row.friendInfo || row)
      const local = query ? friends.filter((row) => [row.remark, row.nickname].some((value) => String(value || '').toLocaleLowerCase().includes(query))) : friends
      const data = keyword.trim() ? [...local, ...rows(await op.read(() => api.searchInvite(groupID, keyword.trim())))] : local
      const blacks = new Set((await readAllDesktopContacts(sdk, 'black', (call) => op.read(call))).map((row) => idOf(row.blackInfo || row))); const hidden = new Set(hiddenIDs())
      return [...new Map(data.flatMap((raw) => { const row = raw.friendInfo || raw; const id = idOf(row) || String(row.user_id || ''); return !id || id === op.owner || blacks.has(id) || hidden.has(id) ? [] : [[id, { id, name: String(row.remark || row.nickname || row.username || 'LINKX 用户'), avatar: String(row.faceURL || row.avatar || '') }]] })).values()]
    },
    async groupAction(groupID, action, value, targetID = '') {
      return exclusive(async (op) => {
        const { self, target } = await role(groupID, op, targetID)
        if (['admin', 'transfer', 'dissolve'].includes(action) && self.role !== 100) fail('仅群主可以执行此操作，请刷新权限')
        if (['name', 'announcement', 'join', 'discovery', 'allMute', 'mute', 'remove'].includes(action) && self.role < 60) fail('管理权限已变更，请刷新后重试')
        if (['mute', 'remove', 'admin'].includes(action) && (!target || target.id === op.owner || target.role >= self.role)) fail('不能对该成员执行此管理操作')
        if (action === 'transfer' && (!target || target.id === op.owner)) fail('请选择另一位群成员')
        if (action === 'quit') {
          if (self.role === 100) fail('请先转让群主，再退出群聊')
          await op.request(() => sdkCall('quitGroup', groupID)); return { kind: 'left', groupID }
        }
        let values
        if (['name', 'nickname', 'announcement'].includes(action)) {
          const text = String(value || '').trim(); const max = { name: 64, nickname: 32, announcement: 2000 }[action]
          if (text.length > max || (action === 'name' && !text)) fail(`请填写${action === 'name' ? '1 至 ' : '不超过 '}${max} 个字`)
          values = { [{ name: 'name', nickname: 'nickname', announcement: 'announcement' }[action]]: text }
        } else if (action === 'join') { if (![0, 1, 2].includes(Number(value))) fail('请选择有效的进群方式'); values = { join_mode: Number(value) } }
        else if (action === 'discovery') values = { allow: value === true ? 0 : 1 }
        else if (action === 'allMute') values = { is_muted: value === true }
        else if (action === 'admin') values = { user_id: targetID, is_admin: value === true ? 1 : 0 }
        else if (action === 'mute') { if (![0, 600, 3600, 86400].includes(Number(value))) fail('请选择禁言时长'); values = { user_id: targetID, is_muted: Number(value) > 0, muted_seconds: Number(value) } }
        else if (['transfer', 'remove'].includes(action)) values = { user_id: targetID }
        else if (action === 'dissolve') values = {}
        else fail('此操作暂不可用')
        await op.request(() => api.action(groupID, action, values))
        return { kind: action === 'dissolve' ? 'dismissed' : 'group', groupID }
      })
    },
    async invite(groupID, candidates) {
      return exclusive(async (op) => {
        if (!Array.isArray(candidates) || !candidates.length || candidates.length > 50) fail('请选择 1 至 50 位成员')
        const results = []
        for (const candidate of [...new Map(candidates.map((item) => [item.id, item])).values()]) {
          await role(groupID, op)
          if (!candidate.id || candidate.id === op.owner || hiddenIDs().includes(candidate.id)) fail('所选成员不可邀请')
          try { await op.request(() => api.action(groupID, 'invite', { user_id: candidate.id })); results.push({ id: candidate.id, name: candidate.name, ok: true }) }
          catch (error) { op.check(); results.push({ id: candidate.id, name: candidate.name, ok: false, error: managementError(error) }) }
        }
        return results
      })
    },
    async profile(userID, groupID = '') {
      const op = operation(); if (groupID) await membership(groupID, op)
      const profile = await op.request(() => api.profile(userID, groupID))
      if (!profile || typeof profile !== 'object' || (groupID && Number(profile.group_profile_visible) !== 1)) fail('该成员已关闭群内资料入口，请使用完整 LINKX 号精确搜索')
      return profile
    },
    async applications(kind, direction, offset = 0) { return applications(kind, direction, offset, operation()) },
    async handleApplication(kind, application, accept) {
      return exclusive(async (op) => {
        if (kind === 'group') { const context = await role(application.groupID, op); if (context.self.role < 60) fail('管理权限已变更，无法处理申请') }
        const key = applicationKey(application, kind); let fresh; let offset = 0; const visited = new Set()
        do {
          const page = await applications(kind, 'received', offset, op)
          for (const item of page.items) { const identity = applicationKey(item, kind); if (visited.has(identity)) fail('申请列表已变化，请刷新重试'); visited.add(identity); if (identity === key) fresh = item }
          if (fresh || !page.more) break
          offset = page.next
        } while (true)
        if (!fresh || Number(fresh.handleResult) !== 0) fail('这条申请已被处理，请刷新列表')
        if (kind === 'friend' && String(fresh.toUserID) !== op.owner) fail('申请不属于当前账号')
        const params = kind === 'friend' ? { toUserID: fresh.fromUserID, handleMsg: accept ? '已同意' : '已拒绝' } : { groupID: fresh.groupID, fromUserID: fresh.userID, handleMsg: accept ? '已同意' : '已拒绝' }
        const name = `${accept ? 'accept' : 'refuse'}${kind === 'friend' ? 'Friend' : 'Group'}Application`
        await op.request(() => sdkCall(name, params))
        let syncPending = false
        if (kind === 'group' && accept) {
          try { const result = await op.request(() => api.action(fresh.groupID, 'reconcile', { user_id: fresh.userID })); syncPending = result?.joined !== true }
          catch { op.check(); syncPending = true }
        }
        return { handleResult: accept ? 1 : -1, syncPending }
      })
    },
    async conversation(target) { return freshConversation(target, operation()) },
    async conversationAction(target, action, value) {
      return exclusive(async (op) => {
        const conversation = await freshConversation(target, op)
        const conversationID = conversation.conversationID
        if (action === 'clear' || action === 'remove') {
          const result = await op.request(() => sdkCall(action === 'clear' ? 'clearConversationAndDeleteAllMsg' : 'deleteConversationAndDeleteAllMsg', conversationID))
          if (action === 'clear' && (!Number.isSafeInteger(result?.minSeq) || result.minSeq <= 0 || result.conversationID !== conversationID)) throw new Error('清理结果暂时无法确认，请重试')
          return { kind: action, conversationID, ...(action === 'clear' ? { minSeq: result.minSeq, clearedMessageIDs: result.clearedMessageIDs || [] } : {}) }
        }
        if (!['pin', 'mute'].includes(action)) fail('此操作暂不可用')
        const key = action === 'pin' ? 'isPinned' : 'recvMsgOpt'; const next = action === 'pin' ? Boolean(value) : value ? 2 : 0
        await op.request(() => sdkCall('setConversation', { conversationID, [key]: next }))
        try { await op.request(() => api.setting(conversation, action, Boolean(value))) }
        catch (error) {
          op.check()
          try { await op.request(() => sdkCall('setConversation', { conversationID, [key]: conversation[key] ?? (action === 'pin' ? false : 0) })) }
          catch { op.check(); fail('设置同步未完成，请刷新确认当前状态，不要重复提交') }
          throw error
        }
        return { kind: 'conversation', conversationID, patch: { [key]: next } }
      })
    },
  }
}
