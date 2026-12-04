// Token 和认证信息本地存储管理

import { clearUnreadBadge } from './appBadge.js'

const KEYS = {
  BUSINESS_TOKEN: 'BusinessToken',  // PHP JWT Token
  IM_TOKEN: 'IMToken',              // OpenIM Token
  IM_USER_ID: 'IMUserID',           // OpenIM 用户 ID
  USER_INFO: 'UserInfo',            // 用户基本信息
  USER_ID: 'UserId',
  REFRESH_TOKEN: 'RefreshToken',
  AUTH_SESSION_ID: 'AuthSessionId',
  ACCESS_EXPIRES_AT: 'AccessExpiresAt',
  REFRESH_EXPIRES_AT: 'RefreshExpiresAt',
  CLIENT_DEVICE_ID: 'ClientDeviceId',
  APP_CONFIG: 'AppConfig',
  ATTACHMENT_CACHE_INDEX: 'LinkxAttachmentCacheIndexV1',
}

// Business Token (PHP JWT)
export function getBusinessToken() {
  return uni.getStorageSync(KEYS.BUSINESS_TOKEN) || ''
}

export function setBusinessToken(token) {
  uni.setStorageSync(KEYS.BUSINESS_TOKEN, token)
}

export function getRefreshToken() {
  return uni.getStorageSync(KEYS.REFRESH_TOKEN) || ''
}

export function getAuthSessionID() {
  return uni.getStorageSync(KEYS.AUTH_SESSION_ID) || ''
}

export function shouldRefreshAccessToken(skewMs = 5 * 60 * 1000) {
  const expiresAt = Number(uni.getStorageSync(KEYS.ACCESS_EXPIRES_AT) || 0)
  return expiresAt > 0 && expiresAt <= Date.now() + skewMs
}

export function getClientDeviceID() {
  let value = String(uni.getStorageSync(KEYS.CLIENT_DEVICE_ID) || '')
  if (value) return value
  value = `linkx_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 14)}`
  uni.setStorageSync(KEYS.CLIENT_DEVICE_ID, value)
  return value
}

export function setAuthSession(data = {}) {
  if (data.refresh_token) uni.setStorageSync(KEYS.REFRESH_TOKEN, data.refresh_token)
  if (data.session_id) uni.setStorageSync(KEYS.AUTH_SESSION_ID, data.session_id)
  const now = Date.now()
  if (Number(data.access_expires_in) > 0) {
    uni.setStorageSync(KEYS.ACCESS_EXPIRES_AT, now + Number(data.access_expires_in) * 1000)
  }
  if (Number(data.refresh_expires_in) > 0) {
    uni.setStorageSync(KEYS.REFRESH_EXPIRES_AT, now + Number(data.refresh_expires_in) * 1000)
  }
  uni.$emit?.('im-hb:auth-state')
}

// IM Token
export function getIMToken() {
  return uni.getStorageSync(KEYS.IM_TOKEN) || ''
}

export function setIMToken(token) {
  uni.setStorageSync(KEYS.IM_TOKEN, token)
}

// IM User ID
export function getIMUserID() {
  return uni.getStorageSync(KEYS.IM_USER_ID) || ''
}

export function setIMUserID(id) {
  uni.setStorageSync(KEYS.IM_USER_ID, id)
}
export function getUserID() {
  return uni.getStorageSync(KEYS.USER_ID) || ''
}

export function setUserID(id) {
  uni.setStorageSync(KEYS.USER_ID, id)
}

// 用户信息缓存
export function getUserInfo() {
  return uni.getStorageSync(KEYS.USER_INFO) || null
}

export function setUserInfo(info) {
  uni.setStorageSync(KEYS.USER_INFO, info)
}

export function getAppConfig() {
  return uni.getStorageSync(KEYS.APP_CONFIG) || {}
}

export function setAppConfig(config) {
  uni.setStorageSync(KEYS.APP_CONFIG, config || {})
}

export function getCustomerServiceUserIDs() {
  const config = getAppConfig()
  const explicitID = String(config.customer_service_user_id || '').trim()
  if (explicitID) return [explicitID]
  const legacyIDs = Array.isArray(config.customer_service_user_ids) ? config.customer_service_user_ids : []
  return legacyIDs.map((id) => String(id || '').trim()).filter(Boolean)
}

export function getHiddenCustomerServiceUserIDs() {
  const canonicalIDs = getCustomerServiceUserIDs()
  const retiredIDs = getRetiredCustomerServiceUserIDs()
  return [...new Set([...canonicalIDs, ...retiredIDs])]
}

export function getRetiredCustomerServiceUserIDs() {
  const config = getAppConfig()
  const officialID = getCustomerServiceUserID()
  const hiddenIDs = Array.isArray(config.customer_service_hidden_user_ids)
    ? config.customer_service_hidden_user_ids.map((id) => String(id || '').trim()).filter(Boolean)
    : []
  return [...new Set(hiddenIDs.filter((id) => id !== officialID))]
}

export function isRetiredCustomerService(userID) {
  const value = String(userID || '').trim()
  return value !== '' && getRetiredCustomerServiceUserIDs().includes(value)
}

export function getCustomerServiceUserID() {
  return getCustomerServiceUserIDs()[0] || ''
}

export function isOfficialCustomerService(userID) {
  const officialID = getCustomerServiceUserID()
  return officialID !== '' && String(userID || '').trim() === officialID
}

// 清除所有认证信息
export function clearAuth() {
  uni.removeStorageSync(KEYS.BUSINESS_TOKEN)
  uni.removeStorageSync(KEYS.IM_TOKEN)
  uni.removeStorageSync(KEYS.IM_USER_ID)
  uni.removeStorageSync(KEYS.USER_INFO)
  uni.removeStorageSync(KEYS.USER_ID)
  uni.removeStorageSync(KEYS.REFRESH_TOKEN)
  uni.removeStorageSync(KEYS.AUTH_SESSION_ID)
  uni.removeStorageSync(KEYS.ACCESS_EXPIRES_AT)
  uni.removeStorageSync(KEYS.REFRESH_EXPIRES_AT)
  uni.$emit?.('im-hb:auth-state')
  clearUnreadBadge()
}

export function clearClientStorage() {
  const attachmentCacheIndex = uni.getStorageSync(KEYS.ATTACHMENT_CACHE_INDEX)
  try {
    uni.clearStorageSync()
    if (attachmentCacheIndex) {
      uni.setStorageSync(KEYS.ATTACHMENT_CACHE_INDEX, attachmentCacheIndex)
    }
  } catch (error) {
    console.warn('Clear uni storage error:', error)
  }

  // #ifdef H5
  try {
    if (typeof sessionStorage !== 'undefined') sessionStorage.clear()
  } catch (error) {
    console.warn('Clear session storage error:', error)
  }
  // #endif

  uni.$emit?.('im-hb:auth-state')
  clearUnreadBadge()
}

// 检查是否已登录
export function isLoggedIn() {
  // OpenIM credentials can expire independently of the durable business
  // session. A refresh token is enough to recover a missing IM token without
  // forcing the user through password login again.
  return !!(getBusinessToken() && getIMUserID() && (getIMToken() || getRefreshToken()))
}
