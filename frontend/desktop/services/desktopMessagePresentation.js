import { getCustomMessageData, isCallRecordCustomMessage, revokeNoticeText } from '../../utils/imCommon.js'
import { parseIMContainer } from '../../utils/imResponse.js'

export function callRecordPresentation(message) {
  if (!isCallRecordCustomMessage(message)) return null
  const data = getCustomMessageData(message), type = data.callType === 'c100' ? 'c100' : 'c101'
  const duration = Math.min(86400, Math.max(0, Math.floor(Number(data.duration) || 0)))
  return { type, title: type === 'c100' ? '视频通话' : '语音通话',
    result: duration > 0 ? `通话时长 ${Math.floor(duration / 60)}:${String(duration % 60).padStart(2, '0')}`
      : ({ reject: '已拒绝', cancel: '已取消', busy: '忙线', no_reply: '未接听', timeout: '未接听', connection_lost: '网络中断' })[data.result] || '通话已结束' }
}

export function desktopNotice(message, owner = '') {
  if (Number(message?.contentType) === 111) {
    const actor = message.revokerUserID === owner ? '你' : message.revokerNickname || '对方'
    return `${actor}${message.isAdminRevoke ? '撤回了一条群消息' : '撤回了一条消息'}`
  }
  const notification = parseIMContainer(message?.notificationElem) || {}, detail = parseIMContainer(notification.detail) || {}
  if (detail.defaultTips || notification.defaultTips) return String(detail.defaultTips || notification.defaultTips)
  const type = Number(message?.contentType)
  const revoke = revokeNoticeText(detail, type, owner)
  if (revoke) return revoke
  const actor = detail.opUser?.nickname || '管理员'
  return ({1501:`${actor} 创建了群聊`,1502:`${actor} 修改了群信息`,1504:`${detail.quitUser?.nickname || '成员'} 退出了群聊`,1507:`${actor} 转让了群主`,1508:`${actor} 移除了群成员`,1509:`${actor} 邀请了新成员`,1510:`${detail.entrantUser?.nickname || '新成员'} 加入了群聊`,1511:`${actor} 解散了群聊`,1512:`${actor} 禁言了成员`,1513:`${actor} 取消了成员禁言`,1514:`${actor} 开启了全员禁言`,1515:`${actor} 关闭了全员禁言`,1519:`${actor} 修改了群公告`})[type] || '系统通知'
}

export function groupReadLabel(message) {
  const attached = parseIMContainer(message?.attachedInfoElem) || {}, info = parseIMContainer(attached.groupHasReadInfo)
  if (!info || ![info.hasReadCount, info.unreadCount].every(value => typeof value === 'number' && Number.isSafeInteger(value) && value >= 0)) return ''
  return `已读 ${info.hasReadCount} · 未读 ${info.unreadCount}`
}

export function groupReadReceiptUpdate(message, receipt) {
  if (!message?.groupID || Number(message.contentType) === 111 || !receipt) return null
  if (receipt.groupID && receipt.groupID !== message.groupID) return null
  if (!(receipt.clientMsgID && receipt.clientMsgID === message.clientMsgID) && !(receipt.serverMsgID && receipt.serverMsgID === message.serverMsgID)) return null
  if (![receipt.hasReadCount, receipt.unreadCount].every(value => typeof value === 'number' && Number.isSafeInteger(value) && value >= 0)) return null
  const attached = parseIMContainer(message.attachedInfoElem) || {}
  return { attachedInfoElem: { ...attached, groupHasReadInfo: { hasReadCount: receipt.hasReadCount, unreadCount: receipt.unreadCount } } }
}
