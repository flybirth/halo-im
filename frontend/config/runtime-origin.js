// Runtime entry domains are supplied exclusively by the signed/public S3 JSON.
// Keep these exports for callers, but deliberately do not embed production
// domains in the bundle or provide a hard-coded fallback origin.
export const PRIMARY_ORIGIN = ''
export const APP_RUNTIME_ORIGINS = Object.freeze([])
export const IM_RUNTIME_HOSTS = new Set()

function isValidHostname(hostname) {
  const labels = String(hostname || '').split('.')
  return labels.length >= 2 && labels.every((label) => (
    label.length > 0
    && label.length <= 63
    && /^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$/.test(label)
  ))
}

export function normalizeHttpsOrigin(value = '') {
  const match = String(value || '').trim().toLowerCase().match(/^https:\/\/([^/?#]+)\/?$/)
  if (!match || match[1].includes('@')) return ''

  const authority = match[1].replace(/:443$/, '')
  if (authority.includes(':') || !isValidHostname(authority)) return ''
  return `https://${authority}`
}

export function normalizeRemoteRuntimeOrigins(payload) {
  const entries = Array.isArray(payload)
    ? payload
    : (payload && Array.isArray(payload.domains) ? payload.domains : [])

  return [...new Set(entries.map((entry) => {
    const value = typeof entry === 'string' ? entry : entry?.domain
    return normalizeHttpsOrigin(value)
  }).filter(Boolean))]
}

export function registerRuntimeOrigins(origins = []) {
  const normalized = normalizeRemoteRuntimeOrigins(origins)
  // The allowlist mirrors the latest S3 document; removed entries must not
  // remain usable through old media or WebSocket URLs.
  IM_RUNTIME_HOSTS.clear()
  normalized.forEach((origin) => {
    IM_RUNTIME_HOSTS.add(origin.slice('https://'.length))
  })
  return normalized
}

export function normalizeAppOrigin(value = '', allowedOrigins = APP_RUNTIME_ORIGINS) {
  const origin = normalizeHttpsOrigin(value)
  return origin && allowedOrigins.includes(origin) ? origin : ''
}

export function orderAppOrigins(
  storedOrigin = '',
  currentOrigin = '',
  remoteOrigins = [],
) {
  const normalizedRemoteOrigins = registerRuntimeOrigins(remoteOrigins)
  const allowedOrigins = normalizedRemoteOrigins
  const normalizedStoredOrigin = normalizeAppOrigin(storedOrigin, allowedOrigins)
  return [...new Set([
    normalizedStoredOrigin,
    normalizeAppOrigin(currentOrigin, allowedOrigins),
    ...normalizedRemoteOrigins,
  ].filter(Boolean))]
}

function firstReachable(origins, probe) {
  if (origins.length === 0) return Promise.resolve('')
  return new Promise((resolve) => {
    let pending = origins.length
    let settled = false
    origins.forEach((origin) => {
      Promise.resolve(probe(origin)).then((reachable) => {
        if (!settled && reachable) {
          settled = true
          resolve(origin)
        }
      }).catch(() => {}).finally(() => {
        pending -= 1
        if (!settled && pending === 0) resolve('')
      })
    })
  })
}

export async function selectReachableAppOrigin({
  storedOrigin = '',
  currentOrigin = '',
  remoteOrigins = [],
  probe,
} = {}) {
  const candidates = orderAppOrigins(storedOrigin, currentOrigin, remoteOrigins)
  if (typeof probe !== 'function') return candidates[0] || ''

  const normalizedRemoteOrigins = normalizeRemoteRuntimeOrigins(remoteOrigins)
  const allowedOrigins = normalizedRemoteOrigins
  // A previously successful address is trusted only while it is still
  // published by S3. There are no bundled or built-in fallback domains.
  const normalizedStoredOrigin = normalizeAppOrigin(storedOrigin, allowedOrigins)
  const cachedStoredOrigin = normalizedStoredOrigin && normalizedRemoteOrigins.includes(normalizedStoredOrigin)
    ? normalizedStoredOrigin
    : ''
  const priorityCandidates = [...new Set([
    cachedStoredOrigin,
    ...normalizedRemoteOrigins,
  ].filter(Boolean))]
  // Only S3-published entries are eligible. A stale cache is intentionally
  // ignored once it is no longer present in the remote list, and an empty
  // remote list never falls back to a bundled address.
  return await firstReachable(priorityCandidates, probe)
}
