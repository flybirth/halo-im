const ACCESS_MESSAGES = Object.freeze({
  'group.not_member': '你已不在这个群聊中',
  'group.not_found': '群聊不存在或已解散',
  'call.not_friends': '只能与好友通话',
  'call.blocked': '无法与该用户通话',
  'call.official_service_disabled': '官方客服不支持语音或视频通话',
})

const ACCESS_ALIASES = Object.freeze({
  'group.not_member': 'group.not_member',
  'group.not_found': 'group.not_found',
  'call.not_friends': 'call.not_friends',
  'call.blocked': 'call.blocked',
  'call.official_service_disabled': 'call.official_service_disabled',
  '你已不在这个群聊中': 'group.not_member',
  '你不是该群成员': 'group.not_member',
  'you are not a member of this group': 'group.not_member',
  '群聊不存在或已解散': 'group.not_found',
  'group not found': 'group.not_found',
  '只能与好友通话': 'call.not_friends',
  'you can only call friends': 'call.not_friends',
  '无法与该用户通话': 'call.blocked',
  'unable to call this user': 'call.blocked',
  '官方客服不支持语音或视频通话': 'call.official_service_disabled',
  '官方客服仅支持文字与图片咨询': 'call.official_service_disabled',
  'official customer service does not support voice or video calls': 'call.official_service_disabled',
})

function readText(error) {
  if (typeof error === 'string') return error
  return String(error?.msgKey || error?.msg_key || error?.message || error?.errMsg || error?.msg || '').trim()
}

export function accessErrorKey(error) {
  const key = String(error?.msgKey || error?.msg_key || error?.data?.msg_key || '').trim()
  if (ACCESS_MESSAGES[key]) return key
  const alias = ACCESS_ALIASES[readText(error).toLowerCase()]
  return ACCESS_MESSAGES[alias] ? alias : ''
}

export function accessErrorMessage(error) {
  const key = accessErrorKey(error)
  return key ? ACCESS_MESSAGES[key] : ''
}

function entryUserID(entry) {
  return String(entry?.friendUserID || entry?.userID || entry?.user_id || entry?.im_user_id || '').trim()
}

/**
 * Local 1v1 call gate. An empty friend list is treated as unknown so a
 * still-loading roster cannot hide the call action; the server remains the
 * authority. Official and blacklist hits always deny.
 */
export function localCallAccessDenied(userID, lists = {}) {
  const id = String(userID || '').trim()
  if (!id) return ACCESS_MESSAGES['call.not_friends']
  if (lists.official === true) return ACCESS_MESSAGES['call.official_service_disabled']
  const blocked = (lists.blackList || []).some((entry) => entryUserID(entry) === id)
  if (blocked) return ACCESS_MESSAGES['call.blocked']
  const friends = lists.friendList
  if (!Array.isArray(friends) || friends.length === 0) return ''
  return friends.some((entry) => entryUserID(entry) === id) ? '' : ACCESS_MESSAGES['call.not_friends']
}
