import dayjs from 'dayjs'
import { MessageType, CustomType } from '../config/constants.js'

/**
 * 会话列表排序：置顶优先，然后按最后消息时间倒序
 */
export function conversationSort(conversationList) {
  const arr = [...conversationList]
  arr.sort((a, b) => {
    if (a.isPinned !== b.isPinned) {
      return a.isPinned ? -1 : 1
    }
    return b.latestMsgSendTime - a.latestMsgSendTime
  })
  return arr
}

/**
 * 格式化会话时间
 */
export function formatConversationTime(timeStamp) {
  if (!timeStamp) return ''
  const now = dayjs()
  const date = dayjs(timeStamp)

  if (now.isSame(date, 'day')) {
    return date.format('HH:mm')
  }
  if (now.subtract(1, 'day').isSame(date, 'day')) {
    return '昨天'
  }
  if (now.isSame(date, 'year')) {
    return date.format('M/D')
  }
  return date.format('YYYY/M/D')
}

/**
 * 格式化消息时间（聊天页面内）
 */
export function formatMessageTime(timeStamp) {
  if (!timeStamp) return ''
  const now = dayjs()
  const date = dayjs(timeStamp)

  if (now.isSame(date, 'day')) {
    return date.format('HH:mm')
  }
  if (now.subtract(1, 'day').isSame(date, 'day')) {
    return '昨天 ' + date.format('HH:mm')
  }
  if (now.isSame(date, 'year')) {
    return date.format('M月D日 HH:mm')
  }
  return date.format('YYYY年M月D日 HH:mm')
}

/**
 * 解析消息内容为预览文本
 */
export function parseMessageByType(message) {
  if (!message) return ''

  switch (message.contentType) {
    case MessageType.Text:
      return message.textElem?.content || ''
    case MessageType.AtText:
      return message.atTextElem?.text || ''
    case MessageType.Picture:
      return '[图片]'
    case MessageType.Sound:
      return '[语音]'
    case MessageType.Video:
      return '[视频]'
    case MessageType.File:
      return '[文件]'
    case MessageType.Location:
      return '[位置]'
    case MessageType.Quote:
      return message.quoteElem?.text || '[引用]'
    case MessageType.Face:
      return `[表情] ${message.faceElem?.data || ''}`.trim()
    case MessageType.Revoke:
      return '撤回了一条消息'
    case MessageType.Custom:
      return parseCustomMessage(message)
    default:
      if (message.notificationElem) {
        return parseNotificationMessage(message)
      }
      return '[未知消息]'
  }
}

/**
 * 解析自定义消息
 */
export function parseCustomMessage(message) {
  try {
    const customData = getCustomMessageData(message)
    if (customData.type === 'mine_red_packet') return '[历史消息]'
    if (customData.type === 'ordinary_red_packet') return '[积分红包]'
    if (isCallRecordCustomMessage(message)) {
      return formatCallRecordMessage(customData)
    }
    if (isStickerCustomMessage(message)) return `[表情] ${customData.name || ''}`.trim()
    if (isMeetingInviteMessage(message)) return `[会议] ${customData.title || customData.meeting_code || '会议邀请'}`
    if (isLiveInviteMessage(message)) return `[直播] ${customData.title || customData.stream_id || '直播分享'}`
    switch (customData.customType) {
      case CustomType.CallRecord:
        return formatCallRecordPreview(customData)
      default:
        return '[自定义消息]'
    }
  } catch {
    return '[自定义消息]'
  }
}

export function isMeetingInviteMessage(message) {
  if (Number(message?.contentType) !== MessageType.Custom) return false
  const data = getCustomMessageData(message)
  return Number(data.customType) === CustomType.MeetingInvite
    && data.protocol === 'linkx.meeting.invite.v1'
    && /^\d{6,9}$/.test(String(data.meeting_code || ''))
}

export function isLiveInviteMessage(message) {
  if (Number(message?.contentType) !== MessageType.Custom) return false
  const data = getCustomMessageData(message)
  return Number(data.customType) === CustomType.LiveInvite
    && data.protocol === 'linkx.live.invite.v1'
    && /^live_[a-z0-9]+$/i.test(String(data.stream_id || ''))
}

export function isStickerCustomMessage(message) {
  if (Number(message?.contentType) !== MessageType.Custom) return false
  const data = getCustomMessageData(message)
  return Number(data.customType) === CustomType.Sticker
    && data.protocol === 'linkx.sticker.v1'
    && Boolean(data.sticker_id)
}

export function isLegacyMinePacket(message) {
  return getCustomMessageData(message)?.type === 'mine_red_packet'
}

export function getCustomMessageData(message) {
  const root = decodeCustomData(message?.customElem ?? message)
  const candidates = collectCustomDataCandidates(root)
  const merged = Object.assign({}, ...candidates)

  const customType = firstDefined(candidates, ['customType', 'custom_type', 'type'])
  const callType = firstDefined(candidates, ['callType', 'call_type'])
  const roomName = firstDefined(candidates, ['roomName', 'room_name'])
  const result = firstDefined(candidates, ['result', 'callResult', 'call_result'])
  const duration = firstDefined(candidates, ['duration', 'durationSeconds', 'duration_seconds'])
  const meetingCode = firstDefined(candidates, ['meeting_code', 'meetingCode'])
  const meetingId = firstDefined(candidates, ['meeting_id', 'meetingId'])
  const streamId = firstDefined(candidates, ['stream_id', 'streamId'])

  if (customType !== undefined) merged.customType = Number(customType) || customType
  if (callType !== undefined) merged.callType = normalizeCallType(callType)
  if (roomName !== undefined) merged.roomName = roomName
  if (result !== undefined) merged.result = String(result).toLowerCase()
  if (duration !== undefined) merged.duration = Math.max(0, Math.floor(Number(duration) || 0))
  if (meetingCode !== undefined) merged.meeting_code = String(meetingCode)
  if (meetingId !== undefined) merged.meeting_id = String(meetingId)
  if (streamId !== undefined) merged.stream_id = String(streamId)
  return merged
}

export function isCallRecordCustomMessage(message) {
  if (Number(message?.contentType) !== MessageType.Custom) return false
  const data = getCustomMessageData(message)
  if (Number(data.customType) === CustomType.CallRecord) return true
  return Boolean(data.callType) && (
    Boolean(data.result)
    || Number(data.duration) >= 0 && Boolean(data.roomName)
  )
}

function collectCustomDataCandidates(root) {
  const candidates = []
  const queue = [root]
  const visited = new Set()
  for (let depth = 0; queue.length && depth < 16; depth += 1) {
    const value = decodeCustomData(queue.shift())
    if (!value || typeof value !== 'object' || Array.isArray(value) || visited.has(value)) continue
    visited.add(value)
    candidates.push(value)
    for (const key of ['data', 'extension', 'description', 'content', 'payload']) {
      if (value[key] !== undefined && value[key] !== null && value[key] !== '') queue.push(value[key])
    }
  }
  return candidates
}

function firstDefined(candidates, keys) {
  for (let index = candidates.length - 1; index >= 0; index -= 1) {
    for (const key of keys) {
      const value = candidates[index]?.[key]
      if (value !== undefined && value !== null && value !== '') return value
    }
  }
  return undefined
}

function normalizeCallType(value) {
  return Number(value) === 100 || String(value).toLowerCase() === 'c100' ? 'c100' : 'c101'
}

function decodeCustomData(value) {
  let current = value
  for (let index = 0; index < 8 && typeof current === 'string'; index += 1) {
    const trimmed = current.trim()
    if (!trimmed || (!trimmed.startsWith('{') && !trimmed.startsWith('[') && !trimmed.startsWith('"'))) return {}
    try { current = JSON.parse(trimmed) } catch { return {} }
  }
  return current && typeof current === 'object' && !Array.isArray(current) ? current : {}
}

export function formatCallRecordMessage(data = {}) {
  const type = Number(data.callType) === 100 || data.callType === 'c100' ? '视频通话' : '语音通话'
  const duration = Math.max(0, Math.floor(Number(data.duration) || 0))
  const connected = duration > 0 && String(data.result || '').toLowerCase() === 'hangup'
  if (!connected) return `${type} · 未接通`
  return `${type} · 已接通 ${formatCallDuration(duration)}`
}

function formatCallRecordPreview(data = {}) {
  return formatCallRecordMessage(data)
}

function formatCallDuration(duration) {
  const hours = Math.floor(duration / 3600)
  const minutes = Math.floor((duration % 3600) / 60)
  const seconds = duration % 60
  const twoDigits = (value) => String(value).padStart(2, '0')
  if (hours > 0) return `${twoDigits(hours)}:${twoDigits(minutes)}:${twoDigits(seconds)}`
  return `${twoDigits(minutes)}:${twoDigits(seconds)}`
}

/**
 * 解析通知消息
 */
export function revokeNoticeText(detail = {}, contentType = 0, selfUserId = '') {
  const data = detail && typeof detail === 'object' ? detail : {}
  const revokerId = String(data.revokerID || data.revokerUserID || '').trim()
  const nickname = String(data.revokerNickname || '').trim()
  const sourceId = String(data.sourceMessageSendID || '').trim()
  const sourceName = String(data.sourceMessageSenderNickname || '').trim()
  const type = Number(contentType)
  const typed = type === 2101 || type === 111
  const shaped = Boolean(revokerId) || Object.prototype.hasOwnProperty.call(data, 'isAdminRevoke') || data.sesstionType != null
  if (!typed && !shaped) return ''
  if (!typed && data.opUser && !revokerId) return ''
  const admin = data.isAdminRevoke === true || Boolean(revokerId && sourceId && revokerId !== sourceId)
  const mine = Boolean(selfUserId) && revokerId === selfUserId
  if (admin) {
    const operator = mine ? '你' : (nickname || '群管理员')
    return sourceName ? `${operator}撤回了 ${sourceName} 的一条消息` : `${operator}撤回了一条群消息`
  }
  if (mine) return '你撤回了一条消息'
  if (nickname) return `${nickname}撤回了一条消息`
  if (sourceName && (!sourceId || sourceId === revokerId)) return `${sourceName}撤回了一条消息`
  return '撤回了一条消息'
}

function parseNotificationMessage(message) {
  try {
    const detail = JSON.parse(message.notificationElem?.detail || '{}')
    if (detail.defaultTips) return detail.defaultTips
    const revoke = revokeNoticeText(detail, message.contentType)
    if (revoke) return revoke

    const opUser = detail.opUser?.nickname || ''
    switch (message.contentType) {
      case 1501: return `${opUser} 创建了群聊`
      case 1502: return `${opUser} 修改了群信息`
      case 1504: return `${detail.quitUser?.nickname || ''} 退出了群聊`
      case 1507: return `${opUser} 转让了群主`
      case 1508: return `${opUser} 移出了成员`
      case 1509: return `${opUser} 邀请了新成员`
      case 1510: return `${detail.entrantUser?.nickname || ''} 加入了群聊`
      case 1511: return `${opUser} 解散了群聊`
      case 1514: return `${opUser} 开启了全员禁言`
      case 1515: return `${opUser} 关闭了全员禁言`
      case 1519: return `${opUser} 修改了群公告`
      default: return '[系统通知]'
    }
  } catch {
    return '[系统通知]'
  }
}

/**
 * 判断两条消息之间是否需要显示时间
 */
export function shouldShowTime(prevMsg, currMsg, interval = 300000) {
  if (!prevMsg) return true
  return currMsg.sendTime - prevMsg.sendTime > interval // 默认5分钟
}

/**
 * 获取数据库目录（H5 不需要）
 */
export function getDbDir() {
  return Promise.resolve('')
}
