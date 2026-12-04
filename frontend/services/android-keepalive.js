// #ifdef APP-PLUS
import {
  disableKeepAlive,
  deactivateKeepAliveSession,
  configureAndroidPush,
  consumeAndroidPushPayload,
  getAndroidPushConnectionState,
  getAndroidPushCredential,
  getAndroidPushDeviceID,
  getAndroidPushDiagnostics,
  enableKeepAlive,
  isIgnoringBatteryOptimizations,
  isKeepAliveEnabled,
  openAutoStartSettings,
  openBatteryOptimizationSettings,
  openNotificationChannelSettings,
  openNotificationSettings,
  refreshAndroidPushConnection,
  startKeepAliveIfEnabled,
  setAndroidAppForeground,
  startAndroidIncomingRingtone as startNativeIncomingRingtone,
  stopAndroidIncomingRingtone as stopNativeIncomingRingtone,
} from '@/uni_modules/Linkx-KeepAlive'
// #endif
import { isLoggedIn } from '../utils/storage.js'

const NOTIFICATION_PERMISSION_PROMPTED_KEY = 'LinkxAndroidNotificationPermissionPrompted'
const ANDROID_MESSAGE_CHANNEL_ID = 'linkx_messages_v3'
const ANDROID_CALL_CHANNEL_ID = 'linkx_calls_v2'
let androidRuntimeForeground = true

export function isAndroidAppRuntime() {
  // #ifdef APP-PLUS
  try {
    return String(uni.getSystemInfoSync?.().platform || '').toLowerCase() === 'android'
  } catch {}
  // #endif
  return false
}

function requestNotificationPermissionOnce() {
  if (!isAndroidAppRuntime()) return Promise.resolve(true)
  // #ifdef APP-PLUS
  let sdkVersion = 0
  try {
    const BuildVersion = plus.android.importClass('android.os.Build$VERSION')
    sdkVersion = Number(BuildVersion.SDK_INT || 0)
  } catch {}
  if (sdkVersion < 33) return Promise.resolve(true)
  try {
    if (uni.getStorageSync(NOTIFICATION_PERMISSION_PROMPTED_KEY)) return Promise.resolve(true)
    uni.setStorageSync(NOTIFICATION_PERMISSION_PROMPTED_KEY, true)
  } catch {}
  return new Promise((resolve) => {
    plus.android.requestPermissions(
      ['android.permission.POST_NOTIFICATIONS'],
      (result) => resolve(!Array.isArray(result?.deniedAlways) || result.deniedAlways.length === 0),
      () => resolve(false),
    )
  })
  // #endif
}

export async function ensureAndroidKeepAlive({ requestPermission = false, forceReconnect = false } = {}) {
  if (!isAndroidAppRuntime() || !isLoggedIn()) return false
  // #ifdef APP-PLUS
  if (requestPermission) await requestNotificationPermissionOnce()
  try {
    if (!startKeepAliveIfEnabled()) return false
    if (forceReconnect) return Boolean(refreshAndroidPushConnection())
    return true
  } catch (error) {
    console.warn('[AndroidKeepAlive] start failed:', error)
    return false
  }
  // #endif
}

export async function setAndroidKeepAliveEnabled(enabled) {
  if (!isAndroidAppRuntime() || !isLoggedIn()) return false
  // #ifdef APP-PLUS
  if (enabled) {
    await requestNotificationPermissionOnce()
    return Boolean(enableKeepAlive())
  }
  disableKeepAlive()
  return false
  // #endif
}

export function stopAndroidKeepAlive() {
  if (!isAndroidAppRuntime()) return
  // #ifdef APP-PLUS
  try { deactivateKeepAliveSession() } catch (error) { console.warn('[AndroidKeepAlive] stop failed:', error) }
  // #endif
}

export function configureAndroidPushConnection({ gatewayURL, token, userID, deviceID }) {
  if (!isAndroidAppRuntime()) return false
  // #ifdef APP-PLUS
  return Boolean(configureAndroidPush(gatewayURL, token, userID, deviceID))
  // #endif
}

export function getAndroidPushInstallationID() {
  if (!isAndroidAppRuntime()) return ''
  // #ifdef APP-PLUS
  return String(getAndroidPushDeviceID() || '')
  // #endif
}

export function getAndroidPushCurrentCredential() {
  if (!isAndroidAppRuntime()) return ''
  // #ifdef APP-PLUS
  return String(getAndroidPushCredential() || '')
  // #endif
}

export function setAndroidRuntimeForeground(foreground) {
  if (!isAndroidAppRuntime()) return
  androidRuntimeForeground = Boolean(foreground)
  // #ifdef APP-PLUS
  setAndroidAppForeground(Boolean(foreground))
  // #endif
}

export function isAndroidRuntimeForeground() {
  return !isAndroidAppRuntime() || androidRuntimeForeground
}

export function consumeAndroidNotificationPayload() {
  if (!isAndroidAppRuntime()) return null
  // #ifdef APP-PLUS
  const raw = String(consumeAndroidPushPayload() || '')
  if (!raw) return null
  try { return JSON.parse(raw) } catch { return null }
  // #endif
  return null
}

export function getAndroidKeepAliveStatus() {
  if (!isAndroidAppRuntime()) return { enabled: false, batteryOptimized: false, connectionState: 'unavailable', diagnostics: {} }
  // #ifdef APP-PLUS
  try {
    return {
      enabled: Boolean(isKeepAliveEnabled()),
      batteryOptimized: !Boolean(isIgnoringBatteryOptimizations()),
      connectionState: String(getAndroidPushConnectionState() || 'disconnected'),
      diagnostics: (() => {
        try { return JSON.parse(String(getAndroidPushDiagnostics() || '{}')) } catch { return {} }
      })(),
    }
  } catch (error) {
    console.warn('[AndroidKeepAlive] status failed:', error)
  }
  // #endif
  return { enabled: false, batteryOptimized: true, connectionState: 'unavailable', diagnostics: {} }
}

export function reconnectAndroidPush() {
  if (!isAndroidAppRuntime() || !isLoggedIn()) return false
  // #ifdef APP-PLUS
  try { return Boolean(refreshAndroidPushConnection()) } catch (error) { console.warn('[AndroidKeepAlive] reconnect failed:', error) }
  // #endif
  return false
}

export function openAndroidAutoStartSettings() {
  if (!isAndroidAppRuntime()) return false
  // #ifdef APP-PLUS
  return Boolean(openAutoStartSettings())
  // #endif
}

export function openAndroidBatterySettings() {
  if (!isAndroidAppRuntime()) return false
  // #ifdef APP-PLUS
  return Boolean(openBatteryOptimizationSettings())
  // #endif
}

export function openAndroidNotificationSettings() {
  if (!isAndroidAppRuntime()) return false
  // #ifdef APP-PLUS
  return Boolean(openNotificationSettings())
  // #endif
}

export function openAndroidMessageNotificationSettings() {
  if (!isAndroidAppRuntime()) return false
  // #ifdef APP-PLUS
  return Boolean(openNotificationChannelSettings(ANDROID_MESSAGE_CHANNEL_ID))
  // #endif
}

export function openAndroidCallNotificationSettings() {
  if (!isAndroidAppRuntime()) return false
  // #ifdef APP-PLUS
  return Boolean(openNotificationChannelSettings(ANDROID_CALL_CHANNEL_ID))
  // #endif
}

export function startAndroidIncomingRingtone() {
  if (!isAndroidAppRuntime()) return false
  // #ifdef APP-PLUS
  try { return Boolean(startNativeIncomingRingtone()) } catch (error) {
    console.warn('[AndroidKeepAlive] start incoming ringtone failed:', error)
    return false
  }
  // #endif
}

export function stopAndroidIncomingRingtone() {
  if (!isAndroidAppRuntime()) return
  // #ifdef APP-PLUS
  try { stopNativeIncomingRingtone() } catch (error) {
    console.warn('[AndroidKeepAlive] stop incoming ringtone failed:', error)
  }
  // #endif
}
