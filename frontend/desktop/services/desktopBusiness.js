// Desktop-only transport. Pin every request to the initiating login session.
// In particular, a late 401 must not log out a subsequently signed-in account.
export function desktopBusinessError(error, fallback = '操作未完成，请稍后重试') {
  if (error?.stale) return '账号状态已变化，请重新打开此页面'
  if (error?.name === 'AbortError') return '请求超时，请检查网络后重试'
  if (Number(error?.status) === 401 || Number(error?.code) === 401) return '登录状态暂时无法验证，请重新连接后重试'
  if (Number(error?.status) === 403) return '当前账号没有此操作权限'
  if (Number(error?.status) >= 500) return '服务暂时不可用，请稍后重试'
  return error?.userMessage || fallback
}

export function createDesktopBusinessClient({ getIdentity, getToken, initialize, getOrigin, fetch: fetcher = globalThis.fetch, timeout = 15000 }) {
  let disposed = false
  const controllers = new Set()
  async function request(path, data = {}, method = 'GET', multipart = false) {
    if (!/^\/front\/api\/[A-Za-z0-9_/-]+$/.test(path)) throw new Error('Invalid business route')
    const identity = getIdentity(), token = getToken()
    const current = () => !disposed && Boolean(identity) && identity === getIdentity()
    const check = () => { if (!current()) { const error = new Error('stale'); error.stale = true; throw error } }
    check()
    await initialize()
    check()
    const origin = new URL(getOrigin())
    if (!['http:', 'https:'].includes(origin.protocol) || origin.username || origin.password) throw new Error('Invalid business origin')
    const url = new URL(origin.href.replace(/\/$/, '') + path)
    if (method === 'GET') for (const [key, value] of Object.entries(data)) if (value !== undefined && value !== null) url.searchParams.set(key, String(value))
    const controller = new AbortController()
    controllers.add(controller)
    const timer = setTimeout(() => controller.abort(), timeout)
    try {
      const response = await fetcher(url.href, {
        method, signal: controller.signal, credentials: 'omit', redirect: 'error',
        headers: { Authorization: `Bearer ${token}`, ...(multipart || method === 'GET' ? {} : { 'Content-Type': 'application/json' }) },
        ...(method === 'GET' ? {} : { body: multipart ? data : JSON.stringify(data) }),
      })
      check()
      let result
      try { result = await response.json() } catch { throw Object.assign(new Error('Invalid business response'), { status: response.status }) }
      check()
      if (!response.ok || !result || typeof result !== 'object' || result.code !== 0) throw Object.assign(new Error('Business request failed'), { status: response.status, code: result?.code })
      return result
    } finally { clearTimeout(timer); controllers.delete(controller) }
  }
  return {
    get: (path, data) => request(path, data),
    post: (path, data) => request(path, data, 'POST'),
    upload: (path, file, fields = {}) => { const form = new FormData(); form.append('file', file, file.name); for (const [key, value] of Object.entries(fields)) form.append(key, String(value)); return request(path, form, 'POST', true) },
    dispose() { disposed = true; for (const controller of controllers) controller.abort(); controllers.clear() },
  }
}
