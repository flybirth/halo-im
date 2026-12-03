import config from '../config/index.js'
import { getBusinessToken, getIMUserID, getAuthSessionID } from '../utils/storage.js'
import { logoutSDK } from '@/composables/useIMSDK.js'
import { exitExpiredSession } from '../utils/sessionExit.js'
import { refreshSession } from '../services/auth-session.js'
/**
 * 封装 uni.request，自动携带 BusinessToken
 */
function request(options) {
  const owner = getIMUserID(), session = getAuthSessionID()
  const current = () => getIMUserID() === owner && getAuthSessionID() === session
  return performRequest(options, false, current)
}

function supersededRequest() {
  const error = new Error('登录状态已改变，此操作已停止')
  error.authSessionSuperseded = true
  return error
}

function performRequest(options, authRetried, current) {
  return config.initializeRuntimeOrigin().then(() => new Promise((resolve, reject) => {
    if (!current()) { reject(supersededRequest()); return }
    const token = getBusinessToken()
    const headers = {
      'Content-Type': 'application/json',
      ...(options.headers || {}),
    }
    if (token) {
      headers['Authorization'] = `Bearer ${token}`
    }

    const method = options.method || 'GET'
    const origin = config.getBusinessUrl()
    if (!origin) {
      const error = new Error('网络服务尚未就绪，请稍后重试')
      error.errMsg = error.message
      reject(error)
      return
    }
    const requestUrl = origin + options.url

    const reportRequestError = (details = {}) => {
      const record = {
        time: new Date().toISOString(),
        method,
        url: requestUrl,
        origin,
        route: options.url,
        ...details,
      }
      try { uni.setStorageSync('LastBusinessRequestError', record) } catch {}
      console.error('[BusinessRequest] failed:', record)
    }

    uni.request({
      url: requestUrl,
      method,
      data: options.data || {},
      header: headers,
      timeout: options.timeout || 15000,
      async success(res) {
        if (!current()) { reject(supersededRequest()); return }
        const data = res.data
        const statusCode = Number(res.statusCode || 0)
        const responseType = Array.isArray(data) ? 'array' : typeof data
        if (statusCode < 200 || statusCode >= 300) {
          reportRequestError({
            statusCode,
            responseType,
            errMsg: `HTTP ${statusCode}`,
          })
          if (statusCode === 401) {
            if (options.ignoreAuthExpired) {
              const error = new Error(data?.msg || '登录状态暂时无法验证')
              error.statusCode = statusCode
              error.response = data
              error.msgKey = data?.msg_key
              reject(error)
              return
            }
            if (!options.ignoreAuthExpired && !authRetried) {
              try {
                await refreshSession()
                if (!current()) { reject(supersededRequest()); return }
                resolve(await performRequest(options, true, current))
                return
              } catch (refreshError) {
                if (!current()) { reject(supersededRequest()); return }
                if (!refreshError?.authSessionInvalid) {
                  reject(refreshError || new Error('登录状态暂时无法验证'))
                  return
                }
              }
            }
            void logoutSDK()
            exitExpiredSession('登录状态已过期，请重新登录')
            const error = new Error(data?.msg || '登录状态已过期，请重新登录')
            error.statusCode = statusCode
            error.response = data
            error.msgKey = data?.msg_key
            reject(error)
            return
          }
          if (!options.silent) {
            uni.showToast({
              title: statusCode ? `服务异常(${statusCode})` : '服务响应异常',
              icon: 'none',
              duration: 2000,
            })
          }
          const error = new Error(`HTTP ${statusCode || 'unknown'}`)
          error.statusCode = statusCode
          error.response = data
          reject(error)
          return
        }
        if (!data || typeof data !== 'object' || Array.isArray(data)) {
          reportRequestError({
            statusCode,
            responseType,
            errMsg: 'Invalid business response',
          })
          if (!options.silent) {
            uni.showToast({
              title: '服务响应异常',
              icon: 'none',
              duration: 2000,
            })
          }
          const error = new Error('Invalid business response')
          error.statusCode = statusCode
          error.response = data
          reject(error)
          return
        }
        if (data.code === 0) {
          resolve(data)
        } else if (data.code === 401) {
          const error = new Error(data.msg || '登录状态已过期，请重新登录')
          error.code = data.code
          error.data = data.data
          error.msgKey = data.msg_key
          if (!options.ignoreAuthExpired) {
            if (!authRetried) {
              try {
                await refreshSession()
                if (!current()) { reject(supersededRequest()); return }
                resolve(await performRequest(options, true, current))
                return
              } catch (refreshError) {
                if (!current()) { reject(supersededRequest()); return }
                if (!refreshError?.authSessionInvalid) {
                  reject(refreshError || new Error('登录状态暂时无法验证'))
                  return
                }
              }
            }
            void logoutSDK()
            exitExpiredSession('登录状态已过期，请重新登录')
          }
          reject(error)
        } else {
          if (!options.silent) {
            uni.showToast({
              title: data.msg || '请求失败',
              icon: 'none',
              duration: 2000,
            })
          }
          const error = new Error(data.msg || '请求失败')
          error.code = data.code
          error.data = data.data
          error.msgKey = data.msg_key
          reject(error)
        }
      },
      fail(err) {
        if (!current()) { reject(supersededRequest()); return }
        reportRequestError({
          statusCode: Number(err?.statusCode || 0),
          errMsg: String(err?.errMsg || err?.message || err || 'request failed'),
        })
        if (!options.silent) {
          uni.showToast({
            title: '网络异常',
            icon: 'none',
            duration: 2000,
          })
        }
        reject(err)
      },
    })
  }))
}

export function get(url, data = {}, options = {}) {
  return request({ ...options, url, method: 'GET', data })
}

export function post(url, data = {}, options = {}) {
  return request({ ...options, url, method: 'POST', data })
}

export default request
