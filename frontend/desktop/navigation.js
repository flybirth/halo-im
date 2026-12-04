export const DESKTOP_ENTRY = '/pages/desktop/index'
export const MOBILE_LOGIN_ENTRY = '/pages/login/index'
export const MOBILE_MESSAGES_ENTRY = '/pages/conversation/list/index'

function haloShellActive(browser = globalThis) {
  try {
    if (browser.sessionStorage?.getItem('HaloNativeShell') === '1') return true
  } catch { /* Storage can be disabled. */ }
  try {
    return new URL(browser.location?.href || '', 'https://halo.invalid').searchParams.get('halo_shell') === '1'
  } catch {
    return false
  }
}

export function usesMobileLayout(browser = globalThis) {
  if (browser.LinkxIOSShell?.version === 1) return true
  if (haloShellActive(browser)) return true
  const device = browser.navigator
  return Boolean(browser.matchMedia?.('(max-width: 767px)').matches
    || /Android|iPhone|iPad|iPod|Mobile/i.test(device?.userAgent || '')
    || (device?.platform === 'MacIntel' && device.maxTouchPoints > 1))
}

export function resolveBrowserEntry(browser = globalThis) {
  const raw = String(browser.location?.hash || '').replace(/^#/, '')
  const path = raw.split('?')[0]
  const query = raw.includes('?') ? raw.slice(raw.indexOf('?')) : ''
  if (usesMobileLayout(browser)) return path === DESKTOP_ENTRY ? MOBILE_LOGIN_ENTRY + query : ''
  if (['', '/', MOBILE_LOGIN_ENTRY, MOBILE_MESSAGES_ENTRY].includes(path)) return DESKTOP_ENTRY + query
  return ''
}
export const DESKTOP_SECTIONS = Object.freeze([
  { id: 'messages', label: '消息', icon: 'reference-tab-message.png', shortcut: '1' },
  { id: 'contacts', label: '通讯录', icon: 'reference-tab-contacts.png', shortcut: '2' },
  { id: 'meetings', label: '会议', icon: 'reference-calendar-blue.png', shortcut: '3' },
  { id: 'live', label: '直播', icon: 'reference-video.png', shortcut: '4' },
  { id: 'discover', label: '发现', icon: 'reference-tab-discover.png', shortcut: '5' },
  { id: 'favorites', label: '收藏', icon: '../meeting-icons/bookmark.png', shortcut: '6' },
  { id: 'account', label: '我的', icon: 'reference-tab-profile.png', shortcut: '7' },
])

export function visibleDesktopSections(features = {}) {
  return DESKTOP_SECTIONS.filter((section) => {
    if (section.id === 'meetings') return Boolean(features.meeting)
    if (section.id === 'live') return Boolean(features.live)
    return true
  })
}

export function desktopSection(value, features = {}) {
  return visibleDesktopSections(features).some(section => section.id === value) ? value : 'messages'
}

export function isDesktopEntry(location = globalThis.location) {
  const path = String(location?.hash || '').replace(/^#/, '').split('?')[0]
  return path === DESKTOP_ENTRY
}

export function rememberDesktopClient(storage) {
  try { (storage ?? globalThis.sessionStorage)?.setItem('LinkxDesktopClientV1', '1') } catch { /* Storage can be disabled. */ }
}

export function wantsDesktopClient(location = globalThis.location, storage) {
  if (usesMobileLayout()) return false
  if (isDesktopEntry(location)) return true
  try { return (storage ?? globalThis.sessionStorage)?.getItem('LinkxDesktopClientV1') === '1' } catch { return false }
}

export function desktopIdentity({ storedOwner, sdkOwner, ready, previousOwner = '' }) {
  if (!storedOwner) return 'signed-out'
  if ((previousOwner && previousOwner !== storedOwner) || (sdkOwner && sdkOwner !== storedOwner)) return 'conflict'
  return ready && sdkOwner === storedOwner ? 'ready' : 'connecting'
}

export function desktopShortcut(event, features = {}) {
  // Never steal navigation shortcuts from an editor or an IME composition.
  if (!event.altKey || event.ctrlKey || event.metaKey || event.shiftKey || event.isComposing || event.repeat) return ''
  const target = event.target
  if (target?.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(target?.tagName || '')) return ''
  if (typeof target?.closest === 'function' && target.closest('[role="dialog"][aria-modal="true"]')) return ''
  const id = DESKTOP_SECTIONS.find(section => section.shortcut === event.key)?.id || ''
  return visibleDesktopSections(features).some(section => section.id === id) ? id : ''
}

export function safeDesktopRoute(value) {
  const url = typeof value === 'string' ? value : value?.url
  if (typeof url !== 'string' || !/^\/pages\/[A-Za-z0-9/_-]+(?:\?[^#\r\n]*)?$/.test(url)) return ''
  return url
}

export function safeContentUrl(value) {
  try {
    const url = new URL(String(value || ''))
    if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password) return ''
    return url.href
  } catch { return '' }
}

// Clipboard success must mean the browser actually completed the write.
export async function copyDesktopText(value, clipboard = globalThis.navigator?.clipboard) {
  const text = String(value || '').trim()
  if (!text) throw new Error('没有可复制的内容')
  if (!clipboard?.writeText) throw new Error('浏览器暂不支持复制，请手动选择内容复制')
  try { await clipboard.writeText(text) }
  catch { throw new Error('复制未完成，请允许剪贴板访问后重试') }
}
