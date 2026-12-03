// The new desktop path keeps the original live-card contract, but never treats
// an SDK promise resolving as proof of delivery. No timers or automatic retry.
export class DesktopLiveShareError extends Error {
  constructor(message, kind = 'operation') { super(message); this.userMessage = message; this.kind = kind }
}

export function desktopLiveShareError(error) {
  return error instanceof DesktopLiveShareError ? error.userMessage : '邀请操作未完成，请稍后重试'
}

export function desktopLiveInviteText(payload) {
  return `LINKX 直播：${payload.title || '直播'}\n直播 ID：${payload.stream_id}\n在 LINKX 内打开直播`
}

function sdkData(response) {
  let value = response
  for (let depth = 0; depth < 6; depth++) {
    if (typeof value === 'string') {
      try { value = JSON.parse(value) } catch { throw new DesktopLiveShareError('消息服务返回异常，请稍后重试') }
    }
    if (value && typeof value === 'object' && !Array.isArray(value)) {
      if ((value.errCode != null && Number(value.errCode) !== 0)
        || (value.code != null && ![0, 200].includes(Number(value.code)))) throw new DesktopLiveShareError('消息服务未完成操作，请稍后重试')
      if (Object.prototype.hasOwnProperty.call(value, 'data')) { value = value.data; continue }
    }
    return value
  }
  throw new DesktopLiveShareError('消息服务返回异常，请稍后重试')
}

function targets(selection) {
  const result = new Map()
  if (!Array.isArray(selection)) throw new DesktopLiveShareError('请选择好友或群聊')
  for (const item of selection) {
    if (!item || typeof item !== 'object') continue
    const group = item.targetType === 'group' || Boolean(item.groupID)
    const id = String(item.targetID || item.groupID || item.friendUserID || item.userID || '').trim()
    if (!id || id.length > 512) continue
    const key = `${group ? 'group' : 'friend'}:${id}`
    result.set(key, { id, group, key })
  }
  return [...result.values()]
}

function rosterKeys(friends, groups) {
  if (!Array.isArray(friends) || !Array.isArray(groups)) throw new DesktopLiveShareError('联系人加载失败，请重试')
  const result = new Set()
  for (const item of friends) {
    const row = item?.friendInfo || item
    const id = String(row?.friendUserID || row?.userID || '')
    if (id) result.add(`friend:${id}`)
  }
  for (const row of groups) if (row?.groupID) result.add(`group:${row.groupID}`)
  return result
}

export function createDesktopLiveShare({ sdk, getOwner, getSession = () => '', current = () => true, onChange = () => {}, groupSessionType = 3, customType = 230 }) {
  const owner = String(getOwner() || ''), session = String(getSession() || '')
  const records = new Map()
  let disposed = false, busy = false, last = [], notice = ''
  const owned = () => !disposed && current() && Boolean(owner) && String(getOwner() || '') === owner && String(getSession() || '') === session
  function assertReady() {
    if (!owned()) throw new DesktopLiveShareError('账号或页面已改变，请重新打开直播邀请', 'owner')
    if (String(sdk.getLoginUserIDSync?.() || '') !== owner || sdk.isIMSessionReady?.() !== true) throw new DesktopLiveShareError('消息服务正在连接，请稍后重试', 'connection')
  }
  async function sdkCall(operation) {
    assertReady()
    const response = await operation()
    assertReady()
    return sdkData(response)
  }
  function state() {
    const count = status => last.filter(record => record.status === status).length
    return { busy, sent: count('sent'), unknown: count('unknown'), failed: count('failed'), total: last.length,
      retryCount: [...records.values()].filter(record => ['unknown', 'failed'].includes(record.status)).length, notice }
  }
  function publish() { if (owned()) onChange(state()) }
  function statusMessage() {
    const result = state(), parts = []
    if (result.sent) parts.push(`已分享给 ${result.sent} 个会话`)
    if (result.unknown) parts.push(`${result.unknown} 个会话的送达结果尚未确认，请先查看聊天记录；重试会使用原邀请`)
    if (result.failed) parts.push(`${result.failed} 个会话尚未发送，可稍后重试`)
    return parts.join('。') || '没有需要发送的邀请'
  }
  async function sendOne(record, allowed) {
    let submitted = false
    try {
      assertReady()
      if (!allowed.has(record.target.key)) throw new DesktopLiveShareError('好友或群聊状态已改变，请重新选择')
      const sessionType = record.target.group ? groupSessionType : 1
      await sdkCall(() => sdk.getOneConversation({ sourceID: record.target.id, sessionType }))
      assertReady()
      if (!record.message) {
        const message = await sdkCall(() => sdk.createCustomMessage(JSON.stringify(record.payload), record.payload.protocol, desktopLiveInviteText(record.payload)))
        assertReady()
        if (!message?.clientMsgID || (message.sendID && String(message.sendID) !== owner)) throw new DesktopLiveShareError('未能准备直播邀请，请重试')
        record.message = message; record.messageID = String(message.clientMsgID)
      }
      assertReady()
      if (String(record.message.clientMsgID) !== record.messageID) throw new DesktopLiveShareError('原邀请状态已改变，请先核对聊天记录')
      const ack = await sdkCall(() => {
        submitted = true
        return sdk.sendMessage({
          recvID: record.target.group ? '' : record.target.id, groupID: record.target.group ? record.target.id : '', message: record.message,
          offlinePushInfo: { title: '直播分享', desc: desktopLiveInviteText(record.payload), iOSPushSound: 'linkx-message.wav', ex: JSON.stringify({ stream_id: record.payload.stream_id, conversationType: sessionType }) },
        })
      })
      assertReady()
      if (!ack?.clientMsgID || String(ack.clientMsgID) !== record.messageID || (ack.sendID && String(ack.sendID) !== owner)
        || (ack.status != null && Number(ack.status) !== 2)) throw new DesktopLiveShareError('发送结果尚未确认')
      record.status = 'sent'
    } catch (error) {
      // Preserve earlier uncertainty even if a later retry is blocked before
      // invoking the SDK. A failed retry cannot prove the first send failed.
      record.status = submitted || record.status === 'unknown' ? 'unknown' : 'failed'
      if (error?.kind === 'owner' || error?.kind === 'connection') throw error
      // A rejected SDK promise can coincide with account/connection loss too.
      assertReady()
    }
  }
  async function run(batch) {
    assertReady()
    if (busy) throw new DesktopLiveShareError('邀请正在发送，请稍候')
    busy = true; last = batch; notice = '正在发送直播邀请…'; publish()
    try {
      const [friends, groups] = await Promise.all([sdkCall(() => sdk.getFriendList()), sdkCall(() => sdk.getJoinedGroupList())])
      assertReady()
      const allowed = rosterKeys(friends, groups)
      for (const record of batch) {
        assertReady()
        if (record.status !== 'sent') await sendOne(record, allowed)
      }
      notice = statusMessage()
    } catch (error) {
      for (const record of batch) if (record.status === 'pending') record.status = 'failed'
      notice = `${desktopLiveShareError(error)}。${statusMessage()}`
      if (!owned()) throw error
    } finally { busy = false; publish() }
    return state()
  }
  return {
    assertReady,
    snapshot: state,
    async send(stream, selected) {
      assertReady()
      if (busy) throw new DesktopLiveShareError('邀请正在发送，请稍候')
      const id = String(stream?.stream_id || '')
      if (!/^live_[a-z0-9]{1,128}$/i.test(id)) throw new DesktopLiveShareError('直播邀请无效，请刷新后重试')
      const recipients = targets(selected)
      if (!recipients.length) throw new DesktopLiveShareError('请选择好友或群聊')
      const payload = { protocol: 'linkx.live.invite.v1', customType, stream_id: id, title: String(stream.title || 'LINKX 直播').slice(0, 120) }
      const batch = recipients.map(target => {
        const key = `${id}:${target.key}`
        if (!records.has(key)) records.set(key, { target, payload, status: 'pending', message: null, messageID: '' })
        return records.get(key)
      })
      return run(batch)
    },
    async retry() {
      assertReady()
      const batch = [...records.values()].filter(record => ['unknown', 'failed'].includes(record.status))
      if (!batch.length) return state()
      return run(batch)
    },
    dispose() { disposed = true; records.clear(); last = [] },
  }
}
