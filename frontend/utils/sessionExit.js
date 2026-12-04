import { clearClientStorage } from './storage.js'
import { useUserStore } from '../store/user.js'
import { useConversationStore } from '../store/conversation.js'
import { useMessageStore } from '../store/message.js'
import { useContactStore } from '../store/contact.js'
import { stopAndroidKeepAlive } from '../services/android-keepalive.js'
// #ifdef H5
import { DESKTOP_ENTRY, wantsDesktopClient } from '../desktop/navigation.js'
import { handoffHaloShellLogout } from '../services/halo-shell.js'
// #endif

let exitInProgress = false

export function exitExpiredSession(message = '登录状态已过期，请重新登录') {
  if (exitInProgress) return false
  // #ifdef H5
  if (handoffHaloShellLogout()) return true
  // #endif
  exitInProgress = true

  // uni-app loading is global and survives route replacement.
  uni.hideLoading()
  stopAndroidKeepAlive()
  clearClientStorage()
  useUserStore().resetUserState()
  useConversationStore().resetConversationState()
  useMessageStore().resetMessageState()
  useContactStore().resetContactState()

  let loginUrl = '/pages/login/index'
  // #ifdef H5
  if (wantsDesktopClient()) loginUrl = DESKTOP_ENTRY
  // #endif
  uni.reLaunch({
    url: loginUrl,
    success: () => uni.showToast({ title: message, icon: 'none', duration: 2200 }),
    complete: () => {
      setTimeout(() => { exitInProgress = false }, 1500)
    },
  })
  return true
}
