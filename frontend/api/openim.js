import config from '../config/index.js'
import { getIMToken, getIMUserID, getAuthSessionID } from '../utils/storage.js'

function operationID() {
  return `linkx_${Date.now()}_${Math.random().toString(36).slice(2)}`
}

// Native getSpecifiedGroupMembersInfo may still contain a former member.
// Ask the existing authenticated full-membership endpoint before enabling
// a group composer. No group-list pagination or cached membership inference.
export async function getAuthoritativeGroupMembership(groupID, userID) {
  const token = getIMToken()
  if (!groupID || !userID || !token || userID !== getIMUserID()) throw new Error('GROUP_MEMBERSHIP_UNAVAILABLE')
  await config.initializeRuntimeOrigin()
  const origin = config.getApiUrl()
  const fetchIDs = (idHash) => new Promise((resolve, reject) => {
    if (token !== getIMToken() || userID !== getIMUserID() || origin !== config.getApiUrl()) return reject(new Error('GROUP_MEMBERSHIP_SESSION_CHANGED'))
    uni.request({
      url: `${origin}/group/get_full_join_group_ids`,
      method: 'POST',
      data: { userID, idHash },
      header: { 'Content-Type': 'application/json', token, operationID: operationID() },
      timeout: 10000,
      success(response) {
        const payload = response.data
        if (token !== getIMToken() || userID !== getIMUserID() || origin !== config.getApiUrl()) return reject(new Error('GROUP_MEMBERSHIP_SESSION_CHANGED'))
        if (response.statusCode >= 200 && response.statusCode < 300 && (payload?.errCode === 0 || payload?.errCode === '0')) {
          resolve(payload.data)
        } else {
          const error = new Error('GROUP_MEMBERSHIP_UNAVAILABLE')
          error.code = payload?.errCode || response.statusCode
          reject(error)
        }
      },
      fail: reject,
    })
  })
  let result = await fetchIDs(0)
  // An equal-hash response intentionally omits IDs. A different hash forces
  // the full result; never mistake the omitted list for an empty membership.
  if (result?.equal === true) result = await fetchIDs(1)
  if (result?.equal === false && result.groupIDs === null) result = { ...result, groupIDs: [] }
  if (result?.equal !== false || !Array.isArray(result?.groupIDs)
    || !result.groupIDs.every((id) => typeof id === 'string' && id.trim().length > 0)) throw new Error('GROUP_MEMBERSHIP_UNAVAILABLE')
  return result.groupIDs.includes(groupID)
}

export function getGroupMessageReadStatus({ conversationID, groupID, seq }) {
  const owner=getIMUserID(),session=getAuthSessionID(),token=getIMToken()
  const current=()=>Boolean(owner&&token)&&getIMUserID()===owner&&getAuthSessionID()===session&&getIMToken()===token
  return config.initializeRuntimeOrigin().then(() => new Promise((resolve, reject) => {
    if(!current())return reject(new Error('登录状态已改变，请重新进入聊天'))
    const origin=config.getApiUrl()
    uni.request({
      url: `${origin}/msg/get_group_message_read_status`,
      method: 'POST',
      data: { conversationID, groupID, seq },
      header: {
        'Content-Type': 'application/json',
        token,
        operationID: operationID(),
      },
      timeout: 15000,
      success(response) {
        if(!current()||origin!==config.getApiUrl())return reject(new Error('登录或线路已改变，请重新进入聊天'))
        const payload = response.data && typeof response.data === 'object' ? response.data : {}
        if (response.statusCode >= 200 && response.statusCode < 300 && Number(payload.errCode) === 0) {
          resolve(payload.data || {})
          return
        }
        const error = new Error(payload.errMsg || `获取消息阅读情况失败（HTTP ${response.statusCode}）`)
        error.code = payload.errCode || response.statusCode
        reject(error)
      },
      fail: reject,
    })
  }))
}
