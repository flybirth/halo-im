export const HALO_SHELL_FLAG = 'HaloNativeShell'
export const HALO_SHELL_SESSION = 'HaloNativeSession'
export const HALO_SHELL_TABS = Object.freeze({
  messages: '/pages/conversation/list/index',
  contact: '/pages/contact/index/index',
  discover: '/pages/discover/index/index',
  profile: '/pages/profile/index/index',
})
export const HALO_SHELL_TAB_ACTIONS = Object.freeze(Object.keys(HALO_SHELL_TABS))

let installed = false
let lastConversation = null

export function isHaloShell(location, storage) {
  try {
    if ((storage ?? globalThis.sessionStorage)?.getItem(HALO_SHELL_FLAG) === '1') return true
  } catch { /* Storage can be disabled. */ }
  try {
    const href = String(location?.href || globalThis.location?.href || '')
    return new URL(href, 'https://halo.invalid').searchParams.get('halo_shell') === '1'
  } catch {
    return false
  }
}

export function rememberHaloShell(location, storage) {
  if (!isHaloShell(location, storage)) return false
  try { (storage ?? globalThis.sessionStorage)?.setItem(HALO_SHELL_FLAG, '1') } catch { /* Storage can be disabled. */ }
  return true
}

export function haloShellTabPath(tab) {
  return HALO_SHELL_TABS[tab] || HALO_SHELL_TABS.contact
}

export function classifyHaloShellUrl(url) {
  const path = String(url || '').split('?')[0].replace(/^#/, '')
  if (/\/pages\/conversation\/chat(?:\/index)?\/?$/.test(path)) return 'openChat'
  if (/\/pages\/call\/index\/?$/.test(path)) return 'startCall'
  if (/\/pages\/conversation\/list(?:\/index)?\/?$/.test(path)) return 'messages'
  if (/\/pages\/contact\/index(?:\/index)?\/?$/.test(path)) return 'contact'
  if (/\/pages\/discover\/index(?:\/index)?\/?$/.test(path)) return 'discover'
  if (/\/pages\/profile\/index(?:\/index)?\/?$/.test(path)) return 'profile'
  if (/\/pages\/login\//.test(path) || /\/pages\/desktop\/index\/?$/.test(path)) return 'logout'
  return ''
}

export function haloShellShowsTabBar(action) {
  return HALO_SHELL_TAB_ACTIONS.includes(action)
}

export function applyHaloNativeSession(session, storageApi) {
  if (!session?.token || !session?.user_id) return false
  const put = (key, value) => {
    if (value === undefined || value === null || value === '') return
    storageApi?.setStorageSync?.(key, value)
  }
  put('BusinessToken', session.token)
  put('IMToken', session.im_token)
  put('IMUserID', session.user_id)
  put('UserId', session.user_id)
  put('RefreshToken', session.refresh_token)
  if (session.session_id) put('AuthSessionId', session.session_id)
  if (session.user_info) put('UserInfo', session.user_info)
  const now = Date.now()
  if (Number(session.access_expires_in) > 0) put('AccessExpiresAt', now + Number(session.access_expires_in) * 1000)
  if (Number(session.refresh_expires_in) > 0) put('RefreshExpiresAt', now + Number(session.refresh_expires_in) * 1000)
  storageApi?.$emit?.('im-hb:auth-state')
  return true
}

export function rememberHaloConversation(conversation) {
  if (!conversation) return
  lastConversation = {
    conversationID: String(conversation.conversationID || ''),
    userID: String(conversation.userID || ''),
    groupID: String(conversation.groupID || ''),
    sessionType: Number(conversation.conversationType || conversation.sessionType || 0),
    showName: String(conversation.showName || conversation.nickname || ''),
    faceURL: String(conversation.faceURL || ''),
  }
}

export function postHaloShell(message, bridge = globalThis.HaloShell) {
  try {
    bridge?.postMessage(JSON.stringify(message))
    return true
  } catch {
    return false
  }
}

export function handoffHaloShellCall(target, type) {
  if (!isHaloShell()) return false
  return postHaloShell({
    type: 'startCall',
    userID: String(target?.userID || ''),
    name: String(target?.nickname || target?.userID || ''),
    avatar: String(target?.faceURL || ''),
    video: type === 'c100',
  })
}

export function handoffHaloShellLogout() {
  if (!isHaloShell()) return false
  return postHaloShell({ type: 'logout' })
}

export function requestHaloPhoneContacts() {
  if (!isHaloShell()) return false
  return postHaloShell({ type: 'phoneContacts' })
}

export function requestHaloOpenSettings() {
  if (!isHaloShell()) return false
  return postHaloShell({ type: 'openSettings' })
}

export function hideHaloShellChrome(documentRef = globalThis.document, uni = globalThis.uni) {
  try {
    if (documentRef?.querySelector?.('style[data-halo-shell="1"]')) {
      /* already injected */
    } else if (documentRef?.documentElement) {
      const style = documentRef.createElement('style')
      style.setAttribute('data-halo-shell', '1')
      style.textContent = 'uni-tabbar,.uni-tabbar,.uni-tabbar-bottom,.uni-placeholder{display:none!important;height:0!important;}'
      documentRef.documentElement.appendChild(style)
    }
  } catch { /* Document can be missing in tests. */ }
  try { uni?.hideTabBar?.({ animation: false }) } catch { /* Tab bar is optional in WebView. */ }
}

export function installHaloShellNavigation({
  uni = globalThis.uni,
  post = postHaloShell,
  conversation = () => lastConversation,
} = {}) {
  if (!uni) return false
  const intercept = (method) => {
    const original = uni[method]
    if (typeof original !== 'function' || original.__haloShell) return
    const wrapped = (options = {}) => {
      const action = classifyHaloShellUrl(options.url)
      if (action === 'logout') {
        post({ type: 'logout' })
        options.success?.({ errMsg: 'halo-shell:native-logout' })
        return
      }
      if (haloShellShowsTabBar(action)) {
        post({ type: 'nativeTab', tab: action })
        post({ type: 'chrome', tabBar: true })
        return original.call(uni, options)
      }
      post({ type: 'chrome', tabBar: false })
      return original.call(uni, options)
    }
    wrapped.__haloShell = true
    uni[method] = wrapped
  }
  intercept('navigateTo')
  intercept('redirectTo')
  intercept('reLaunch')
  intercept('switchTab')
  return true
}

function readStoredNativeSession(storage) {
  try {
    const raw = (storage ?? globalThis.sessionStorage)?.getItem(HALO_SHELL_SESSION)
    if (!raw) return null
    const session = JSON.parse(raw)
    return session && typeof session === 'object' ? session : null
  } catch {
    return null
  }
}

export function applyStoredHaloNativeSession(storageApi = globalThis.uni, storage) {
  return applyHaloNativeSession(readStoredNativeSession(storage), storageApi)
}

export function ensureHaloNativeSession({
  storageApi = globalThis.uni,
  storage,
  waitMs = 1500,
  target = globalThis,
} = {}) {
  if (!isHaloShell(target.location, storage)) return Promise.resolve(false)
  rememberHaloShell(target.location, storage)
  if (applyStoredHaloNativeSession(storageApi, storage)) return Promise.resolve(true)
  return new Promise((resolve) => {
    let settled = false
    const finish = () => {
      if (settled) return
      settled = true
      try { target.removeEventListener?.('halo:native-session', onSession) } catch {}
      resolve(applyStoredHaloNativeSession(storageApi, storage))
    }
    const onSession = (event) => {
      applyHaloNativeSession(event?.detail, storageApi)
      finish()
    }
    try { target.addEventListener?.('halo:native-session', onSession) } catch {}
    setTimeout(finish, waitMs)
  })
}

export function setupHaloShell({
  location = globalThis.location,
  storage,
  uni = globalThis.uni,
  documentRef = globalThis.document,
} = {}) {
  if (!rememberHaloShell(location, storage)) return false
  if (installed) {
    hideHaloShellChrome(documentRef, uni)
    return true
  }
  installed = true
  hideHaloShellChrome(documentRef, uni)
  installHaloShellNavigation({ uni })
  applyStoredHaloNativeSession(uni, storage)
  try {
    globalThis.addEventListener?.('halo:native-session', (event) => {
      applyHaloNativeSession(event?.detail, uni)
    })
    globalThis.addEventListener?.('halo:conversation', (event) => {
      rememberHaloConversation(event?.detail)
    })
    globalThis.addEventListener?.('hashchange', () => {
      const action = classifyHaloShellUrl(globalThis.location?.hash || '')
      if (haloShellShowsTabBar(action)) postHaloShell({ type: 'nativeTab', tab: action })
      postHaloShell({ type: 'chrome', tabBar: haloShellShowsTabBar(action) })
    })
  } catch { /* Listeners are optional in tests. */ }
  try {
    globalThis.haloHandoffLogout = handoffHaloShellLogout
  } catch { /* Global assignment can be frozen. */ }
  return true
}
