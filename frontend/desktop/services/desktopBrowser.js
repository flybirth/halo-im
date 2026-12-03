function safeUrl(value) {
  try { const url = new URL(String(value)); return ['http:', 'https:'].includes(url.protocol) && !url.username && !url.password ? url.href : '' } catch { return '' }
}
export function desktopBrowserTarget(input) {
  const value = String(input || '').trim()
  if (!value) throw new Error('请输入网址或搜索内容')
  if (/^[a-z][a-z0-9+.-]*:/i.test(value) || value.startsWith('//')) {
    const url = safeUrl(value)
    if (!url) throw new Error('仅支持不包含登录凭据的 HTTP/HTTPS 网页')
    return url
  }
  if (/^(?:[\w-]+\.)+[a-z]{2,}(?::\d+)?(?:[/?#].*)?$/i.test(value)) return safeUrl(`https://${value}`)
  // Preserve the original mobile/PC search provider; never attach LINKX tokens.
  return `https://www.bing.com/search?q=${encodeURIComponent(value)}`
}
export function createDesktopBrowserRecents(owner, storage = globalThis.localStorage) {
  const key = `linkx.desktop.browser-recents.v1:${encodeURIComponent(owner || '')}`
  const read = () => {
    if (!owner) return []
    try { const values = JSON.parse(storage?.getItem(key) || '[]'); return Array.isArray(values) ? [...new Set(values.map(safeUrl).filter(Boolean))].slice(0, 8) : [] } catch { return [] }
  }
  return {
    read,
    add(value) { const url = safeUrl(value); if (!owner || !url) return read(); const next = [url, ...read().filter(item => item !== url)].slice(0, 8); try { storage?.setItem(key, JSON.stringify(next)) } catch {}; return next },
    clear() { try { storage?.removeItem(key) } catch {}; return [] },
  }
}
