// Single-message forwarding through the original OpenIM create/send contract.
// Explicit retries retain their original generated clientMsgID; no auto-send.
const supported = new Set([101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 114, 115])
export class DesktopForwardError extends Error {
  constructor(message, kind = 'operation') { super(message); this.userMessage = message; this.kind = kind }
}
export function forwardError(error) { return error instanceof DesktopForwardError ? error.userMessage : '转发操作未完成，请稍后重试' }
export function forwardMessageReason(message, owner = '') {
  if (!message || typeof message !== 'object' || !message.clientMsgID) return '这条消息暂时无法转发'
  if (Number(message.contentType) === 111 || message.isRevoked) return '已撤回的消息不能转发'
  if (!supported.has(Number(message.contentType)) || Number(message.sessionType) === 4) return '系统通知或此类消息不支持转发'
  if (message.deliveryUnknown || [1, 3].includes(Number(message.status))) return '消息尚未确认发送成功，请先确认原消息'
  const received = message.sendID && String(message.sendID) !== String(owner)
  if (Number(message.status) !== 2 && !(received && message.status == null && (message.serverMsgID || Number(message.seq) > 0))) return '消息状态尚未确认，请稍后重试'
  return ''
}
export function forwardPreview(message) {
  const type = Number(message?.contentType)
  if (type === 101) {
    const content = message.textElem?.content
    return String(typeof content === 'object' ? content?.text || '[文字]' : content || '[文字]').slice(0, 180)
  }
  if (type === 106) return String(message.atTextElem?.text || '[提醒消息]').slice(0, 180)
  if (type === 105) return `[文件] ${String(message.fileElem?.fileName || '').slice(0, 100)}`
  return ({ 102: '[图片]', 103: '[语音]', 104: '[视频]', 109: '[位置]', 110: '[分享消息]', 114: '[引用消息]', 115: '[表情]' })[type] || '[消息]'
}
function unwrap(response) {
  let value = response
  for (let depth = 0; depth < 8; depth++) {
    if (typeof value === 'string') { try { value = JSON.parse(value) } catch { throw new DesktopForwardError('消息服务返回异常，请重试') } }
    if (!value || Array.isArray(value) || typeof value !== 'object') return value
    if ((value.errCode != null && Number(value.errCode) !== 0) || (value.code != null && Number(value.code) !== 0)) throw new DesktopForwardError('消息服务未完成操作，请稍后重试')
    if (!Object.prototype.hasOwnProperty.call(value, 'data')) return value
    value = value.data
  }
  throw new DesktopForwardError('消息服务返回异常，请重试')
}
function list(value) {
  const result = unwrap(value)
  if (!Array.isArray(result)) throw new DesktopForwardError('未能确认联系人状态，请重试')
  return result.filter(row => row && typeof row === 'object')
}
function knownNumber(value) { return (typeof value === 'number' || (typeof value === 'string' && value.trim() !== '')) && Number.isFinite(Number(value)) }
function hasRemoteAttachment(message) {
  const type=Number(message.contentType)
  const urls=type===102?[message.pictureElem?.sourcePicture?.url,message.pictureElem?.bigPicture?.url,message.pictureElem?.snapshotPicture?.url]:type===103?[message.soundElem?.sourceUrl]:type===104?[message.videoElem?.videoUrl,message.videoElem?.snapshotUrl]:[message.fileElem?.sourceUrl]
  return urls.every(value=>{try{const url=new URL(value);return ['https:','http:'].includes(url.protocol)&&!url.username&&!url.password}catch{return false}})
}
export function forwardFocusTargets(dialog) {
  return [...(dialog?.querySelectorAll('button:not([disabled]), input:not([disabled]), [tabindex="0"]') || [])]
    .filter(item => !item.hidden && item.getAttribute?.('aria-hidden') !== 'true' && item.getClientRects().length > 0)
}
export function trapForwardFocus(event) {
  if (event.key !== 'Tab') return
  const dialog = event.currentTarget, targets = forwardFocusTargets(dialog), active = dialog?.ownerDocument?.activeElement
  if (!targets.length) { event.preventDefault(); dialog?.focus(); return }
  if (!targets.includes(active) || (event.shiftKey && active === targets[0]) || (!event.shiftKey && active === targets.at(-1))) {
    event.preventDefault(); (event.shiftKey ? targets.at(-1) : targets[0]).focus()
  }
}

export function createDesktopForward({ sdk, getOwner, getSession = () => '', getMessage, getMessages = () => [getMessage()], mode = 'individual', getContext = () => '', current = () => true, isVisible = () => true, getMembership, getMembers, hiddenIDs = () => [], onChange = () => {}, now = () => Date.now() }) {
  const owner = String(getOwner() || ''), authSession = String(getSession() || ''), context = getContext()
  const messageID = String(getMessage()?.clientMsgID || ''), sourceType = Number(getMessage()?.contentType)
  const sourceIDs=getMessages().map(item=>String(item?.clientMsgID||''))
  const records = new Map()
  let disposed = false, invalidated = false, busy = false, targets = [], notice = '', last = []
  const owned = () => !disposed && !invalidated && current() && isVisible() && Boolean(owner) && String(getOwner() || '') === owner && String(getSession() || '') === authSession && getContext() === context
  function check() {
    if (!owned()) { invalidated = true; throw new DesktopForwardError('账号或会话已改变，请重新打开转发', 'stale') }
    const source = getMessage()
    if (String(source?.clientMsgID || '') !== messageID || Number(source?.contentType) !== sourceType) { invalidated = true; throw new DesktopForwardError('原消息已改变，请重新选择', 'stale') }
    const reason = forwardMessageReason(source, owner)
    if (reason) { invalidated = true; throw new DesktopForwardError(reason, 'stale') }
    const sources=getMessages()
    if(!sources.length||sources.length>100||sources.length!==sourceIDs.length||sources.some((item,index)=>String(item?.clientMsgID||'')!==sourceIDs[index]||forwardMessageReason(item,owner))){invalidated=true;throw new DesktopForwardError('部分消息已改变，请重新选择','stale')}
    if (String(sdk.getLoginUserIDSync?.() || '') !== owner || sdk.isIMSessionReady?.() !== true) throw new DesktopForwardError('消息服务正在连接，请稍后重试', 'connection')
  }
  async function call(operation) {
    check()
    let result
    try { result = await operation() } finally { check() }
    return unwrap(result)
  }
  function snapshot(confirmed = []) {
    const count = status => last.filter(item => item.status === status).length
    return { busy, notice, sent: count('sent'), failed: count('failed'), unknown: count('unknown'), total: last.length,
      complete: last.length > 0 && count('sent') === last.length, confirmed,
      retryCount: [...records.values()].filter(item => ['failed', 'unknown'].includes(item.status)).length,
      results: [...records.values()].map(item => ({ key: item.target.key, target: item.target, status: item.status, error: item.error || '' })),
    }
  }
  function publish() { if (owned()) onChange(snapshot()) }
  async function relation(target) {
    check()
    if (target.kind === 'friend') {
      const [checks, blocked] = await Promise.all([call(() => sdk.checkFriend([target.id])), call(() => sdk.getBlackList())])
      check()
      const entry = list(checks).find(item => String(item.userID || item.friendUserID || '') === target.id)
      if (!entry || ![0, 1].includes(Number(entry.result))) throw new DesktopForwardError('暂时无法确认好友关系，请重试')
      if (list(blocked).some(item => String((item.blackInfo || item).userID || (item.blackInfo || item).friendUserID || '') === target.id)) throw new DesktopForwardError('该好友已加入黑名单，无法转发')
      if (Number(entry.result) !== 1) throw new DesktopForwardError('好友关系已改变，无法转发')
      if (hiddenIDs().map(String).includes(target.id)) throw new DesktopForwardError('此联系人不支持转发')
      return
    }
    if (typeof getMembership !== 'function' || typeof getMembers !== 'function') throw new DesktopForwardError('暂时无法确认群聊权限，请重试')
    const joined = await call(() => getMembership(target.id, owner))
    check()
    if (joined !== true) throw new DesktopForwardError(joined === false ? '你已不在这个群聊中，无法转发' : '暂时无法确认群聊权限，请重试')
    const [groups, members] = await Promise.all([
      call(() => sdk.getSpecifiedGroupsInfo([target.id])), call(() => getMembers({ groupID: target.id, userIDList: [owner] })),
    ])
    check()
    const group = list(groups).find(item => String(item.groupID || '') === target.id)
    const member = list(members).find(item => String(item.userID || '') === owner && (!item.groupID || String(item.groupID) === target.id))
    if (!group || !member || !knownNumber(group.status) || !knownNumber(member.roleLevel) || !knownNumber(member.muteEndTime)) throw new DesktopForwardError('群聊权限信息不完整，请刷新后重试')
    if (Number(group.status) === 2) throw new DesktopForwardError('群聊已解散，无法转发')
    if (![0, 3].includes(Number(group.status))) throw new DesktopForwardError('该群聊暂不允许发送消息')
    if (Number(group.status) === 3 && Number(member.roleLevel) < 60) throw new DesktopForwardError('群聊已开启全员禁言，无法转发')
    if (Number(member.muteEndTime) > now() / 1000) throw new DesktopForwardError('你已被禁言，暂时无法转发到这个群聊')
  }
  async function sendOne(record, confirmed) {
    let submitted = false
    try {
      check()
      await relation(record.target); check()
      const group = record.target.kind === 'group', sessionType = group ? 3 : 1
      record.conversation = await call(() => sdk.getOneConversation({ sourceID: record.target.id, sessionType }))
      check()
      if (!record.conversation?.conversationID || (record.conversation.conversationType != null && Number(record.conversation.conversationType) !== sessionType)
        || (group && record.conversation.groupID && String(record.conversation.groupID) !== record.target.id)
        || (!group && record.conversation.userID && String(record.conversation.userID) !== record.target.id)) throw new DesktopForwardError('目标会话未能确认，请重试')
      if (!record.message) {
        const source = JSON.parse(JSON.stringify(getMessages()[record.sourceIndex || 0]))
        const forwarded = mode==='merge' && sourceIDs.length>1
          ? await call(()=>sdk.IMSDK.createMergerMessage({messageList:JSON.parse(JSON.stringify(getMessages())),title:'聊天记录',summaryList:getMessages().slice(0,3).map(item=>`${item.senderNickname||'用户'}：${forwardPreview(item)}`)}))
          : await call(() => sdk.createForwardMessage(source))
        check()
        if (!forwarded?.clientMsgID || String(forwarded.clientMsgID) === messageID || (forwarded.sendID && String(forwarded.sendID) !== owner)) throw new DesktopForwardError('未能准备转发消息，请重试')
        record.message = forwarded; record.messageID = String(forwarded.clientMsgID)
      }
      // Leaving a group, a mute or a blacklist change while preparing the
      // message must be checked on the receiving target, not the source chat.
      await relation(record.target); check()
      if (String(record.message.clientMsgID) !== record.messageID) throw new DesktopForwardError('原转发消息已改变，请先核对聊天记录')
      const remoteAttachment=[102,103,104,105].includes(Number(record.message.contentType))
      if (remoteAttachment && (!hasRemoteAttachment(record.message) || typeof sdk.IMSDK?.sendMessageNotOss !== 'function')) throw new DesktopForwardError('原附件地址不完整，暂时无法转发，请重新打开原消息')
      const ack = await call(() => {
        submitted = true
        const send=remoteAttachment?params=>sdk.IMSDK.sendMessageNotOss(params):params=>sdk.sendMessage(params)
        return send({ recvID: group ? '' : record.target.id, groupID: group ? record.target.id : '', message: record.message,
          offlinePushInfo: { title: '新消息', desc: '[转发消息]', iOSPushSound: 'linkx-message.wav', ex: JSON.stringify({ conversationID: group ? `sg_${record.target.id}` : '', conversationType: sessionType, userID: group ? '' : record.target.id, groupID: group ? record.target.id : '' }) },
        })
      })
      check()
      if (!ack?.clientMsgID || String(ack.clientMsgID) !== record.messageID || (ack.sendID && String(ack.sendID) !== owner) || (ack.status != null && Number(ack.status) !== 2)
        || (ack.sessionType != null && Number(ack.sessionType) !== sessionType)
        || (group && ack.groupID && String(ack.groupID) !== record.target.id) || (!group && ack.recvID && String(ack.recvID) !== record.target.id)) throw new DesktopForwardError('送达结果尚未确认')
      record.status = 'sent'; record.error = ''
      confirmed.push({ target: record.target, conversation: record.conversation, message: { ...record.message, ...ack, status: 2 } })
    } catch (error) {
      record.status = submitted || record.status === 'unknown' ? 'unknown' : 'failed'
      record.error = record.status === 'unknown' ? '送达结果尚未确认，请先查看聊天记录；重试会使用原消息' : forwardError(error)
      if (['stale', 'connection'].includes(error?.kind)) throw error
      check()
    }
  }
  async function run(batch) {
    check()
    if (busy) throw new DesktopForwardError('正在转发，请稍候')
    busy = true; last = batch; notice = '正在转发…'; publish()
    const confirmed = []
    try {
      for (const record of batch) { check(); if (record.status !== 'sent') await sendOne(record, confirmed); check() }
    } catch (error) {
      for (const record of batch) if (record.status === 'pending') { record.status = 'failed'; record.error = forwardError(error) }
      notice = forwardError(error)
      if (!owned()) throw error
    } finally {
      busy = false
      const result = snapshot()
      notice = [notice === '正在转发…' ? '' : notice, result.sent ? `已完成 ${result.sent} 项转发` : '', result.failed ? `${result.failed} 项未发送` : '', result.unknown ? `${result.unknown} 项送达结果尚未确认，请先查看聊天记录` : ''].filter(Boolean).join('。')
      publish()
    }
    return snapshot(confirmed)
  }
  return {
    snapshot,
    async loadTargets() {
      check()
      const [friends, groups, blacklist] = await Promise.all([call(() => sdk.getFriendList()), call(() => sdk.getJoinedGroupList()), call(() => sdk.getBlackList())])
      check()
      const hidden = new Set(hiddenIDs().map(String)), blocked = new Set(list(blacklist).map(item => String((item.blackInfo || item).userID || (item.blackInfo || item).friendUserID || '')))
      const unique = new Map()
      for (const [kind, rows] of [['friend', list(friends)], ['group', list(groups)]]) for (const item of rows) {
        const row = item.friendInfo || item, id = String(kind === 'group' ? row.groupID || '' : row.friendUserID || row.userID || '')
        if (!id || (kind === 'friend' && (hidden.has(id) || blocked.has(id)))) continue
        const target = { id, kind, key: `${kind}:${id}`, name: String(kind === 'group' ? row.groupName || '群聊' : row.remark || row.nickname || 'LINKX 用户') }
        unique.set(target.key, target)
      }
      targets = [...unique.values()].sort((a, b) => a.name.localeCompare(b.name, 'zh-CN'))
      return targets
    },
    async send(keys) {
      check()
      if (busy) throw new DesktopForwardError('正在转发，请稍候')
      const selected = [...new Set(Array.isArray(keys) ? keys : [])].map(key => targets.find(target => target.key === key))
      if (!selected.length || selected.some(target => !target)) throw new DesktopForwardError('请从当前好友或群聊中选择转发对象')
      const indices=mode==='merge'?[0]:sourceIDs.map((_,index)=>index)
      const batch = selected.flatMap(target=>indices.map(sourceIndex=>{const key=`${target.key}:${sourceIndex}`;if(!records.has(key))records.set(key,{target,sourceIndex,status:'pending',message:null});return records.get(key)}))
      return run(batch)
    },
    async retry() {
      check()
      const batch = [...records.values()].filter(record => ['unknown', 'failed'].includes(record.status))
      if (!batch.length) return snapshot()
      return run(batch)
    },
    dispose() { disposed = true; records.clear(); targets = []; last = [] },
  }
}
