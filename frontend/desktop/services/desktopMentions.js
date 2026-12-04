// Keep the existing OpenIM @ protocol. This adapter prepares messages only;
// delivery/retry ownership remains with the desktop chat session.
export const MENTION_PAGE_SIZE = 80
export const MAX_MENTIONS = 10

export class DesktopMentionError extends Error {
  constructor(message, stale = false) { super(message); this.userMessage = message; this.stale = stale }
}
export function mentionErrorMessage(error, fallback = '群成员暂时无法加载，请重试') {
  return error instanceof DesktopMentionError ? error.userMessage : fallback
}

function dataOf(response) {
  let value = response
  for (let depth = 0; depth < 8; depth++) {
    if (typeof value === 'string') {
      const text = value.trim()
      if (!/^[\[{"]/.test(text)) return value
      try { value = JSON.parse(text) } catch { throw new DesktopMentionError('消息服务返回异常，请重试') }
    }
    if (value && typeof value === 'object' && !Array.isArray(value)) {
      if ((value.errCode != null && Number(value.errCode) !== 0) || (value.code != null && ![0, 200].includes(Number(value.code)))) throw new DesktopMentionError('消息服务未完成操作，请重试')
      if (Object.hasOwn(value, 'data')) { value = value.data; continue }
    }
    return value
  }
  throw new DesktopMentionError('消息服务返回异常，请重试')
}
function listOf(response) {
  const list = dataOf(response)
  if (!Array.isArray(list) || list.some(row => !row || typeof row !== 'object' || Array.isArray(row))) throw new DesktopMentionError('群成员信息不完整，请重试')
  return list
}
export function normalizeMention(value) {
  const userID = String(value?.userID || value?.atUserID || '').trim()
  if (!userID) return null
  const isAll = value.isAll === true
  const nickname = isAll ? '所有人' : String(value.nickname || value.groupNickname || '群成员').replace(/[\r\n\t]/g, ' ').trim().slice(0, 120) || '群成员'
  return { userID, nickname, isAll }
}
export function mergeMentionSelection(selected, picked) {
  const next = normalizeMention(picked)
  if (!next) return (selected || []).map(normalizeMention).filter(Boolean)
  if (next.isAll) return [next]
  const members = (selected || []).map(normalizeMention).filter(row => row && !row.isAll && row.userID !== next.userID)
  if (members.length >= MAX_MENTIONS) throw new DesktopMentionError('每条消息最多提醒 10 位成员，也可以选择所有人')
  return [...members, next]
}
export function activeTextMentions(text, selected = []) {
  const unique = new Map()
  for (const item of selected) {
    const member = normalizeMention(item)
    if (!member) continue
    const name = member.nickname.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
    const token = new RegExp(`(?:^|[\\s(（［\\[【,，。！？!?;；:：])@${name}(?=$|[\\s)）］\\]】,，。！？!?;；:：])`, 'u')
    if (token.test(String(text || ''))) unique.set(member.userID, member)
  }
  return [...unique.values()]
}
export function filterMentionMembers(members, query) {
  const keyword = String(query || '').trim().toLocaleLowerCase()
  return keyword ? members.filter(row => row.nickname.toLocaleLowerCase().includes(keyword)) : members
}

export function createDesktopMentions({ sdk, getOwner, getContext = () => '', current = () => true, getMembership, now = Date.now }) {
  let disposed = false, generation = 0
  const loaded = new Map()
  function begin(groupID) {
    const owner = String(getOwner?.() || ''), context = getContext(), epoch = generation
    if (!String(groupID || '').trim()) throw new DesktopMentionError('请先打开群聊')
    const check = () => {
      if (disposed || epoch !== generation || !current() || context !== getContext() || !owner || String(getOwner?.() || '') !== owner) throw new DesktopMentionError('会话已改变，请重新选择提醒对象', true)
      if (String(sdk.getLoginUserIDSync?.() || '') !== owner || sdk.isIMSessionReady?.() !== true) throw new DesktopMentionError('消息服务正在连接，请稍后重试')
    }
    const call = async operation => { check(); const result = await operation(); check(); return result }
    check()
    return { owner, context, check, call, key: JSON.stringify([owner, context, groupID]) }
  }
  function method(name) {
    const receiver = typeof sdk[name] === 'function' ? sdk : sdk.IMSDK
    if (typeof receiver?.[name] !== 'function') throw new DesktopMentionError('当前版本暂不支持此功能，请更新后重试')
    return receiver[name].bind(receiver)
  }
  async function access(groupID, gate) {
    if (typeof getMembership !== 'function') throw new DesktopMentionError('暂时无法确认群聊状态，请重试')
    const joined = await gate.call(() => getMembership(groupID, gate.owner))
    if (joined !== true) throw new DesktopMentionError(joined === false ? '无法在已退出群聊中发送消息' : '暂时无法确认群聊状态，请重试')
    const groups = listOf(await gate.call(() => method('getSpecifiedGroupsInfo')([groupID])))
    const group = groups.find(row => String(row.groupID) === String(groupID))
    if (!group) throw new DesktopMentionError('群聊信息暂不可用，请重试')
    if (Number(group.status) === 2) throw new DesktopMentionError('群聊已解散，无法发送消息')
    const members = listOf(await gate.call(() => method('getSpecifiedGroupMembersInfo')({ groupID, userIDList: [gate.owner] })))
    const self = members.find(row => String(row.userID) === gate.owner && (!row.groupID || String(row.groupID) === String(groupID)))
    if (!self) throw new DesktopMentionError('暂时无法确认群聊状态，请重试')
    if (Number(group.status) === 3 && Number(self.roleLevel || 0) < 60) throw new DesktopMentionError('群聊已开启全员禁言')
    if (Number(self.muteEndTime || 0) > now() / 1000) throw new DesktopMentionError('你已被禁言，暂时无法发送消息')
    // Product policy explicitly allows every normal member to @所有人.
    // A member's admin/owner role does not otherwise restrict mentions.
    gate.check()
  }
  async function allMember(gate) {
    const userID = dataOf(await gate.call(() => method('getAtAllTag')()))
    if (typeof userID !== 'string' || !userID.trim()) throw new DesktopMentionError('暂时无法使用提醒所有人，请重试')
    return { userID: userID.trim(), nickname: '所有人', isAll: true }
  }
  function normalizePage(list, groupID, owner) {
    const members = new Map()
    for (const row of list) {
      if (row.groupID && String(row.groupID) !== String(groupID)) throw new DesktopMentionError('群成员信息已改变，请重新加载')
      const member = normalizeMention(row)
      if (!member) throw new DesktopMentionError('群成员信息不完整，请重试')
      if (member.userID !== owner) members.set(member.userID, { ...member, isAll: false, faceURL: String(row.faceURL || '') })
    }
    return [...members.values()]
  }
  async function rosterPage(groupID, offset, gate) {
    const list = listOf(await gate.call(() => method('getGroupMemberList')({ groupID, filter: 0, offset, count: MENTION_PAGE_SIZE })))
    return { members: normalizePage(list, groupID, gate.owner), nextOffset: offset + list.length, hasMore: list.length >= MENTION_PAGE_SIZE }
  }
  async function loadPage({ groupID, offset = 0 }) {
    if (!Number.isInteger(offset) || offset < 0) throw new DesktopMentionError('成员分页无效，请重新加载')
    const gate = begin(groupID)
    await access(groupID, gate)
    const result = await rosterPage(groupID, offset, gate)
    let all = null
    if (offset === 0) {
      try { all = await allMember(gate) } catch { gate.check() }
    }
    gate.check()
    const known = offset === 0 ? new Map() : loaded.get(gate.key) || new Map()
    result.members.forEach(member => known.set(member.userID, member))
    loaded.set(gate.key, known)
    return { ...result, all }
  }
  async function resolvePick({ groupID, member }) {
    const gate = begin(groupID), normalized = normalizeMention(member)
    if (!normalized) throw new DesktopMentionError('请选择有效的群成员')
    await access(groupID, gate)
    if (normalized.isAll) return allMember(gate)
    const known = loaded.get(gate.key)?.get(normalized.userID)
    if (!known) throw new DesktopMentionError('群成员信息已改变，请重新选择')
    gate.check()
    return normalizeMention(known)
  }
  async function createMessage({ groupID, text, mentions = [], quote = null }) {
    const gate = begin(groupID)
    const content = String(text || '').trim()
    if (!content) throw new DesktopMentionError('请先输入消息内容')
    if (mentions.some(item => !normalizeMention(item))) throw new DesktopMentionError('提醒对象无效，请重新选择')
    const selected = activeTextMentions(content, mentions)
    if (selected.some(row => row.isAll) && selected.length !== 1) throw new DesktopMentionError('提醒所有人与单个成员不能同时选择')
    if (selected.length > MAX_MENTIONS) throw new DesktopMentionError('每条消息最多提醒 10 位成员，也可以选择所有人')
    await access(groupID, gate)
    let recipients = selected
    if (selected[0]?.isAll) recipients = [await allMember(gate)]
    else if (selected.length) {
      // getSpecifiedGroupMembersInfo/getUsersInGroup may return cached members.
      // The existing H5 paginated roster actually fetches the server each time.
      const remaining = new Set(selected.map(row => row.userID)), seen = new Set()
      let offset = 0
      for (;;) {
        const page = await rosterPage(groupID, offset, gate)
        let progress = 0
        for (const member of page.members) {
          if (!seen.has(member.userID)) { seen.add(member.userID); progress++ }
          remaining.delete(member.userID)
        }
        if (!remaining.size) break
        if (!page.hasMore) throw new DesktopMentionError('部分提醒对象已不在群内，请重新选择')
        if (!progress) throw new DesktopMentionError('群成员列表暂时无法继续加载，请重试')
        offset = page.nextOffset
      }
    }
    gate.check()
    // The current SDK may rewrite a quoted-message object while constructing
    // an @ message. Never pass the original history/store object by reference.
    let quoted = null
    if (quote) {
      try { quoted = JSON.parse(JSON.stringify(quote)) } catch { throw new DesktopMentionError('引用消息暂不可用，请重新选择') }
    }
    const result = recipients.length
      ? await gate.call(() => method('createTextAtMessage')({ text: content, atUserIDList: recipients.map(row => row.userID), atUsersInfo: recipients.filter(row => !row.isAll).map(row => ({ atUserID: row.userID, groupNickname: row.nickname })), ...(quoted ? { message: quoted } : {}) }))
      : await gate.call(() => quoted ? method('createQuoteMessage')(content, quoted) : method('createTextMessage')(content))
    const message = dataOf(result)
    if (!message || typeof message !== 'object' || !message.clientMsgID || (message.sendID && String(message.sendID) !== gate.owner)) throw new DesktopMentionError('未能准备消息，请重试')
    if (recipients.length && Number(message.contentType) !== 106) throw new DesktopMentionError('提醒消息格式异常，请重试')
    if (recipients.length) {
      const at = dataOf(message.atTextElem)
      if (!at || at.text !== content || !Array.isArray(at.atUserList) || at.atUserList.length !== recipients.length || recipients.some(row => !at.atUserList.includes(row.userID))) throw new DesktopMentionError('提醒消息格式异常，请重试')
    }
    gate.check()
    return message
  }
  return { loadPage, resolvePick, createMessage, dispose() { disposed = true; generation++; loaded.clear() } }
}
