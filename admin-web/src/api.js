const TOKEN_KEY = 'linkx_admin_token'

export const token = {
  get: () => sessionStorage.getItem(TOKEN_KEY) || '',
  set: (value) => value ? sessionStorage.setItem(TOKEN_KEY, value) : sessionStorage.removeItem(TOKEN_KEY),
}

function queryString(params = {}) {
  const query = new URLSearchParams()
  Object.entries(params).forEach(([key, value]) => {
    if (value !== '' && value !== null && value !== undefined) query.set(key, String(value))
  })
  const encoded = query.toString()
  return encoded ? `?${encoded}` : ''
}

export async function api(path, { method = 'GET', data = {}, signal } = {}) {
  const options = { method, signal, headers: { Accept: 'application/json' } }
  let url = path
  if (method === 'GET') url += queryString(data)
  else {
    options.headers['Content-Type'] = 'application/json'
    options.body = JSON.stringify(data)
  }
  const auth = token.get()
  if (auth) options.headers.Authorization = `Bearer ${auth}`
  const response = await fetch(url, options)
  let payload
  try { payload = await response.json() } catch { throw new Error(`服务响应异常（HTTP ${response.status}）`) }
  if (response.status === 401 || payload?.code === 401) {
    token.set('')
    window.dispatchEvent(new Event('linkx:unauthorized'))
    throw new Error(payload?.msg || '登录状态已过期')
  }
  if (!response.ok || payload?.code !== 0) throw new Error(payload?.msg || `请求失败（HTTP ${response.status}）`)
  return payload.data
}

export const get = (path, data) => api(path, { data })
export const post = (path, data) => api(path, { method: 'POST', data })

export async function uploadFile(path, file, { signal } = {}) {
  const body = new FormData()
  body.append('file', file)
  const headers = { Accept: 'application/json' }
  const auth = token.get()
  if (auth) headers.Authorization = `Bearer ${auth}`
  const response = await fetch(path, { method: 'POST', headers, body, signal })
  let payload
  try { payload = await response.json() } catch { throw new Error(`服务响应异常（HTTP ${response.status}）`) }
  if (response.status === 401 || payload?.code === 401) {
    token.set('')
    window.dispatchEvent(new Event('linkx:unauthorized'))
    throw new Error(payload?.msg || '登录状态已过期')
  }
  if (!response.ok || payload?.code !== 0) throw new Error(payload?.msg || `请求失败（HTTP ${response.status}）`)
  return payload.data
}

export function rows(value) {
  if (Array.isArray(value)) return value
  return value?.data || value?.items || []
}

export function total(value) {
  return Number(value?.total || rows(value).length || 0)
}
