import { get, post } from './request.js'
import { getCustomMessageData } from '../utils/imCommon.js'

async function call(method, action, data) {
  return (await method('/front/api/ordinary-packets/' + action, data, { silent: true })).data
}

export const sendOrdinaryPacket = data => call(post, 'send', data)
export const claimOrdinaryPacket = packet_id => call(post, 'claim', { packet_id })
export const ordinaryPacketDetail = (packet_id, summary = false) => call(get, 'detail', { packet_id, summary: summary ? 1 : 0 })
export const ordinaryPacketBalance = () => call(get, 'balance', {})
export const ordinaryPacketNotices = () => call(get, 'notices', {})

export function ordinaryPacketCard(message) {
  const data = getCustomMessageData(message)
  return data?.type === 'ordinary_red_packet' && /^[a-f0-9]{32}$/.test(data.packet_id) ? data : null
}

export const ordinaryPacketStatuses = {
  publishing: '发送中',
  publish_unknown: '发送结果核对中',
  publish_failed: '发送失败，退款处理中',
  cancelled: '发送失败，已退款',
  open: '可领取',
  filled: '已领完',
  expired: '已过期',
  refund_pending: '已过期',
}

export const ordinaryPacketKinds = { single: '单聊红包', random: '拼手气红包', equal: '等额红包' }

export function packetStatus(packet) {
  if (packet.status === 'refund_pending' && packet.is_sender) return '已过期，退款处理中'
  if (packet.status === 'expired' && packet.is_sender && packet.feedback.some(event => event.id.startsWith('refund:'))) return '已过期，已退款'
  if (packet.my_amount && ['open', 'filled'].includes(packet.status)) return '已领取'
  return ordinaryPacketStatuses[packet.status]
}

export function ordinaryPacketRequestId() {
  return Array.from(globalThis.crypto.getRandomValues(new Uint8Array(16)), value => value.toString(16).padStart(2, '0')).join('')
}
