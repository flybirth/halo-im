import { bindPushClient, unbindPushClient, updatePushPresence } from '../api/push.js'
import {
  configureAndroidPushConnection,
  consumeAndroidNotificationPayload,
  getAndroidPushCurrentCredential,
  getAndroidKeepAliveStatus,
  getAndroidPushInstallationID,
  isAndroidAppRuntime,
} from './android-keepalive.js'
import { getOneConversation, isIMSessionReady } from '../composables/useIMSDK.js'
import { SessionType } from '../config/constants.js'
import { useConversationStore } from '../store/conversation.js'
import { useCallStore } from '../store/call.js'
import { useMessageStore } from '../store/message.js'
import { getAuthSessionID, getIMUserID, getUserID, isLoggedIn } from '../utils/storage.js'
import { getVoIPDeviceToken } from './callkit.js'

const APNS_DEVICE_TOKEN_KEY = 'LinkxAPNsDeviceToken'
const APNS_PENDING_PAYLOAD_KEY = 'LinkxAPNsPendingPayload'
const PENDING_PUSH_PAYLOAD_KEY = 'LinkxPendingPushPayload'
const IOS_BUNDLE_ID = 'linkx.im.main'
let pushSetupDone = false
let syncInFlight = null
let lastBindKey = ''
let tokenRetryTimer = null
let iosRuntimeForeground = true
let iosForegroundLeaseTimer = null
let iosForegroundLeaseInFlight = null
let iosForegroundLeaseDesiredActive = true
let iosForegroundActivationTimer = null
let iosShellState = null
let iosShellUnbindingSession = null
const iosShell = () => globalThis.LinkxIOSShell?.version === 1 ? globalThis.LinkxIOSShell : null

const IOS_FOREGROUND_LEASE_REFRESH_MS = 3000

function isIOSAppPlus() {
  // #ifdef APP-PLUS
  try {
    const platform = String(uni.getSystemInfoSync?.().platform || uni.getSystemInfoSync?.().osName || '').toLowerCase()
    return typeof plus !== 'undefined' && Boolean(plus.ios) && platform.includes('ios')
  } catch {
    return typeof plus !== 'undefined' && Boolean(plus.ios)
  }
  // #endif
  // #ifndef APP-PLUS
  return false
  // #endif
}

function parsePushPayload(message) {
  const raw = message?.payload ?? message?.Payload ?? message?.data ?? message
  let payload = raw
  if (typeof payload === 'string') {
    try {
      payload = JSON.parse(payload)
    } catch {
      payload = { raw: payload }
    }
  }
  if (payload && typeof payload === 'object' && typeof payload.payload === 'string') {
    try {
      payload = { ...payload, ...JSON.parse(payload.payload) }
    } catch {}
  }
  return normalizeAndroidGatewayPayload(payload && typeof payload === 'object' ? payload : {})
}

function normalizeAndroidGatewayPayload(payload) {
  if (!payload || typeof payload !== 'object' || !payload.event_type) return payload || {}
  return {
    ...payload,
    event: payload.event || payload.event_type,
    action: payload.action || payload.callAction || payload.call_action,
    contentType: payload.contentType || payload.content_type,
    conversationID: payload.conversationID || payload.conversation_id,
    conversationType: payload.conversationType || payload.conversation_type,
    senderID: payload.senderID || payload.sender_id,
    groupID: payload.groupID || payload.group_id,
    messageID: payload.messageID || payload.message_id,
    sentAt: payload.sentAt || payload.sent_at,
    expiresAt: payload.expiresAt || payload.expires_at,
  }
}

function getPayloadValue(payload, keys) {
  for (const key of keys) {
    const value = payload?.[key]
    if (value !== undefined && value !== null && String(value).trim() !== '') return String(value).trim()
  }
  return ''
}

function getMessageID(payload) {
  return getPayloadValue(payload, ['messageID', 'message_id', 'clientMsgID', 'client_msg_id', 'serverMsgID', 'server_msg_id'])
}

function isIncomingCallPush(payload) {
  const sound = String(payload?.aps?.sound || payload?.sound || '').toLowerCase()
  const title = typeof payload?.aps?.alert === 'object'
    ? String(payload.aps.alert.title || '')
    : String(payload?.title || '')
  const contentType = Number(payload?.contentType || payload?.content_type || 0)
  const action = Number(payload?.action || payload?.callAction || payload?.call_action || 1)
  const kind = String(payload?.event || payload?.event_type || payload?.type || payload?.kind || '').toLowerCase()
  return action === 1 && (
    contentType === 1403
    || sound === 'linkx-call.wav'
    || kind.includes('call')
    || title.includes('来电')
  )
}

function persistPendingPayload(payload) {
  try { uni.setStorageSync(PENDING_PUSH_PAYLOAD_KEY, normalizeAndroidGatewayPayload(payload || {})) } catch {}
}

function peekStoredPayload() {
  try {
    const stored = uni.getStorageSync(PENDING_PUSH_PAYLOAD_KEY)
    if (stored) return normalizeAndroidGatewayPayload(stored)
    const nativePayload = consumeAndroidNotificationPayload()
    if (!nativePayload) return null
    const payload = normalizeAndroidGatewayPayload(nativePayload)
    persistPendingPayload(payload)
    return payload
  } catch {
    return null
  }
}

function consumeStoredPayload() {
  try {
    const payload = peekStoredPayload()
    if (payload) uni.removeStorageSync(PENDING_PUSH_PAYLOAD_KEY)
    return payload || null
  } catch {
    return null
  }
}

function invokeIOS(object, method, ...args) {
  // #ifdef APP-PLUS
  try {
    return plus.ios.invoke(object, method, ...args)
  } catch {
    return undefined
  }
  // #endif
  return undefined
}

function getNSUserDefaults() {
  if (!isIOSAppPlus()) return null
  // #ifdef APP-PLUS
  try {
    const NSUserDefaults = plus.ios.importClass('NSUserDefaults')
    return NSUserDefaults.standardUserDefaults()
  } catch (error) {
    console.warn('[Push] NSUserDefaults unavailable:', error)
    return null
  }
  // #endif
  return null
}

function getIOSNativeApplicationState() {
  if (!isIOSAppPlus()) return null
  // #ifdef APP-PLUS
  try {
    const UIApplication = plus.ios.importClass('UIApplication')
    const app = UIApplication.sharedApplication()
    let state
    try { state = app.applicationState() } catch {}
    if (state === undefined || state === null) state = invokeIOS(app, 'applicationState')
    const numericState = Number(state)
    return Number.isFinite(numericState) ? numericState : null
  } catch (error) {
    console.warn('[Push] UIApplication state unavailable:', error)
    return null
  }
  // #endif
  return null
}

function readNativeString(key) {
  const defaults = getNSUserDefaults()
  if (!defaults) return ''
  let value = ''
  try { value = defaults.stringForKey(key) } catch {}
  if (!value) value = invokeIOS(defaults, 'stringForKey:', key) || ''
  if (!value) {
    try { value = defaults.objectForKey(key) } catch {}
  }
  if (!value) value = invokeIOS(defaults, 'objectForKey:', key) || ''
  return value ? String(value).trim() : ''
}

function removeNativeValue(key) {
  const defaults = getNSUserDefaults()
  if (!defaults) return
  try { defaults.removeObjectForKey(key) } catch { invokeIOS(defaults, 'removeObjectForKey:', key) }
  try { defaults.synchronize() } catch { invokeIOS(defaults, 'synchronize') }
}

function registerNativeRemoteNotifications() {
  if (!isIOSAppPlus()) return false
  // #ifdef APP-PLUS
  try {
    const UIApplication = plus.ios.importClass('UIApplication')
    const app = UIApplication.sharedApplication()
    if (app && typeof app.registerForRemoteNotifications === 'function') {
      app.registerForRemoteNotifications()
    } else {
      invokeIOS(app, 'registerForRemoteNotifications')
    }
    return true
  } catch (error) {
    console.warn('[Push] APNs register failed:', error)
    return false
  }
  // #endif
  return false
}

function getDeviceToken() {
  // The UniPush client token is not an APNs device token. Direct APNs reads
  // the token persisted by AppDelegate instead.
  return readNativeString(APNS_DEVICE_TOKEN_KEY)
}

function consumeNativePendingPayload() {
  const json = readNativeString(APNS_PENDING_PAYLOAD_KEY)
  if (!json) return null
  removeNativeValue(APNS_PENDING_PAYLOAD_KEY)
  return parsePushPayload(json)
}

function getDeviceInfo() {
  try {
    const info = uni.getSystemInfoSync?.() || {}
    return {
      os_name: info.osName || info.platform || '',
      os_version: info.osVersion || info.system || '',
      device_model: info.deviceModel || info.model || '',
      device_brand: info.deviceBrand || info.brand || '',
      uni_platform: info.uniPlatform || '',
      device_id: info.deviceId || info.deviceID || '',
      app_version: info.appVersion || info.appVersionCode || '',
    }
  } catch {
    return {}
  }
}

function getAppID() {
  // #ifdef APP-PLUS
  try { return plus.runtime?.appid || '' } catch {}
  // #endif
  return ''
}

function scheduleTokenRetry() {
  if (!isIOSAppPlus() || tokenRetryTimer) return
  let attempts = 0
  const run = async () => {
    tokenRetryTimer = null
    attempts += 1
    if (isLoggedIn()) await syncPushClient()
    if (lastBindKey || attempts >= 8) return
    tokenRetryTimer = setTimeout(run, 1800)
  }
  tokenRetryTimer = setTimeout(run, 800)
}

async function refreshIOSForegroundLease(active) {
  if (!isIOSAppPlus() || !isLoggedIn()) return false
  const voipToken = getVoIPDeviceToken()
  if (!voipToken) return false
  iosForegroundLeaseDesiredActive = Boolean(active)
  if (iosForegroundLeaseInFlight) return iosForegroundLeaseInFlight
  const requestedActive = iosForegroundLeaseDesiredActive
  iosForegroundLeaseInFlight = updatePushPresence({
    platform: 'ios',
    provider: 'apns_voip',
    device_token: voipToken,
    active: requestedActive,
  })
    .then(() => true)
    .catch((error) => {
      console.warn('[Push] iOS foreground lease update failed:', error)
      return false
    })
    .finally(() => {
      iosForegroundLeaseInFlight = null
      if (iosForegroundLeaseDesiredActive !== requestedActive && isLoggedIn()) {
        void refreshIOSForegroundLease(iosForegroundLeaseDesiredActive)
      }
    })
  return iosForegroundLeaseInFlight
}

function startIOSForegroundLease() {
  if (!isIOSAppPlus() || !iosRuntimeForeground || !isLoggedIn()) return
  void refreshIOSForegroundLease(true)
  if (iosForegroundLeaseTimer) return
  iosForegroundLeaseTimer = setInterval(() => {
    if (!iosRuntimeForeground || !isLoggedIn()) return
    void refreshIOSForegroundLease(true)
  }, IOS_FOREGROUND_LEASE_REFRESH_MS)
}

function stopIOSForegroundLease() {
  if (iosForegroundLeaseTimer) clearInterval(iosForegroundLeaseTimer)
  iosForegroundLeaseTimer = null
  if (isIOSAppPlus() && isLoggedIn()) void refreshIOSForegroundLease(false)
}

export function setIOSRuntimeForeground(active) {
  if (iosForegroundActivationTimer) clearTimeout(iosForegroundActivationTimer)
  iosForegroundActivationTimer = null
  const requestedForeground = Boolean(active)
  const nativeState = requestedForeground ? getIOSNativeApplicationState() : null
  // UIApplicationStateActive=0, Inactive=1, Background=2. PushKit can launch
  // uni-app in state 2 and the framework may still emit onShow; treating that
  // callback as visible keeps OpenIM online and suppresses every ordinary APNs.
  iosRuntimeForeground = requestedForeground && (nativeState === null || nativeState === 0)
  if (requestedForeground && nativeState === 1) {
    // A genuine foreground transition briefly passes through Inactive. Check
    // again once UIKit settles instead of losing the foreground lease.
    iosForegroundActivationTimer = setTimeout(() => {
      iosForegroundActivationTimer = null
      setIOSRuntimeForeground(true)
    }, 300)
  }
  if (iosRuntimeForeground) startIOSForegroundLease()
  else stopIOSForegroundLease()
}

export function setupPushClient() {
  const shell = iosShell()
  if (shell) {
    if (pushSetupDone) return
    pushSetupDone = true
    globalThis.addEventListener('linkx:ios-shell-state', ({ detail }) => {
      iosShellState = detail
      if (detail?.active && isLoggedIn()) void syncPushClient()
    })
    globalThis.addEventListener('linkx:ios-shell-notification', ({ detail }) => {
      if (!detail || !isLoggedIn() || detail.recipientUserID !== getIMUserID()) return
      const embedded = parsePushPayload(detail)
      void handlePushClick({
        ...embedded,
        conversationID: detail.conversationID || embedded.conversationID,
        userID: detail.userID || embedded.userID,
        groupID: detail.groupID || embedded.groupID,
        clientMsgID: detail.clientMsgID || embedded.clientMsgID,
      })
    })
    shell.ready()
    return
  }
  if (pushSetupDone || (!isIOSAppPlus() && !isAndroidAppRuntime())) return
  pushSetupDone = true
  if (isIOSAppPlus()) registerNativeRemoteNotifications()
  const payload = isIOSAppPlus() ? consumeNativePendingPayload() : consumeAndroidNotificationPayload()
  if (payload) persistPendingPayload(payload)
  scheduleTokenRetry()
}

export function getAndroidPushLaunchType() {
  if (!isAndroidAppRuntime() || !isLoggedIn()) return ''
  const payload = peekStoredPayload()
  if (!payload) return ''
  return isIncomingCallPush(payload) ? 'call' : 'message'
}

export async function primeAndroidIncomingCall() {
  if (getAndroidPushLaunchType() !== 'call') return false
  const payload = peekStoredPayload()
  if (!payload) return false
  const callStore = useCallStore()
  await callStore.handlePushInvitation(payload)
  if (!callStore.isActive) return false
  callStore.ensureActiveCallPage()
  return true
}

export async function syncPushClient({ force = false } = {}) {
  if (iosShell()) {
    if (!isLoggedIn()) return null
    if (iosShellUnbindingSession !== null && iosShellUnbindingSession === getAuthSessionID()) return null
    setupPushClient()
    const state = iosShellState
    if (!state?.token || !state.authorized) {
      if (!state || state.permission === 'notDetermined') iosShell().requestPush()
      return null
    }
    if (syncInFlight) return syncInFlight
    const owner = getIMUserID()
    const sessionID = getAuthSessionID()
    const bindKey = `${owner}:${sessionID}:${state.token}`
    if (!force && bindKey === lastBindKey) return { deviceToken: state.token }
    syncInFlight = (async () => {
      try {
        await bindPushClient({platform:'ios', provider:'apns', device_token:state.token,
          bundle_id:state.bundleID, environment:state.environment})
        if (owner===getIMUserID() && sessionID===getAuthSessionID()) lastBindKey = bindKey
        return { deviceToken: state.token }
      } catch {
        return null
      } finally {
        syncInFlight = null
      }
    })()
    return syncInFlight
  }
  if ((!isIOSAppPlus() && !isAndroidAppRuntime()) || !isLoggedIn()) return null
  if (syncInFlight) return syncInFlight
  syncInFlight = (async () => {
    try {
      if (isAndroidAppRuntime()) {
        const deviceID = getAndroidPushInstallationID()
        if (!deviceID) return null
        const imUserID = getIMUserID()
        const bindKey = `${imUserID}:${deviceID}`
        const credentialRejected = getAndroidKeepAliveStatus().connectionState === 'unauthorized'
        if (!force && bindKey === lastBindKey && !credentialRejected) return { deviceID }
        const info = getDeviceInfo()
        const response = await bindPushClient({
          platform: 'android',
          provider: 'linkx',
          device_id: deviceID,
          app_version: info.appVersion || info.appWgtVersion || '',
          os_version: info.osVersion || info.system || '',
          brand: info.brand || info.deviceBrand || '',
          model: info.model || info.deviceModel || '',
          notification_permission: true,
          current_token: getAndroidPushCurrentCredential(),
        })
        const binding = response?.data || {}
        if (!binding.ws_url || !binding.token) throw new Error('Android push binding is incomplete')
        configureAndroidPushConnection({
          gatewayURL: binding.ws_url,
          token: binding.token,
          userID: imUserID,
          deviceID,
        })
        lastBindKey = bindKey
        console.log('[Push] Android gateway bound')
        return { deviceID }
      }

      registerNativeRemoteNotifications()
      const deviceToken = getDeviceToken()
      const voipToken = getVoIPDeviceToken()
      if (!deviceToken && !voipToken) {
        scheduleTokenRetry()
        return null
      }

      const imUserID = getIMUserID()
      const userID = getUserID()
      const bindKey = `${imUserID}:${deviceToken}:${voipToken}`
      if (!force && bindKey === lastBindKey) return { deviceToken }
      const device = getDeviceInfo()
      const common = {
        platform: 'ios',
        im_user_id: imUserID,
        user_id: userID,
        bundle_id: IOS_BUNDLE_ID,
        app_id: getAppID(),
        device,
        device_id: device.device_id,
        app_version: device.app_version,
        environment: 'production',
      }
      const binds = []
      if (deviceToken) binds.push(bindPushClient({ ...common, provider: 'apns', device_token: deviceToken }))
      if (voipToken) binds.push(bindPushClient({ ...common, provider: 'apns_voip', device_token: voipToken }))
      await Promise.all(binds)
      lastBindKey = bindKey
      if (iosRuntimeForeground) startIOSForegroundLease()
      console.log('[Push] iOS APNs tokens bound:', { alert: Boolean(deviceToken), voip: Boolean(voipToken) })
      return { deviceToken, voipToken }
    } catch (error) {
      console.warn('[Push] sync failed:', error)
      return null
    } finally {
      syncInFlight = null
    }
  })()
  return syncInFlight
}

export async function unbindAndroidPushClient() {
  if (!isAndroidAppRuntime()) return false
  const deviceID = getAndroidPushInstallationID()
  if (!deviceID || !isLoggedIn()) return false
  try {
    await unbindPushClient({ platform: 'android', device_id: deviceID })
    lastBindKey = ''
    return true
  } catch (error) {
    console.warn('[Push] Android unbind failed:', error)
    return false
  }
}

export async function unbindVoIPPushClient() {
  if (iosShell() && isLoggedIn()) {
    iosShellUnbindingSession = getAuthSessionID()
    iosShell().discardNotification()
    try {
      if (syncInFlight) await syncInFlight
      await unbindPushClient({ platform:'ios', provider:'apns' })
      lastBindKey = ''
      return true
    } catch { return false }
  }
  if (!isIOSAppPlus() || !isLoggedIn()) return false
  const voipToken = getVoIPDeviceToken()
  if (!voipToken) return false
  try {
    stopIOSForegroundLease()
    await unbindPushClient({ platform: 'ios', provider: 'apns_voip', device_token: voipToken })
    lastBindKey = ''
    return true
  } catch (error) {
    console.warn('[Push] VoIP token unbind failed:', error)
    return false
  }
}

export async function flushPendingPushClick() {
  // Do not consume the payload until native OpenIM login has completed. On an
  // APNs cold start, persisted credentials are available several seconds
  // before it is safe to call getOneConversation/getConversationList.
  if (!isLoggedIn() || !isIMSessionReady()) return false
  const payload = consumeStoredPayload() || consumeNativePendingPayload()
  if (!payload) return false
  return await openPushConversation(payload)
}

export async function handlePushClick(message) {
  const payload = parsePushPayload(message)
  if (!isLoggedIn() || !isIMSessionReady()) {
    persistPendingPayload(payload)
    return false
  }
  return await openPushConversation(payload)
}

async function resolveConversationFromPayload(payload) {
  const conversationStore = useConversationStore()
  const conversationID = getPayloadValue(payload, ['conversationID', 'conversation_id', 'chat_id'])
  if (conversationID) {
    let conversation = conversationStore.conversationList.find((item) => item.conversationID === conversationID)
    // Android gateway events already carry a complete routing identity. On a
    // notification cold start, use it immediately instead of blocking the
    // tapped chat behind a full conversation-list refresh.
    if (!conversation && !payload.event_type) {
      await conversationStore.getConversationList()
      conversation = conversationStore.conversationList.find((item) => item.conversationID === conversationID)
    }
    if (conversation) return conversation
    return {
      conversationID,
      conversationType: Number(payload.conversationType || payload.sessionType || SessionType.Single),
      userID: getPayloadValue(payload, ['userID', 'user_id', 'senderID', 'sender_id', 'sendID', 'sourceID']),
      groupID: getPayloadValue(payload, ['groupID', 'group_id']),
      showName: getPayloadValue(payload, ['showName', 'title', 'nickname', 'senderNickname']) || '聊天',
      faceURL: getPayloadValue(payload, ['faceURL', 'face_url', 'avatar']),
    }
  }

  const groupID = getPayloadValue(payload, ['groupID', 'group_id'])
  if (groupID) {
    const response = await getOneConversation({ sourceID: groupID, sessionType: SessionType.Group })
    return response?.data || response || null
  }

  const userID = getPayloadValue(payload, ['userID', 'user_id', 'senderID', 'sender_id', 'sendID', 'sourceID'])
  if (userID) {
    const response = await getOneConversation({ sourceID: userID, sessionType: SessionType.Single })
    return response?.data || response || null
  }

  return null
}

async function openPushConversation(payload) {
  try {
    if (isIncomingCallPush(payload)) {
      const callStore = useCallStore()
      await callStore.handlePushInvitation(payload)
      if (!callStore.isActive) await callStore.pollCallStatus()
      if (callStore.isActive) {
        callStore.ensureActiveCallPage()
        return true
      }
      console.warn('[Push] incoming call is no longer active; skipping stale notification')
      return false
    }
    const conversationStore = useConversationStore()
    const messageStore = useMessageStore()
    const conversation = await resolveConversationFromPayload(payload)
    if (!conversation?.conversationID) {
      uni.switchTab({ url: '/pages/conversation/list/index' })
      return true
    }

    if (messageStore.lastConversationID !== conversation.conversationID) messageStore.resetMessageState()
    conversationStore.setCurrentConversation(conversation)
    if (conversation.conversationType === SessionType.Group && conversation.groupID) {
      void conversationStore.getCurrentGroup(conversation.groupID)
      void conversationStore.getCurrentMemberInGroup(conversation.groupID)
    }

    const messageID = getMessageID(payload)
    uni.navigateTo({
      url: '/pages/conversation/chat/index',
      success: () => {
        if (messageID) {
          setTimeout(() => uni.$emit('linkx:locate-message', { conversationID: conversation.conversationID, messageID }), 180)
        }
      },
      fail: () => {
        uni.switchTab({ url: '/pages/conversation/list/index' })
      },
    })
    return true
  } catch (error) {
    console.warn('[Push] open conversation failed:', error)
    uni.switchTab({ url: '/pages/conversation/list/index' })
    return false
  }
}
