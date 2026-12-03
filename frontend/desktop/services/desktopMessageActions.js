import { normalizeIMObject, unwrapIMData } from '../../utils/imResponse.js'

export class DesktopMessageActionError extends Error {}
export function actionError(error) { return error instanceof DesktopMessageActionError ? error.message : '操作未完成，请核对结果后重试' }
export function favoriteMessagePayload(message, conversation, summary = '') {
  const snapshot = JSON.parse(JSON.stringify(message))
  for (const key of ['localMediaPath', 'uploadProgress', 'file', 'videoFile', 'snapshotFile']) delete snapshot[key]
  return { source_message_id: message.serverMsgID || message.clientMsgID, source_conversation_id: conversation.conversationID,
    source_conversation_type: conversation.conversationType, source_conversation_name: conversation.showName || '',
    sender_id: message.sendID || '', sender_name: message.senderNickname || '', sender_face_url: message.senderFaceUrl || '',
    content_type: Number(message.contentType), content_summary: String(summary).slice(0, 500), message_snapshot: snapshot }
}
export function createDesktopMessageActions({ sdk, post, readStatus, membership, getOwner, getSession, getContext, current = () => true }) {
  let disposed = false, busy = false
  let readSnapshot = null
  const owner = getOwner(), auth = getSession(), context = getContext()
  function check() {
    if (disposed || !current() || !owner || owner !== getOwner() || auth !== getSession() || context !== getContext()) throw new DesktopMessageActionError('账号或会话已改变，请重新操作')
    if (sdk.getLoginUserIDSync() !== owner || !sdk.isIMSessionReady()) throw new DesktopMessageActionError('消息服务正在连接，请稍后重试')
  }
  function result(value) { if (Number(value?.errCode || 0)) throw new DesktopMessageActionError('消息服务未完成操作，请核对结果后重试'); return unwrapIMData(value) }
  return {
    async run(kind, message, conversation, options = {}) {
      check(); if (busy) throw new DesktopMessageActionError('正在处理，请稍候')
      if (!message?.clientMsgID || !conversation?.conversationID) throw new DesktopMessageActionError('消息信息不完整，请刷新后重试')
      if (['favorite', 'report', 'adminRevoke'].includes(kind) && (Number(message.status) !== 2 || Number(message.contentType) === 111)) throw new DesktopMessageActionError('这条消息当前无法执行此操作')
      busy = true
      try {
        if (kind === 'delete') { result(await sdk.deleteMessage({ conversationID: conversation.conversationID, clientMsgID: message.clientMsgID })); check(); return { deleted: message.clientMsgID } }
        if (kind === 'favorite') { await post('/front/api/favorite/add', favoriteMessagePayload(message, conversation, options.summary), { silent: true }); check(); return { notice: '已收藏' } }
        if (kind === 'report') {
          const reason = String(options.reason || '').trim()
          if (message.sendID === owner || !reason || reason.length > 500) throw new DesktopMessageActionError('请填写 1–500 字的举报说明')
          await post('/front/api/report/submit', { target_type: 'message', target_id: message.clientMsgID || message.serverMsgID, reason: reason.slice(0, 100), description: reason,
            snapshot: { sender_id: message.sendID, sender_nickname: message.senderNickname || '', conversation_id: conversation.conversationID, content_type: message.contentType, text: message.textElem?.content?.text || message.textElem?.content || message.atTextElem?.text || '' } }, { silent: true })
          check(); return { notice: '举报已提交' }
        }
        if (kind === 'read') {
          if (Number(conversation.conversationType) !== 3 || message.groupID !== conversation.groupID || message.sendID !== owner || Number(message.contentType)===111 || !(Number(message.seq) > 0)) throw new DesktopMessageActionError('这条消息暂时没有阅读详情')
          const value = await readStatus({ conversationID: conversation.conversationID, groupID: conversation.groupID, seq: Number(message.seq) }); check()
          if (value?.clientMsgID!==message.clientMsgID || ![value.hasReadCount, value.unreadCount].every(n => typeof n==='number' && Number.isSafeInteger(n) && n >= 0)) throw new DesktopMessageActionError('阅读详情响应不匹配，请重试')
          const ids=list=>Array.isArray(list)?[...new Set(list.filter(id=>typeof id==='string'&&id))]:[]
          readSnapshot={messageID:message.clientMsgID,groupID:conversation.groupID,readUserIDs:ids(value.readUserIDs),unreadUserIDs:ids(value.unreadUserIDs)}
          return { read: { hasReadCount:value.hasReadCount,unreadCount:value.unreadCount,readUserIDs:readSnapshot.readUserIDs,unreadUserIDs:readSnapshot.unreadUserIDs } }
        }
        if(kind==='readMembers'){
          if(!readSnapshot||readSnapshot.messageID!==message.clientMsgID||readSnapshot.groupID!==conversation.groupID)throw new DesktopMessageActionError('请先刷新阅读详情')
          const page=Math.max(0,Math.floor(Number(options.page)||0)),all=options.tab==='unread'?readSnapshot.unreadUserIDs:readSnapshot.readUserIDs,ids=all.slice(page*20,page*20+20)
          if(!ids.length)return {members:[]}
          const members=result(await sdk.IMSDK.getSpecifiedGroupMembersInfo({groupID:conversation.groupID,userIDList:ids}));check()
          if(!Array.isArray(members))throw new DesktopMessageActionError('成员资料暂时不可用')
          return {members:ids.map(id=>members.map(normalizeIMObject).find(item=>item?.userID===id&&item.groupID===conversation.groupID)||{userID:id,nickname:id})}
        }
        if (kind === 'adminRevoke') {
          if (Number(conversation.conversationType) !== 3 || message.groupID!==conversation.groupID || !message.sendID || message.sendID===owner || await membership(conversation.groupID, owner) !== true) throw new DesktopMessageActionError('无法确认管理员权限')
          check()
          const members = result(await sdk.IMSDK.getSpecifiedGroupMembersInfo({ groupID: conversation.groupID, userIDList: [owner,message.sendID] })); check()
          const rows=Array.isArray(members)?members.map(normalizeIMObject).filter(m=>m?.groupID===conversation.groupID):[]
          const self=rows.find(m=>m.userID===owner),target=rows.find(m=>m.userID===message.sendID)
          if (!self || !target || ![60,100].includes(Number(self.roleLevel)) || Number(self.roleLevel)<=Number(target.roleLevel) || ![20,60].includes(Number(target.roleLevel))) throw new DesktopMessageActionError('当前群权限不能撤回该成员消息')
          result(await sdk.revokeMessage({ conversationID: conversation.conversationID, clientMsgID: message.clientMsgID })); check()
          return { revoked: message.clientMsgID, changes: { contentType: 111, revokerUserID: owner, isAdminRevoke: true, sourceMessageSenderNickname: message.senderNickname || '' } }
        }
        throw new DesktopMessageActionError('暂不支持此操作')
      } finally { busy = false }
    },
    dispose() { disposed = true },
  }
}
