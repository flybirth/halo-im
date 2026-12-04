import { bindPushClient, unbindPushClient } from '../api/push.js'
import { isIMSessionReady } from '../composables/useIMSDK.js'
import { getAuthSessionID, getIMUserID, isLoggedIn } from '../utils/storage.js'
import { handlePushClick } from './push.js'

export function setupAndroidShell({ onResume } = {}) {
  let port
  let deviceId = ''
  let enabled = false
  let identity = ''
  let token = ''
  let renewAt = 0
  let pendingClick
  let lastClick = ''
  let opening = false
  let syncing = false
  let generation = 0
  let resumeRecovery

  const send = (message) => port?.postMessage(JSON.stringify(message))
  async function synchronize() {
    if (!port) return
    const owner = isLoggedIn() ? getIMUserID() : ''
    const session = owner ? JSON.stringify([owner, getAuthSessionID()]) : ''
    if (session !== identity) {
      if (identity) send({ type: 'session', owner: '' })
      identity = session
      token = ''
      renewAt = 0
      generation++
      send({ type: 'session', owner })
    }
    if (pendingClick && owner && isIMSessionReady() && !opening && !resumeRecovery) {
      const event = pendingClick
      pendingClick = null
      lastClick = event.event_id
      opening = true
      try {
        if (event.user_id === owner) await handlePushClick({ ...event, userID: event.sender_id })
      } finally {
        send({ type: 'clicked', id: event.event_id })
        opening = false
      }
    }
    if (syncing || document.hidden) return
    if (!owner || !deviceId) return
    if (!enabled && !token) return
    syncing = true
    const epoch = generation
    try {
      if (!enabled) {
        await unbindPushClient({ platform: 'android', device_id: deviceId })
        if (epoch === generation) token = ''
      } else if (!token || Date.now() >= renewAt) {
        const response = await bindPushClient({
          platform: 'android',
          provider: 'linkx',
          device_id: deviceId,
          current_token: token,
          notification_permission: true,
        })
        if (epoch !== generation) return
        token = response?.data?.token || ''
        renewAt = Date.now() + 15 * 60 * 1000
      }
      if (token && enabled && epoch === generation) send({ type: 'bind', owner, token })
    } catch {
      // Foreground resume or the next synchronization can retry a failed bind.
    } finally {
      syncing = false
    }
  }

  let interval
  window.addEventListener('message', (message) => {
    if (message.source !== null || message.origin !== '' || message.data !== 'im-hb:shell' || !message.ports?.length) return
    port?.close()
    port = message.ports[0]
    port.onmessage = ({ data }) => {
      let message
      try { message = JSON.parse(data) } catch { return }
      if (message.type === 'state') {
        enabled = message.enabled === true
        deviceId = String(message.deviceId || '')
      } else if (message.type === 'resume' && Number(message.background_ms) >= 5000) {
        renewAt = 0
        if (!resumeRecovery && onResume) {
          resumeRecovery = Promise.resolve().then(onResume).finally(() => {
            resumeRecovery = null
            void synchronize()
          })
        }
      } else if (message.type === 'click') {
        if (message.event?.event_id && message.event.event_id !== lastClick) pendingClick = message.event
      }
      void synchronize()
    }
    if (!interval) interval = window.setInterval(synchronize, 5000)
    send({ type: 'session', owner: isLoggedIn() ? getIMUserID() : '' })
  })
  document.addEventListener('visibilitychange', synchronize)
  uni.$on('im-hb:auth-state', synchronize)
}
