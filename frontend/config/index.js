// OpenIM 服务器配置
// BUSINESS_URL: PHP 后端业务接口
// API_URL: OpenIM Server API
// WS_URL: OpenIM Server WebSocket

import {
  IM_RUNTIME_HOSTS,
  normalizeRemoteRuntimeOrigins,
  selectReachableAppOrigin,
} from './runtime-origin.js'

const RUNTIME_ORIGIN_STORAGE_KEY = 'LinkxRuntimeOrigin'
const REMOTE_RUNTIME_ORIGINS_STORAGE_KEY = 'LinkxRemoteRuntimeOrigins'
// Mobile DNS/TLS setup can take longer than a normal API request, especially
// after the process has been suspended. A short probe timeout caused a
// transient timeout to clear a perfectly valid S3-published origin and turn
// all subsequent requests into `file` URLs.
const ORIGIN_PROBE_TIMEOUT_MS = 8000
const ORIGIN_PROBE_API_PATH = '/front/api/app_config'
const REMOTE_CONFIG_TIMEOUT_MS = 12000
export const APP_REMOTE_CONFIG_URL = String(import.meta.env.VITE_APP_REMOTE_CONFIG_URL || '').trim()

function getRuntimeOrigin() {
  if (typeof window === 'undefined' || !window.location) return ''
  const protocol = String(window.location.protocol || '').toLowerCase()
  if (!['http:', 'https:'].includes(protocol)) return ''
  return String(window.location.origin || '').replace(/\/$/, '')
}

function getDevelopmentOrigin() {
  if (!import.meta.env.DEV) return ''
  const value = String(import.meta.env.VITE_SERVER_ORIGIN || '').trim()
  if (!value) return ''
  try {
    const url = new URL(value)
    if (!['http:', 'https:'].includes(url.protocol)) return ''
    return url.origin
  } catch {
    return ''
  }
}

function getTrustedWebSocketUrl(value) {
  const match = String(value || '').trim().match(/^(wss?):\/\/([^/?#]+)(\/[^?#]*)?(\?[^#]*)?(#.*)?$/i)
  if (!match) return ''
  const hostname = match[2].split('@').pop().split(':')[0].toLowerCase()
  if (!IM_RUNTIME_HOSTS.has(hostname)) return ''
  return `${match[1].toLowerCase()}://${match[2]}${match[3] || ''}${match[4] || ''}${match[5] || ''}`.replace(/\/$/, '')
}

let runtimeOrigin = getDevelopmentOrigin() || getRuntimeOrigin()
let useDevelopmentProxy = false
// #ifdef H5
useDevelopmentProxy = import.meta.env.DEV
// #endif
// Keep REST same-origin for the Vite proxy, but provide an absolute origin:
// the request guard and OpenIM SDK cannot use an empty service address.
const businessOrigin = useDevelopmentProxy ? getRuntimeOrigin() : runtimeOrigin
const openIMApiOrigin = useDevelopmentProxy ? getRuntimeOrigin() : runtimeOrigin
let runtimeOriginPromise = null

function normalizeRemoteConfigUrl(value = '') {
  const normalized = String(value || '').trim()
  const match = normalized.match(/^https:\/\/([^/?#]+)(?:[/?][^#]*)?$/i)
  if (!match || match[1].includes('@')) return ''
  if (!/^[a-z0-9.-]+(?::\d{1,5})?$/i.test(match[1])) return ''
  return normalized
}

function parseRemoteConfigPayload(payload) {
  if (typeof payload !== 'string') return payload
  try {
    return JSON.parse(payload)
  } catch {
    return null
  }
}

function readCachedRemoteOrigins(configUrl) {
  try {
    const cached = uni.getStorageSync(REMOTE_RUNTIME_ORIGINS_STORAGE_KEY)
    const value = typeof cached === 'string' ? JSON.parse(cached) : cached
    if (!value || value.configUrl !== configUrl) return []
    return normalizeRemoteRuntimeOrigins(value.domains)
  } catch {
    return []
  }
}

function cacheRemoteOrigins(configUrl, domains) {
  try {
    uni.setStorageSync(REMOTE_RUNTIME_ORIGINS_STORAGE_KEY, {
      configUrl,
      domains,
      updatedAt: Date.now(),
    })
  } catch {}
}

function fetchRemoteRuntimeOrigins(configUrl) {
  return new Promise((resolve, reject) => {
    const separator = configUrl.includes('?') ? '&' : '?'
    uni.request({
      url: `${configUrl}${separator}_linkx_ts=${Date.now()}`,
      method: 'GET',
      timeout: REMOTE_CONFIG_TIMEOUT_MS,
      header: {
        'Cache-Control': 'no-cache',
      },
      success: (response) => {
        if (response.statusCode < 200 || response.statusCode >= 300) {
          reject(new Error(`Remote runtime config returned HTTP ${response.statusCode}`))
          return
        }
        const domains = normalizeRemoteRuntimeOrigins(parseRemoteConfigPayload(response.data))
        if (domains.length === 0) {
          reject(new Error('Remote runtime config has no valid HTTPS domains'))
          return
        }
        resolve(domains)
      },
      fail: reject,
    })
  })
}

function delay(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms))
}

async function loadRemoteRuntimeOrigins() {
  const configUrl = normalizeRemoteConfigUrl(APP_REMOTE_CONFIG_URL)
  if (!configUrl) {
    console.info('[RuntimeOrigin] remote config URL is unavailable in this runtime')
    return []
  }

  let lastError = null
  for (let attempt = 0; attempt < 3; attempt += 1) {
    try {
      const domains = await fetchRemoteRuntimeOrigins(configUrl)
      cacheRemoteOrigins(configUrl, domains)
      console.info('[RuntimeOrigin] S3 candidates loaded:', domains)
      return domains
    } catch (error) {
      lastError = error
      console.warn('[RuntimeOrigin] remote config attempt failed:', { attempt: attempt + 1, error })
      if (attempt < 2) await delay(800 * (attempt + 1))
    }
  }
  const cached = readCachedRemoteOrigins(configUrl)
  if (cached.length) {
    console.warn('[RuntimeOrigin] using cached S3 origins after fetch failure')
    return cached
  }
  console.warn('[RuntimeOrigin] remote config unavailable; no runtime origins loaded:', lastError)
  return []
}

function probeRuntimeOrigin(origin) {
  return new Promise((resolve) => {
    const probeUrl = `${origin}${ORIGIN_PROBE_API_PATH}?_linkx_probe=${Date.now()}`
    uni.request({
      url: probeUrl,
      method: 'GET',
      timeout: ORIGIN_PROBE_TIMEOUT_MS,
      header: {
        'Cache-Control': 'no-cache',
      },
      success: (response) => {
        const data = parseRemoteConfigPayload(response.data)
        const statusCode = Number(response.statusCode || 0)
        const reachable = statusCode >= 200
          && statusCode < 300
          && data !== null
          && typeof data === 'object'
          && Number(data.code) === 0
		console.log('reachable:', reachable)
        console.debug('[RuntimeOrigin] probe result:', {
          origin,
          url: probeUrl,
          statusCode,
          responseCode: data && typeof data === 'object' ? Number(data.code) : null,
          reachable,
        })
        resolve(reachable)
      },
      fail: (error) => {
        console.warn('[RuntimeOrigin] probe failed:', {
          origin,
          url: probeUrl,
          errMsg: String(error?.errMsg || error?.message || error || 'unknown error'),
        })
        resolve(false)
      },
    })
  })
}

function applyRuntimeOrigin(origin) {
  runtimeOrigin = origin
  config.BUSINESS_URL = useDevelopmentProxy ? getRuntimeOrigin() : origin
  config.API_URL = useDevelopmentProxy ? getRuntimeOrigin() : origin
  config.WS_URL = `${origin.replace(/^http/, 'ws')}/ws`
}

export function initializeRuntimeOrigin() {
  let isNativeApp = false
  // #ifdef APP-PLUS
  isNativeApp = true
  // #endif
  if (!isNativeApp || useDevelopmentProxy) return Promise.resolve(runtimeOrigin)
  if (runtimeOriginPromise) return runtimeOriginPromise

  runtimeOriginPromise = (async () => {
    let storedOrigin = ''
    try {
      storedOrigin = uni.getStorageSync(RUNTIME_ORIGIN_STORAGE_KEY) || ''
    } catch {}
    const configUrl = normalizeRemoteConfigUrl(APP_REMOTE_CONFIG_URL)
    const cachedRemoteOrigins = configUrl ? readCachedRemoteOrigins(configUrl) : []
    // Refresh S3 before selecting an origin so a stale cached address cannot
    // be used after it has been removed from the remote list. Cached entries
    // are only a priority hint when they are present in the fresh S3 list.
    const remoteOriginsPromise = loadRemoteRuntimeOrigins()
    const initialRemoteOrigins = await remoteOriginsPromise
    const reachableOrigin = await selectReachableAppOrigin({
      storedOrigin,
      currentOrigin: runtimeOrigin,
      remoteOrigins: initialRemoteOrigins,
      probe: probeRuntimeOrigin,
    })
    // A probe is only an availability hint. If the device times out during
    // DNS/TLS startup, keep using a domain that S3 just published instead of
    // clearing the API origin. This preserves a recoverable network request;
    // it never reintroduces a stale or bundled domain.
    const cachedPublishedOrigin = normalizeRemoteRuntimeOrigins(initialRemoteOrigins)
      .find((origin) => origin === storedOrigin) || ''
    const selectedOrigin = reachableOrigin || cachedPublishedOrigin || initialRemoteOrigins[0] || ''
    if (!selectedOrigin) {
      runtimeOriginPromise = null
      console.error('[RuntimeOrigin] no reachable S3 candidate; login will retry origin discovery')
      return ''
    }
    if (!reachableOrigin) {
      console.warn('[RuntimeOrigin] probe unavailable; using S3-published candidate:', selectedOrigin)
    }
    console.info('[RuntimeOrigin] selected origin:', {
      origin: selectedOrigin,
      source: initialRemoteOrigins.includes(selectedOrigin)
        ? (cachedRemoteOrigins.includes(selectedOrigin) ? 's3-cache' : 's3')
        : 'fast-path',
    })
    applyRuntimeOrigin(selectedOrigin)
    try {
      uni.setStorageSync(RUNTIME_ORIGIN_STORAGE_KEY, selectedOrigin)
    } catch {}
    return selectedOrigin
  })()
  return runtimeOriginPromise
}

const config = {
  // PHP 后端地址（通过 Nginx 代理）
  BUSINESS_URL: businessOrigin,

  // OpenIM Server（通过 Nginx 代理）
  API_URL: openIMApiOrigin,
  WS_URL: `${runtimeOrigin.replace(/^http/, 'ws')}/ws`,

  // 生产环境固定使用当前工程地址，禁止旧浏览器缓存覆盖到其他系统。
  getBusinessUrl() {
    return this.BUSINESS_URL
  },
  getApiUrl() {
    return this.API_URL
  },
  getWsUrl() {
    return this.WS_URL
  },
  initializeRuntimeOrigin,
  getLiveKitUrl(fallback = '') {
    const defaultURL = `${runtimeOrigin.replace(/^http/, 'ws')}/livekit`
    if (!fallback || typeof fallback !== 'string') return defaultURL
    if (fallback.startsWith('/')) return `${runtimeOrigin.replace(/^http/, 'ws')}${fallback}`.replace(/\/$/, '')
    return getTrustedWebSocketUrl(fallback) || defaultURL
  },
  resolveMediaUrl(value = '') {
    if (!value || typeof value !== 'string') return value
    if (value.startsWith('/')) {
      const isFirstPartyMedia = value.startsWith('/object/')
        || value.startsWith('/uploads/')
        || value === '/front/api/media/avatar'
        || value.startsWith('/front/api/media/avatar?')
      return isFirstPartyMedia ? `${runtimeOrigin}${value}` : value
    }
    try {
      const parsed = new URL(value)
      if (!IM_RUNTIME_HOSTS.has(parsed.hostname.toLowerCase())) return value
      const isFirstPartyMedia = parsed.pathname.startsWith('/object/')
        || parsed.pathname.startsWith('/uploads/')
        || parsed.pathname === '/front/api/media/avatar'
      if (!isFirstPartyMedia) return value
      return `${runtimeOrigin}${parsed.pathname}${parsed.search}${parsed.hash}`
    } catch {
      return value
    }
  },
}

export default config
