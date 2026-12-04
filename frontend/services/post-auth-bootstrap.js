import { loadAppConfig } from '../api/config.js'
import { checkClientUpdate } from '../api/client.js'
import { useUserStore } from '../store/user.js'
import { useConversationStore } from '../store/conversation.js'
import { useContactStore } from '../store/contact.js'
import { useCallStore } from '../store/call.js'
import { ensureAndroidKeepAlive } from './android-keepalive.js'
import { syncPushClient } from './push.js'
import { detectJoinedGroupInvites } from '../utils/groupInviteNotice.js'
import { isLoggedIn, getIMUserID, getAuthSessionID } from '../utils/storage.js'

let bootstrapPromise = null
let lastCompletedAt = 0
let bootstrapIdentity = '', lastCompletedIdentity = ''
const identity = () => `${getIMUserID()}|${getAuthSessionID()}`

/**
 * Loads everything that is useful after authentication but is not required
 * to enter the inbox. Callers deliberately do not await this task while
 * navigating, and concurrent App/page lifecycle callbacks share one run.
 */
export function startPostAuthBootstrap({
  force = false,
  refreshConfig = true,
} = {}) {
  if (!isLoggedIn()) return Promise.resolve([])
  const owner = identity(), current = () => isLoggedIn() && owner === identity()
  if (bootstrapPromise && bootstrapIdentity === owner) return bootstrapPromise
  if (!force && lastCompletedIdentity === owner && lastCompletedAt > 0 && Date.now() - lastCompletedAt < 1500) {
    return Promise.resolve([])
  }

  const userStore = useUserStore()
  const conversationStore = useConversationStore()
  const contactStore = useContactStore()
  const callStore = useCallStore()
  bootstrapIdentity = owner
  const pending = Promise.resolve().then(async () => {
    if (!current()) return []
    const contactPromise = contactStore.initContactData()
    const tasks = [
      // Profile loading is independent from OpenIM's initial server sync. In
      // particular, this task must not release the inbox skeleton: a fresh
      // install has no local conversations until OnSyncServerFinish applies
      // the server snapshot.
      userStore.getSelfInfo(),
      conversationStore.getConversationList(),
      conversationStore.getUnReadCount(),
      contactPromise.then(() => { if (current()) return detectJoinedGroupInvites(contactStore.groupList) }),
      syncPushClient({ force }),
      ensureAndroidKeepAlive(),
      Promise.resolve().then(() => {
        if (!current()) return
        callStore.startStatusPolling()
        callStore.ensureActiveCallPage()
      }),
    ]
    if (refreshConfig) {
      tasks.push(loadAppConfig()
        .then(() => { if (current()) return checkClientUpdate() })
        .catch((error) => console.warn('[Bootstrap] app config/update refresh failed:', error)))
    }
    const results = await Promise.allSettled(tasks)
    if (current()) { lastCompletedAt = Date.now(); lastCompletedIdentity = owner }
    return results
  }).finally(() => {
    if (bootstrapPromise === pending) { bootstrapPromise = null; bootstrapIdentity = '' }
  })

  bootstrapPromise = pending
  return pending
}
