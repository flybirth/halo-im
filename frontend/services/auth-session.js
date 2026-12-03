import config from '../config/index.js'
import {
  getRefreshToken,
  getClientDeviceID,
  getIMUserID,
  getAuthSessionID,
  setAuthSession,
  setBusinessToken,
  setIMToken,
  setIMUserID,
  setUserID,
  setUserInfo,
} from '../utils/storage.js'
import { getOpenIMPlatformID } from '../utils/platform.js'

let refreshPromise = null
let refreshForcesIMToken = false
let refreshIdentity = ''
const currentRefreshIdentity = () => `${getIMUserID()}|${getAuthSessionID()}|${getRefreshToken()}`

export function saveAuthPayload(data = {}) {
  if (data.token) setBusinessToken(data.token)
  if (data.im_token) setIMToken(data.im_token)
  if (data.user_id) setIMUserID(data.user_id)
  if (data.id) setUserID(data.id)
  const { token, im_token, refresh_token, ...userInfo } = data
  setUserInfo(userInfo)
  setAuthSession(data)
}

export function refreshSession({ forceIMToken = false } = {}) {
  const identity = currentRefreshIdentity()
  const owner = getIMUserID(), session = getAuthSessionID()
  if (refreshPromise && refreshIdentity === identity) {
    if (!forceIMToken || refreshForcesIMToken) return refreshPromise
    return refreshPromise.then(() => {
      if (owner !== getIMUserID() || session !== getAuthSessionID()) throw Object.assign(new Error('登录状态已改变'), { authSessionSuperseded: true, authSessionInvalid: false })
      return refreshSession({ forceIMToken: true })
    })
  }
  refreshIdentity = identity
  refreshForcesIMToken = Boolean(forceIMToken)
  const pending = performRefresh({ forceIMToken, identity }).finally(() => {
    if (refreshPromise === pending) { refreshPromise = null; refreshForcesIMToken = false; refreshIdentity = '' }
  })
  refreshPromise = pending
  return pending
}

async function performRefresh({ forceIMToken = false, identity } = {}) {
  const check = () => {
    if (currentRefreshIdentity() === identity) return
    const error = new Error('登录状态已改变，此次连接恢复已停止')
    error.authSessionSuperseded = true
    error.authSessionInvalid = false
    throw error
  }
  check()
  const refreshToken = getRefreshToken()
  if (!refreshToken) {
    const error = new Error('REFRESH_TOKEN_MISSING')
    error.authSessionInvalid = true
    throw error
  }
  await config.initializeRuntimeOrigin()
  check()
  const data = await new Promise((resolve, reject) => {
    uni.request({
      url: config.getBusinessUrl() + '/front/api/auth/refresh',
      method: 'POST',
      data: {
        refresh_token: refreshToken,
        platform_id: getOpenIMPlatformID(),
        device_id: getClientDeviceID(),
        force_im_token: Boolean(forceIMToken),
      },
      header: { 'Content-Type': 'application/json' },
      timeout: 15000,
      success(response) {
        const body = response.data
        if (Number(response.statusCode) >= 200 && Number(response.statusCode) < 300 && body?.code === 0 && body?.data?.token) {
          resolve(body.data)
          return
        }
        const error = new Error(body?.msg || '登录会话刷新失败')
        error.statusCode = Number(response.statusCode || 0)
        // Only an explicit 401 proves that the durable refresh session is no
        // longer valid. Gateway and server failures must not erase a user's
        // still-valid local login state.
        error.authSessionInvalid = error.statusCode === 401 || body?.code === 401
        reject(error)
      },
      fail(error) {
        // Transport failures provide no evidence that the refresh token was
        // expired or revoked. Keep it so a later foreground attempt can retry.
        if (error && typeof error === 'object') error.authSessionInvalid = false
        reject(error)
      },
    })
  }).catch(error => { check(); throw error })
  check()
  if (data.user_id && String(data.user_id) !== String(getIMUserID())) throw Object.assign(new Error('登录状态验证不一致'), { authSessionSuperseded: true, authSessionInvalid: false })
  saveAuthPayload(data)
  return data
}
