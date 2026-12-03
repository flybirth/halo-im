const preferenceKey = owner => `LinkxDesktopNotificationsV1:${encodeURIComponent(owner)}`
export function notificationPermission(environment = globalThis) {
  return environment.isSecureContext !== false && typeof environment.Notification === 'function' ? environment.Notification.permission : 'unsupported'
}
export function notificationsEnabled(owner, storage = globalThis.localStorage) {
  try { return Boolean(owner) && storage?.getItem(preferenceKey(owner)) === '1' } catch { return false }
}
export function setNotificationsEnabled(owner, value, storage = globalThis.localStorage) {
  if (!owner) return false
  try { storage.setItem(preferenceKey(owner), value ? '1' : '0'); return true } catch { return false }
}
export async function requestDesktopNotifications(environment = globalThis) {
  const status = notificationPermission(environment)
  if (status !== 'default') return status
  return environment.Notification.requestPermission()
}
export function createDesktopNotifications({ getIdentity, getOwner, getConversations, isSyncing, isForeground, onOpen, environment = globalThis, storage = environment.localStorage, now = Date.now }) {
  const identity = getIdentity(), owner = String(getOwner() || ''), shown = new Set(), open = new Set()
  let disposed = false
  const current = () => !disposed && Boolean(owner) && getIdentity() === identity && String(getOwner() || '') === owner
  return {
    receive(messages) {
      if (!current() || isSyncing() || isForeground() || notificationPermission(environment) !== 'granted' || !notificationsEnabled(owner, storage)) return
      for (const message of messages || []) {
        const id = String(message?.clientMsgID || '')
        if (!id || shown.has(id) || String(message.sendID) === owner || Number(message.contentType) >= 1000 || Number(message.contentType) === 111 || message.isRevoked) continue
        const timestamp = Number(message.sendTime || 0), milliseconds = timestamp < 1e12 ? timestamp * 1000 : timestamp
        if (!milliseconds || now() - milliseconds > 60000 || milliseconds > now() + 60000) continue
        const group = String(message.groupID || '')
        const conversation = getConversations().find(row => group ? String(row.groupID) === group : Number(row.conversationType) === 1 && String(row.userID) === String(message.sendID))
        if (!conversation || Number(conversation.recvMsgOpt || 0) !== 0) continue
        shown.add(id)
        if (shown.size > 500) shown.delete(shown.values().next().value)
        try {
          const notification = new environment.Notification('linkx', { body: '你收到了一条新消息', icon: '/static/images/linkx-logo.png', tag: `linkx:${owner}:${id}`, renotify: false })
          open.add(notification)
          notification.onclick = () => {
            notification.close(); open.delete(notification)
            if (!current()) return
            const latest = getConversations().find(row => row.conversationID === conversation.conversationID)
            if (latest) { environment.focus?.(); onOpen(latest) }
          }
          notification.onclose = () => open.delete(notification)
        } catch { /* Notifications must never break delivery. */ }
      }
    },
    clear() { for (const notification of open) notification.close(); open.clear() },
    dispose() { disposed = true; for (const notification of open) notification.close(); open.clear(); shown.clear() },
  }
}
