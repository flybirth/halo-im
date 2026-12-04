<script setup>
import { onHide, onLaunch, onShow } from '@dcloudio/uni-app'
import { initSDK, loginSDK, getLoginUserIDSync, recoverIMConnection } from '@/composables/useIMSDK.js'
import { setupIMListeners } from './composables/useIMListener.js'
import { useUserStore } from './store/user.js'
import { useConversationStore } from './store/conversation.js'
import { useMessageStore } from './store/message.js'
import { useContactStore } from './store/contact.js'
import { useCallStore } from './store/call.js'
import { getIMToken, getIMUserID, getRefreshToken, isLoggedIn, shouldRefreshAccessToken } from './utils/storage.js'
import { refreshSession } from './services/auth-session.js'
import { loadAppConfig } from './api/config.js'
import config from './config/index.js'
import { authInProgress, startAuthFlow } from './composables/useAuthFlow.js'
import {
  flushPendingPushClick,
  getAndroidPushLaunchType,
  primeAndroidIncomingCall,
  setupPushClient,
  setIOSRuntimeForeground,
  syncPushClient,
} from './services/push.js'
import { ensureAndroidKeepAlive, setAndroidRuntimeForeground } from './services/android-keepalive.js'
import { checkClientUpdate } from './api/client.js'
import { flushPendingCallKitEvent, isIOSCallKitRuntime } from './services/callkit.js'
import { startPostAuthBootstrap } from './services/post-auth-bootstrap.js'
import { exitExpiredSession } from './utils/sessionExit.js'
import realtime from './services/system-realtime.js'
// #ifdef H5
import { DESKTOP_ENTRY, isDesktopEntry, wantsDesktopClient } from './desktop/navigation.js'
import { setupAndroidShell } from './services/android-shell.js'
import { ensureHaloNativeSession, isHaloShell, setupHaloShell } from './services/halo-shell.js'
import { bindHaloShellRuntime } from './services/halo-shell-runtime.js'
setupAndroidShell({ onResume: () => recoverRuntime({ resetSession: true }) })
setupHaloShell()
bindHaloShellRuntime()
// #endif

let crossTabAccountWarningVisible = false
let hiddenAt = 0
let lastRecoveryAt = 0
let recoveryInFlight = null
let recoveryResetsSession = false
let appWasOffline = false
let lastAppNetworkType = ''
let androidPushLaunchType = ''
let callKitEventTimer = null
let startupRetryTimer = null
let systemRealtimeUser = ''
let publicConfigPromise = null
realtime.on('close', () => { systemRealtimeUser = '' })
realtime.on('live.notice', () => {
  try { uni.$emit('linkx:system-notice') } catch {}
})

function preloadPublicConfig() {
  if (publicConfigPromise) return publicConfigPromise
  publicConfigPromise = (async () => {
    await config.initializeRuntimeOrigin()
    try {
      await loadAppConfig()
      void checkClientUpdate().catch((error) => console.warn('[App] version check failed:', error))
    } catch (error) {
      console.warn('[App] load app config failed:', error)
    }
  })().finally(() => {
    publicConfigPromise = null
  })
  return publicConfigPromise
}

async function ensureSystemRealtimeSubscriptions() {
  if (!isLoggedIn()) { console.log('[App] realtime skipped: not logged in'); return }
  const userId = getIMUserID()
  if (!userId) { console.log('[App] realtime skipped: missing user id'); return }
  if (systemRealtimeUser === userId && realtime.isConnected()) return
  try {
    await realtime.subscribeMany([`user:${userId}`, 'system'])
    systemRealtimeUser = userId
    console.log('[App] realtime subscriptions ready:', { user: `user:${userId}`, connected: realtime.isConnected() })
  } catch (error) {
    systemRealtimeUser = ''
    console.warn('[App] system realtime subscription failed:', error)
  }
}

async function refreshRuntimeData() {
  const conversationStore = useConversationStore()
  await Promise.allSettled([
    conversationStore.getConversationList(),
    conversationStore.getUnReadCount(),
    useContactStore().initContactData(),
    // #ifdef H5
    useCallStore().pollCallStatus(),
    // #endif
    // #ifndef H5
    useCallStore().pollCallStatus(),
    // #endif
  ])
}

async function recoverRuntime({ force = false, resetSession = false } = {}) {
  if (!isLoggedIn() || authInProgress.value) return
  if (recoveryInFlight) {
    if (!resetSession || recoveryResetsSession) return recoveryInFlight
    await recoveryInFlight
    return recoverRuntime({ resetSession: true })
  }
  const now = Date.now()
  if (!force && !resetSession && now - lastRecoveryAt < 1500) return
  lastRecoveryAt = now
  recoveryResetsSession = resetSession
  recoveryInFlight = (async () => {
    try {
      const connected = await recoverIMConnection({ force, resetSession })
      if (connected) {
        const conversationStore = useConversationStore()
        const conversationID = conversationStore.currentConversation?.conversationID
        await Promise.allSettled([
          refreshRuntimeData(),
          conversationStore.chatViewActive && conversationID
            ? useMessageStore().refreshLatestHistory(conversationID)
            : undefined,
        ])
      }
    } catch (error) {
      console.warn('[App] runtime recovery failed:', error)
    } finally {
      recoveryInFlight = null
      recoveryResetsSession = false
    }
  })()
  return recoveryInFlight
}

function setupH5Recovery() {
  if (typeof window === 'undefined' || typeof document === 'undefined') return
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
      hiddenAt = Date.now()
      return
    }
    const wasSuspended = hiddenAt > 0 && Date.now() - hiddenAt > 5000
    hiddenAt = 0
    void recoverRuntime({ force: wasSuspended })
  })
  window.addEventListener('pageshow', (event) => {
    void recoverRuntime({ force: Boolean(event.persisted) })
  })
  window.addEventListener('online', () => {
    // The current OpenIM H5 incremental reconnect can corrupt its seq-range
    // state after a real network outage. Rebuild only for the online event;
    // foreground and bfcache resumes keep the lighter reconnect path.
    void recoverRuntime({ resetSession: true })
  })
}

function setupAppRecovery() {
  // #ifdef APP-PLUS
  uni.getNetworkType({
    success: ({ networkType }) => {
      lastAppNetworkType = networkType || ''
      appWasOffline = networkType === 'none'
    },
  })
  uni.onNetworkStatusChange(({ isConnected, networkType }) => {
    const nextNetworkType = networkType || ''
    const networkChanged = Boolean(
      isConnected
      && lastAppNetworkType
      && nextNetworkType
      && lastAppNetworkType !== nextNetworkType,
    )
    lastAppNetworkType = nextNetworkType
    if (!isConnected) {
      appWasOffline = true
      return
    }
    void ensureAndroidKeepAlive({ forceReconnect: networkChanged || appWasOffline })
    if (networkChanged) appWasOffline = true
    if (!appWasOffline) {
      if (!isLoggedIn()) void preloadPublicConfig().catch((error) => console.warn('[App] network bootstrap retry failed:', error))
      return
    }
    appWasOffline = false
    if (!isLoggedIn()) {
      void preloadPublicConfig().catch((error) => console.warn('[App] network bootstrap retry failed:', error))
      return
    }
    void recoverRuntime({ resetSession: true })
  })
  if (isIOSCallKitRuntime() && !callKitEventTimer) {
    callKitEventTimer = setInterval(() => {
      if (!isLoggedIn() || authInProgress.value) return
      void flushPendingCallKitEvent(useCallStore(), { ready: true })
    }, 750)
  }
  // #endif
}

function setupCrossTabAccountGuard() {
  if (typeof window === 'undefined') return

  window.addEventListener('storage', (event) => {
    if (event.key !== 'IMUserID') return

    const currentUserID = event.oldValue || getLoginUserIDSync()
    const nextUserID = event.newValue || ''
    if (!currentUserID || !nextUserID || currentUserID === nextUserID) return
    if (crossTabAccountWarningVisible) return

    crossTabAccountWarningVisible = true
    uni.showModal({
      title: '检测到账号冲突',
      content: '同一浏览器的多个标签页共享登录状态，不能同时登录不同账号。请使用另一浏览器、无痕窗口或另一台设备进行双账号测试。',
      showCancel: false,
      confirmText: '我知道了',
      complete: () => {
        crossTabAccountWarningVisible = false
      },
    })
  })
}

onLaunch(async () => {
  setAndroidRuntimeForeground(true)
  // PushKit may launch the process directly in the background without ever
  // emitting App.onShow. Do not turn that launch into a continuously renewed
  // "foreground" lease: it makes OpenIM treat the background websocket as a
  // visible app and suppresses every later ordinary APNs notification.
  // A genuine foreground launch immediately reaches onShow below.
  setIOSRuntimeForeground(false)
  setupCrossTabAccountGuard()
  setupH5Recovery()
  setupAppRecovery()

  // #ifdef H5
  await ensureHaloNativeSession()
  // #endif
  const hasStoredSession = isLoggedIn()
  let nativeBusinessShell = false
  // #ifdef H5
  nativeBusinessShell = isHaloShell()
  // #endif
  if (hasStoredSession && !nativeBusinessShell) setupPushClient()
  if (hasStoredSession && !nativeBusinessShell) {
    androidPushLaunchType = getAndroidPushLaunchType()
    void ensureAndroidKeepAlive()
    if (androidPushLaunchType === 'call') void primeAndroidIncomingCall()
  }
  const startupAuth = hasStoredSession
    ? startAuthFlow('startup', restoreStoredSession)
    : null

  if (startupAuth) {
    await startupAuth.promise
    return
  }

  if (!hasStoredSession) {
    // Do not hold the first-install login page behind iOS network/privacy
    // authorization or an optional public-config request. The manual login
    // flow shares the origin promise and initializes OpenIM when credentials
    // are available.
    void preloadPublicConfig().catch((error) => {
      console.warn('[App] public config preload failed:', error)
    })
    // #ifdef H5
    if (nativeBusinessShell) {
      const resumeNativeSession = () => {
        if (!isLoggedIn() || authInProgress.value) return
        const retry = startAuthFlow('startup', restoreStoredSession)
        void retry.promise
      }
      try { window.addEventListener('halo:native-session', resumeNativeSession, { once: true }) } catch {}
    }
    // #endif
    return
  }

  await config.initializeRuntimeOrigin()
  try {
    setupIMListeners()
    await initSDK()
  } catch (e) {
    console.error('[App] initialize IM SDK error:', e)
  }
})

async function restoreStoredSession() {
  const isAndroidPushLaunch = Boolean(androidPushLaunchType)
  if (!isAndroidPushLaunch) uni.showLoading({ title: '正在验证登录状态...', mask: true })
  try {
    await config.initializeRuntimeOrigin()
    if (shouldRefreshAccessToken()) await refreshSession()
    const callStore = useCallStore()
    if (androidPushLaunchType === 'call') {
      // The business token is already persisted, so verify the durable call
      // state while OpenIM initializes. A cancelled or expired invitation can
      // close the provisional incoming-call page without waiting for IM sync.
      callStore.startStatusPolling()
      callStore.ensureActiveCallPage()
    }
    setupIMListeners()
    await initSDK()

    const userId = getIMUserID()
    let imToken = getIMToken()

    if (!userId || (!imToken && !getRefreshToken())) {
      uni.redirectTo({ url: '/pages/login/index' })
      return
    }

    if (!imToken && getRefreshToken()) {
      const refreshed = await refreshSession({ forceIMToken: true })
      imToken = refreshed?.im_token || getIMToken()
    }

    if (!isAndroidPushLaunch) uni.showLoading({ title: '正在连接消息服务...', mask: true })

    const userStore = useUserStore()
    userStore.isSyncing = true
    await loginSDK(userId, imToken, { waitForSync: false })
    console.log('[App] starting system realtime after login')
    void realtime.connect().then((connected) => {
      console.log('[App] system realtime connect result:', connected)
      return ensureSystemRealtimeSubscriptions()
    })

    uni.hideLoading()
    const startCallRecovery = () => {
      callStore.startStatusPolling()
      void startPostAuthBootstrap({
        force: true,
        refreshConfig: true,
      })
      void flushPendingCallKitEvent(callStore, { ready: true })
        .then(() => flushPendingPushClick())
        .finally(() => callStore.ensureActiveCallPage())
    }
    // #ifdef H5
    if (isHaloShell()) {
      void Promise.allSettled([
        useUserStore().getSelfInfo(),
        useContactStore().initContactData(),
      ])
      callStore.startStatusPolling()
      void startPostAuthBootstrap({
        force: true,
        refreshConfig: true,
      })
      callStore.ensureActiveCallPage()
      return
    }
    if (wantsDesktopClient() && isDesktopEntry()) {
      startCallRecovery()
      return
    }
    if (wantsDesktopClient()) {
      uni.reLaunch({ url: DESKTOP_ENTRY, success: startCallRecovery, fail: startCallRecovery })
      return
    }
    // #endif
    uni.switchTab({
      url: '/pages/conversation/list/index',
      success: startCallRecovery,
      fail: startCallRecovery,
    })
  } catch (e) {
    uni.hideLoading()
    console.error('[App] Auto login failed:', e)
    if (!isLoggedIn()) return
    if (e?.authSessionInvalid) {
      exitExpiredSession('登录状态已过期，请重新登录')
      return
    }
    // Network, gateway and OpenIM initialization failures are recoverable.
    // Preserve credentials and leave the launch page instead of presenting a
    // password form for a session that is still valid.
    let preserveDesktopEntry = false
    // #ifdef H5
    if (isHaloShell()) {
      if (!startupRetryTimer) {
        startupRetryTimer = setTimeout(() => {
          startupRetryTimer = null
          if (!isLoggedIn() || authInProgress.value) return
          const retry = startAuthFlow('startup-retry', restoreStoredSession)
          void retry.promise
        }, 3000)
      }
      return
    }
    preserveDesktopEntry = wantsDesktopClient()
    if (preserveDesktopEntry && !isDesktopEntry()) uni.reLaunch({ url: DESKTOP_ENTRY })
    // #endif
    if (!preserveDesktopEntry) uni.switchTab({ url: '/pages/conversation/list/index' })
    if (!startupRetryTimer) {
      startupRetryTimer = setTimeout(() => {
        startupRetryTimer = null
        if (!isLoggedIn() || authInProgress.value) return
        const retry = startAuthFlow('startup-retry', restoreStoredSession)
        void retry.promise
      }, 3000)
    }
  }
}

onShow(() => {
  setAndroidRuntimeForeground(true)
  setIOSRuntimeForeground(true)
  const wasSuspended = hiddenAt > 0 && Date.now() - hiddenAt > 5000
  hiddenAt = 0
  // onShow fires while the cold-start auth flow is still restoring OpenIM.
  // Defer polling, token binding and APNs click consumption until that flow
  // has completed; restoreStoredSession performs each operation afterwards.
  if (!isLoggedIn() || authInProgress.value) {
    if (!isLoggedIn() && !authInProgress.value) {
      void preloadPublicConfig().catch((error) => console.warn('[App] foreground bootstrap retry failed:', error))
    }
    return
  }
  console.log('[App] starting system realtime onShow')
  void realtime.connect().then((connected) => {
    console.log('[App] system realtime connect result:', connected)
    return ensureSystemRealtimeSubscriptions()
  })
  // App.onShow also fires when the app returns from the background. The
  // updater has its own throttle and single-flight guard, so this catches a
  // newly published release without issuing duplicate requests or dialogs.
  void checkClientUpdate().catch((error) => console.warn('[App] foreground version check failed:', error))
  let nativeBusinessShell = false
  // #ifdef H5
  nativeBusinessShell = typeof isHaloShell === 'function' && isHaloShell()
  // #endif
  const callStore = useCallStore()
  callStore.startStatusPolling()
  callStore.ensureActiveCallPage()
  if (!nativeBusinessShell) {
    void ensureAndroidKeepAlive()
    void syncPushClient()
    void flushPendingCallKitEvent(callStore, { ready: true })
      .then(() => flushPendingPushClick())
      .finally(() => callStore.ensureActiveCallPage())
  }

  // APP-PLUS resumes when a native picker (album/camera/files) closes. That
  // does not mean the IM connection is broken, and attempting forceReconnect
  // here makes the native OpenIM plugin rebuild the session while an
  // attachment is being uploaded. Native recovery is handled exclusively by
  // the network-status callback below.
  // #ifdef H5
  void recoverRuntime({ force: wasSuspended })
  // #endif
})
onHide(() => {
  setAndroidRuntimeForeground(false)
  setIOSRuntimeForeground(false)
  hiddenAt = Date.now()
  useCallStore().stopStatusPolling()
})
</script>

<style>
@import './styles/linkx.css';
@import './styles/message-concept.css';
@import './styles/zalo-feel.css';
</style>
