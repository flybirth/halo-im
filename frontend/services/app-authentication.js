import { getLoginStatus, getLoginUserIDSync, loginSDK, logoutSDK } from '../composables/useIMSDK.js'
import { holdIMSyncEvents, setupIMListeners } from '../composables/useIMListener.js'
import { useCallStore } from '../store/call.js'
import { useUserStore } from '../store/user.js'
import { getAuthSessionID, getBusinessToken, getIMToken, getIMUserID } from '../utils/storage.js'
import { saveAuthPayload } from './auth-session.js'
import { startPostAuthBootstrap } from './post-auth-bootstrap.js'
import { flushPendingPushClick, setupPushClient } from './push.js'
// #ifdef H5
import { DESKTOP_ENTRY, wantsDesktopClient } from '../desktop/navigation.js'
import { isHaloShell } from './halo-shell.js'
// #endif

function openInbox() {
  return new Promise((resolve, reject) => {
    // #ifdef H5
    if (isHaloShell()) {
      resolve()
      return
    }
    if (wantsDesktopClient()) {
      uni.reLaunch({ url: DESKTOP_ENTRY, success: resolve, fail: reject })
      return
    }
    // #endif
    uni.switchTab({
      url: '/pages/conversation/list/index',
      success: resolve,
      fail: reject,
    })
  })
}

async function restorePreviousSession(previousSession) {
  if (!previousSession.wasLoggedIn || !previousSession.userID || !previousSession.token) return
  const check = previousSession.checkAttempt || (() => {})
  check()
  try {
    await loginSDK(previousSession.userID, previousSession.token, { waitForSync: false })
    check()
  } catch (error) {
    check()
    console.error('[Auth] Failed to restore previous OpenIM session:', error)
  }
}

export async function completeAppAuthentication(data, { openHome = openInbox, isCurrentAttempt } = {}) {
  if (!data?.user_id || !data?.im_token || !data?.token || !data?.refresh_token) {
    throw new Error('登录凭据不完整，请重新登录')
  }

  // Opt-in: old App/H5 callers retain their original flow. The desktop caller
  // supplies its lifetime ticket; storage/SDK identity is independently checked
  // here so a late SDK result cannot overwrite another login or clean it up.
  const guarded = typeof isCurrentAttempt === 'function'
  const readIdentity = () => ({ userID: String(getIMUserID() || ''), sessionID: String(getAuthSessionID() || ''), token: String(getBusinessToken() || ''), imToken: String(getIMToken() || '') })
  let expectedIdentity = guarded ? readIdentity() : null
  const previousSDKOwner = guarded ? String(getLoginUserIDSync() || '') : ''
  let authenticated = false, loginAttempted = false, expiredAttemptError = null
  function checkAttempt() {
    if (!guarded) return
    if (expiredAttemptError) throw expiredAttemptError
    let allowed = false
    try { allowed = isCurrentAttempt({ authenticated }) === true } catch { /* Fail closed on an invalidated caller. */ }
    const actual = readIdentity(), sdkOwner = String(getLoginUserIDSync() || '')
    const sdkMatches = !sdkOwner || (authenticated
      ? sdkOwner === String(data.user_id)
      : sdkOwner === previousSDKOwner || sdkOwner === expectedIdentity.userID || (loginAttempted && sdkOwner === String(data.user_id)))
    if (!allowed || !sdkMatches || Object.keys(expectedIdentity).some(key => actual[key] !== expectedIdentity[key])) {
      expiredAttemptError = new Error('登录操作已失效，账号或页面已改变，请重新确认当前账号')
      expiredAttemptError.authenticationAttemptExpired = true
      throw expiredAttemptError
    }
  }
  checkAttempt()

  // On a first install App.vue intentionally defers native OpenIM startup
  // until credentials exist. Register listeners before login so the same
  // authentication path works for both a cold iOS install and account
  // switching from an already initialized session.
  setupIMListeners()
  checkAttempt()

  const previousUserID = getIMUserID()
  const previousToken = getIMToken()
  let wasLoggedIn = false
  if (previousUserID && previousToken) {
    checkAttempt()
    try { wasLoggedIn = await getLoginStatus() === 3 } finally { checkAttempt() }
  }
  const previousSession = { userID: previousUserID, token: previousToken, wasLoggedIn, checkAttempt }

  try {
    checkAttempt()
    if (previousSession.wasLoggedIn) {
      await logoutSDK()
      checkAttempt()
    }
    useUserStore().isSyncing = true
    checkAttempt()
    loginAttempted = true
    const releaseSyncEvents = holdIMSyncEvents(data.user_id)
    let committed = false
    try {
      await loginSDK(data.user_id, data.im_token, { waitForSync: false })
      checkAttempt()
      saveAuthPayload(data)
      authenticated = true
      if (guarded) expectedIdentity = { userID: String(data.user_id), sessionID: String(data.session_id || getAuthSessionID() || ''), token: String(data.token), imToken: String(data.im_token) }
      checkAttempt()
      committed = true
    } finally {
      releaseSyncEvents(committed)
    }
  } catch (error) {
    // A superseded attempt must not logout the replacement SDK account or
    // restore the old account over it, including when an SDK promise rejects.
    checkAttempt()
    try { await logoutSDK() } finally { checkAttempt() }
    checkAttempt()
    await restorePreviousSession(previousSession)
    checkAttempt()
    throw error
  }

  try {
    checkAttempt()
    await openHome()
    checkAttempt()
  } catch (error) {
    checkAttempt()
    const navigationError = new Error('登录已完成，但会话页面打开失败，请重启应用')
    navigationError.cause = error
    navigationError.authenticationCompleted = true
    throw navigationError
  }

  checkAttempt()
  const callStore = useCallStore()
  callStore.startStatusPolling()
  checkAttempt()
  let leftoverNativePush = true
  // #ifdef H5
  leftoverNativePush = !isHaloShell()
  // #endif
  if (leftoverNativePush) setupPushClient()
  checkAttempt()
  if (!guarded) {
    void startPostAuthBootstrap({ force: true, refreshConfig: false })
    if (leftoverNativePush) {
      void flushPendingPushClick().finally(() => callStore.ensureActiveCallPage())
    } else {
      callStore.ensureActiveCallPage()
    }
    return
  }
  // Keep non-critical work off the login critical path. This guards launching
  // shared bootstrap and its completion, not writes inside its existing tasks.
  const launchOwnedBackground = (operation, settled = () => {}) => {
    void (async () => {
      checkAttempt()
      try { await operation() } finally { checkAttempt() }
    })().finally(() => {
      checkAttempt()
      settled()
      checkAttempt()
    }).catch(() => { /* Non-critical or superseded: do not navigate or retry. */ })
  }
  launchOwnedBackground(() => startPostAuthBootstrap({ force: true, refreshConfig: false }))
  checkAttempt()
  if (leftoverNativePush) {
    launchOwnedBackground(() => flushPendingPushClick(), () => callStore.ensureActiveCallPage())
    return
  }
  callStore.ensureActiveCallPage()
}
