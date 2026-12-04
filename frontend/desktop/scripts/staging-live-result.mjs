// Preserve failure evidence without retaining response bodies or credentials.
// A visible publisher is not a pass if its required business APIs are failing.
export function recordLiveApiFailure(result, response, stage) {
  if (!response.path?.startsWith('/front/api/live/')) return false
  const http = Number.isInteger(response.http) ? response.http : null
  const code = Number.isInteger(response.code) ? response.code : null
  if (!(http >= 400 || (code !== null && code !== 0))) return false
  const path = response.path.split('?')[0]
  const client = ['host', 'cohost'].includes(response.client) ? response.client : 'unknown'
  if (result.failures.some(item => item.type === 'live-api' &&
    item.client === client && item.path === path && item.http === http && item.code === code)) return false
  result.failures.push({ type: 'live-api', client, path, http, code, stage })
  return true
}
