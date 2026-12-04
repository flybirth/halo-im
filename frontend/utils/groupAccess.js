import { extractIMArray, parseIMContainer } from './imResponse.js'

// An empty *successful* member lookup is evidence of leaving. A transport,
// permission or malformed response is not: 1002 also covers other policies.
export function readGroupMembership(response, groupID, userID) {
  const envelope = parseIMContainer(response)
  if (envelope?.errCode && Number(envelope.errCode) !== 0) throw envelope
  const list = extractIMArray(response, ['members', 'memberList'])
  if (!list || !groupID || !userID) throw new Error('GROUP_MEMBERSHIP_UNAVAILABLE')
  if (list.length === 0) return { status: 'left', member: null }
  const member = list.find((item) => String(item.userID || '') === String(userID)
    && (!item.groupID || String(item.groupID) === String(groupID)))
  if (!member) throw new Error('GROUP_MEMBERSHIP_UNAVAILABLE')
  return { status: 'member', member: { ...member, groupID } }
}

export function groupAccessMessage(status) {
  if (status === 'left') return '无法在已退出群聊中发送消息'
  if (status === 'dismissed') return '群聊已解散，无法发送消息'
  if (status === 'unavailable') return '暂时无法确认群聊状态，请重试'
  if (status !== 'member') return '正在确认群聊状态…'
  return ''
}

export function isIMPermissionError(error) {
  const code = String(error?.errCode ?? error?.code ?? '')
  return code === '1002' || /NoPermissionError|permission denied|not.?in.?group|not.?group.?member/i.test(String(error?.errMsg || error?.message || ''))
}
