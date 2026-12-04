import { IMSDK, IMEvents as CbEvents, notifySyncComplete, notifySyncFailed, getLoginUserID, getLoginUserIDSync, loginSDK, logoutSDK, recoverIMConnection, setCurrentUserID, waitForIMOwnerVerification } from '@/composables/useIMSDK.js'
import { useUserStore } from '../store/user.js'
import { useConversationStore } from '../store/conversation.js'
import { useMessageStore } from '../store/message.js'
import { useContactStore } from '../store/contact.js'
import { useCallStore } from '../store/call.js'
import { exitExpiredSession } from '../utils/sessionExit.js'
import { extractIMArray, unwrapIMData } from '../utils/imResponse.js'
import { updateUnreadBadge } from '../utils/appBadge.js'
import { playMessageNotificationSound, shouldPlayMessageSound } from '../services/message-sound.js'
import { isAndroidRuntimeForeground } from '../services/android-keepalive.js'
import { enqueueGroupInviteNotice } from '../utils/groupInviteNotice.js'
import { refreshSession } from '../services/auth-session.js'
import { logIMError } from '../utils/imError.js'
import { getIMUserID, getAuthSessionID } from '../utils/storage.js'

/**
 * 注册所有 IM SDK 全局事件监听
 */
export function setupIMListeners() {
  if (listenersReady) return
  listenersReady = true
  setupH5Listeners()
  console.log('[IM] All event listeners registered')
}

let listenersReady = false
let pendingAuthSync = null

// The SDK can emit its first sync events before the matching business session
// is saved. Replay those lifecycle events only after both owners match.
export function holdIMSyncEvents(userID) {
  const pending = { owner: String(userID), events: new Map() }
  pendingAuthSync = pending
  return committed => {
    if (pendingAuthSync !== pending) return
    pendingAuthSync = null
    if (!committed || getIMUserID() !== pending.owner || getLoginUserIDSync() !== pending.owner) return
    for (const replay of pending.events.values()) void replay()
  }
}

function setupH5Listeners() {
  const Events = CbEvents
  let markReadTimer = null
  let reconnectTimer = null
  let reconnectAttempts = 0
  let hasCompletedInitialSync = false
  let lastSyncedUserID = ''
  const uploadProgressTimers = new Map()
  const pendingUploadProgress = new Map()
  let tokenRecoveryPromise = null
  let tokenRecoveryRetryTimer = null
  let identity = ''
  let ownerGeneration = 0
  let syncGeneration = 0

  // SDK callbacks have no business-session token. Validate the live SDK owner
  // at entry, then retain that exact business session across every async gap.
  const captureOwner = () => {
    const owner = String(getIMUserID() || '')
    const session = String(getAuthSessionID() || '')
    const nextIdentity = JSON.stringify([owner, session])
    if (identity !== nextIdentity) {
      identity = nextIdentity
      ownerGeneration += 1
      syncGeneration += 1
      hasCompletedInitialSync = false
      lastSyncedUserID = ''
      reconnectAttempts = 0
      for (const timer of uploadProgressTimers.values()) clearTimeout(timer)
      uploadProgressTimers.clear()
      pendingUploadProgress.clear()
      for (const timer of [markReadTimer, reconnectTimer, tokenRecoveryRetryTimer]) if (timer) clearTimeout(timer)
      markReadTimer = reconnectTimer = tokenRecoveryRetryTimer = null
      tokenRecoveryPromise = null
    }
    const generation = ownerGeneration
    const businessCurrent = () => Boolean(owner) && generation === ownerGeneration
      && owner === String(getIMUserID() || '') && session === String(getAuthSessionID() || '')
    const current = () => businessCurrent() && owner === String(getLoginUserIDSync() || '')
    return { owner, current, businessCurrent }
  }
  const syncEvents = [Events.OnSyncServerStart, Events.OnSyncServerFinish, Events.OnSyncServerFailed]
  const onOwned = (event, callback) => IMSDK.on(event, (...args) => {
    if (pendingAuthSync && syncEvents.includes(event)) {
      pendingAuthSync.events.delete(event)
      pendingAuthSync.events.set(event, () => {
        if (captureOwner().current()) return callback(...args)
      })
      return
    }
    const scope = captureOwner()
    if (scope.current()) return callback(...args)
    if (!scope.businessCurrent() || !syncEvents.includes(event)) return
    // Retain only sync lifecycle events until this login's actual owner is
    // proved. Messages and other callbacks still fail closed immediately.
    return waitForIMOwnerVerification(scope.owner).then(verified => {
      if (verified && scope.current()) return callback(...args)
    })
  })

  const recoverExpiredToken = (retainedScope = null) => {
    const scope = retainedScope || captureOwner()
    const canRecover = () => scope.businessCurrent() && (!getLoginUserIDSync() || scope.current())
    if (!canRecover()) return Promise.resolve(false)
    if (tokenRecoveryPromise) return tokenRecoveryPromise
    let recovery
    recovery = (async () => {
      try {
        const data = await refreshSession({ forceIMToken: true })
        if (!canRecover()) return false
        if (!data?.user_id || !data?.im_token) throw new Error('IM_TOKEN_REFRESH_INVALID')
        if (String(data.user_id) !== scope.owner) return false
        await logoutSDK()
        if (!scope.businessCurrent()) return false
        await loginSDK(data.user_id, data.im_token, { waitForSync: false })
        return scope.current()
      } catch (error) {
        if (!scope.businessCurrent()) return false
        console.warn('[IM] Session refresh failed:', error)
        if (error?.authSessionInvalid) {
          exitExpiredSession('登录状态已过期，请重新登录')
        } else if (!tokenRecoveryRetryTimer) {
          // A network/SDK failure does not invalidate the year-long business
          // session. Keep it and retry instead of clearing the login state.
          tokenRecoveryRetryTimer = setTimeout(() => {
            tokenRecoveryRetryTimer = null
            if (scope.businessCurrent()) void recoverExpiredToken(scope)
          }, 3000)
        }
        return false
      } finally {
        if (tokenRecoveryPromise === recovery) tokenRecoveryPromise = null
      }
    })()
    tokenRecoveryPromise = recovery
    return tokenRecoveryPromise
  }

  const clearReconnectTimer = () => {
    if (reconnectTimer) clearTimeout(reconnectTimer)
    reconnectTimer = null
  }

  const scheduleNativeReconnect = () => {
    // #ifndef APP-PLUS
    return
    // #endif
    // #ifdef APP-PLUS
    const scope = captureOwner()
    if (!scope.current()) return
    try {
      if (String(uni.getSystemInfoSync?.().platform || '').toLowerCase() !== 'android') return
    } catch {
      return
    }
    if (reconnectTimer) return
    const delay = Math.min(30000, 2000 * (2 ** Math.min(reconnectAttempts, 4)))
    reconnectTimer = setTimeout(() => {
      reconnectTimer = null
      if (!scope.current()) return
      uni.getNetworkType({
        success: async ({ networkType }) => {
          if (networkType === 'none' || !scope.current()) return
          reconnectAttempts += 1
          try {
            await recoverIMConnection({ resetSession: true })
          } catch (error) {
            console.warn('[IM] Native reconnect failed:', error)
            if (scope.businessCurrent()) scheduleNativeReconnect()
          }
        },
        fail: () => { if (scope.current()) scheduleNativeReconnect() },
      })
    }, delay)
    // #endif
  }

  const scheduleMarkCurrentConversationRead = () => {
    const scope = captureOwner()
    const conversationID = useConversationStore().currentConversation?.conversationID
    const visible = () => typeof document === 'undefined' || !document.hidden
    if (!scope.current() || !visible() || !conversationID) return
    if (markReadTimer) clearTimeout(markReadTimer)
    markReadTimer = setTimeout(async () => {
      markReadTimer = null
      const conversationStore = useConversationStore()
      const conversation = conversationStore.currentConversation
      if (!scope.current() || !visible() || !conversationStore.chatViewActive || conversation?.conversationID !== conversationID) return
      try {
        const result = await IMSDK.markConversationMessageAsRead(conversationID)
        if (!scope.current() || !visible() || !conversationStore.chatViewActive || conversationStore.currentConversation?.conversationID !== conversationID) return
        if (Number(result?.errCode || 0) !== 0) return
        conversationStore.markConversationReadLocally(conversationID)
      } catch (error) {
        const message = error?.errMsg || error?.message || ''
        if (!message.includes('hasReadSeq equal max')) {
          console.warn('[IM] mark current conversation read failed:', error)
        }
      }
    }, 120)
  }

onOwned(Events.OnConnectSuccess, () => {
    clearReconnectTimer()
    reconnectAttempts = 0
    console.log('[IM] Connect success')
  })

  onOwned(Events.OnConnectFailed, (err) => {
    console.warn('[IM] Connect failed:', err)
    logIMError('connect', err)
    scheduleNativeReconnect()
  })

  onOwned(Events.OnKickedOffline, () => {
    console.warn('[IM] Kicked offline')
    exitExpiredSession('账号已在其他设备登录，请重新登录')
  })

  onOwned(Events.OnUserTokenExpired, () => {
    console.warn('[IM] Token expired')
    void recoverExpiredToken()
  })

  onOwned(Events.OnUserTokenInvalid, () => {
    console.warn('[IM] Token invalid')
    void recoverExpiredToken()
  })

  onOwned(Events.OnSyncServerStart, () => {
    syncGeneration += 1
    const userStore = useUserStore()
    const syncingUserID = getLoginUserIDSync()
    if (!lastSyncedUserID || (syncingUserID && syncingUserID !== lastSyncedUserID)) {
      hasCompletedInitialSync = false
    }
    userStore.isSyncing = true
  })

  onOwned(Events.OnSyncServerFinish, async () => {
    const scope = captureOwner()
    const generation = syncGeneration
    const current = () => scope.current() && generation === syncGeneration
    const userStore = useUserStore()

    // 存储 IM 用户 ID
    try {
      const selfInfo = await IMSDK.getSelfUserInfo()
      if (!current()) return
      const imUserID = String(unwrapIMData(selfInfo)?.userID || '')
      if (Number(selfInfo?.errCode || 0) !== 0 || imUserID !== scope.owner) {
        userStore.isSyncing = false
        notifySyncFailed(new Error('IM_SYNC_IDENTITY_INVALID'))
        return
      }
      if (imUserID) {
        setCurrentUserID(imUserID)
      }
    } catch (e) {
      if (!current()) return
      console.error('[IM] Failed to get self info:', e)
      userStore.isSyncing = false
      notifySyncFailed(e)
      return
    }

    // The first local conversation query may legitimately be empty while the
    // SDK is still applying the server snapshot. Refresh from the synchronized
    // store before releasing the inbox loading state, otherwise users briefly
    // see an incorrect empty inbox before real conversations arrive.
    const conversationStore = useConversationStore()
    await Promise.allSettled([
      conversationStore.getConversationList(),
      conversationStore.getUnReadCount(),
    ])
    if (!current()) return
    userStore.isSyncing = false
    lastSyncedUserID = getLoginUserIDSync() || lastSyncedUserID
    hasCompletedInitialSync = true
    notifySyncComplete()
    const groupID = conversationStore.currentConversation?.groupID
    if (groupID) void conversationStore.getCurrentMemberInGroup(groupID)
  })

  onOwned(Events.OnSyncServerFailed, (error) => {
    syncGeneration += 1
    const userStore = useUserStore()
    userStore.isSyncing = false
    logIMError('sync', error)
    notifySyncFailed(error)
  })

  onOwned(Events.OnProgress, (result) => {
    const scope = captureOwner()
    const data = unwrapIMData(result) || result || {}
    const clientMsgID = String(data.clientMsgID || data.clientMsgId || '')
    const progress = Number(data.progress)
    if (!clientMsgID || !Number.isFinite(progress)) return
    pendingUploadProgress.set(clientMsgID, progress)
    if (uploadProgressTimers.has(clientMsgID)) return
    uploadProgressTimers.set(clientMsgID, setTimeout(() => {
      uploadProgressTimers.delete(clientMsgID)
      const nextProgress = pendingUploadProgress.get(clientMsgID)
      pendingUploadProgress.delete(clientMsgID)
      if (!scope.current()) return
      useMessageStore().updateMessageUploadProgress(clientMsgID, nextProgress)
    }, 100))
  })

  onOwned(Events.OnSelfInfoUpdated, (info) => {
    const data = unwrapIMData(info)
    if (!data || Number(info?.errCode || 0) !== 0 || String(data.userID || '') !== String(getIMUserID() || '')) return
    const userStore = useUserStore()
    userStore.selfInfo = { ...userStore.selfInfo, ...data }
  })

  onOwned(Events.OnNewRecvMessageRevoked, (revokedInfo) => {
    const messageStore = useMessageStore()
    const data = revokedInfo.data || revokedInfo
    if (data.clientMsgID) {
      // contentType 设为 111 (MessageType.Revoke) 与本地撤回保持一致
      messageStore.updateOneMessage(data.clientMsgID, {
        contentType: 111,
        revokerUserID: data.revokerID || data.revokerUserID || '',
        revokerNickname: data.revokerNickname || '',
        sourceMessageSenderNickname: data.sourceMessageSenderNickname || '',
        isAdminRevoke: Boolean(
          data.isAdminRevoke
          || (data.revokerID && data.sourceMessageSendID && data.revokerID !== data.sourceMessageSendID)
        ),
      })
    }
  })

  const handleCallSignals = (result) => {
    const messages = unwrapIMData(result) || []
    const list = Array.isArray(messages) ? messages : [messages]
    const callStore = useCallStore()
    list.forEach((message) => {
      if (Number(message?.contentType) === 1403) callStore.handleSignalMessage(message)
    })
  }

  onOwned(Events.OnRecvOnlineOnlyMessage, handleCallSignals)
  onOwned(Events.OnRecvOnlineOnlyMessages, handleCallSignals)

  onOwned(Events.OnRecvC2CReadReceipt, (result) => {
    const receipts = result?.data || result || []
    const list = Array.isArray(receipts) ? receipts : [receipts]
    const messageIDs = list.flatMap((receipt) => receipt?.msgIDList || [])
    const readTime = Math.max(0, ...list.map((receipt) => Number(receipt?.readTime || 0)))
    useMessageStore().markMessagesRead(messageIDs, readTime)
  })

  onOwned(Events.OnRecvGroupReadReceipt, (result) => {
    const receipt = result?.data || result || {}
    useMessageStore().updateGroupReadInfo(receipt.groupMessageReadInfo || [])
  })

  onOwned(Events.OnRecvNewMessages, (messages) => {
    const messageStore = useMessageStore()
    const conversationStore = useConversationStore()
    const loginUserID = getLoginUserIDSync()
    const msgArray = (extractIMArray(messages, ['messageList', 'messages']) || []).filter((message) => (
      Number(message?.sessionType) !== 1 || String(message.sendID || '') === loginUserID || String(message.recvID || '') === loginUserID
    ))
    const soundConversations = conversationStore.currentConversation
      ? [...conversationStore.conversationList, conversationStore.currentConversation]
      : conversationStore.conversationList
    const shouldPlaySound = msgArray.some((msg) => shouldPlayMessageSound(
      msg,
      soundConversations,
      loginUserID,
    )) && !useUserStore().isSyncing
    let shouldMarkRead = false
    msgArray.forEach((msg) => {
      if (Number(msg.contentType) === 1403) {
        useCallStore().handleSignalMessage(msg)
        return
      }
      // 处理好友申请确认通知（contentType 1201）
      if (msg.contentType === 1201) {
    //     try {
    //       const detail = JSON.parse(msg.notificationElem?.detail || '')
    //       const request = detail.request
    //       if (request) {
    //         const currentUserID = getLoginUserIDSync()
    //         // 只有申请方（fromUserID）需要处理这个通知
    //         if (request.fromUserID === currentUserID) {
				// console.log('---------------只有申请方（fromUserID）需要处理这个通知')
    //           return
    //         }

    //         const contactStore = useContactStore()
    //         const app = contactStore.recvFriendApplications.find(a => a.fromUserID === request.fromUserID)
    //         if (app) {
    //           app.handleResult = request.handleResult
    //         }
    //         const userID = request.fromUserID
    //         const conversationID = `si_${currentUserID}_${userID}`
    //         const hasConv = conversationStore.conversationList.some(c => c.conversationID === conversationID)
    //         if (!hasConv) {
    //           const newConv = {
    //             conversationID,
    //             conversationType: 1,
    //             userID,
    //             showName: request.fromNickname || userID,
    //             faceURL: request.fromFaceURL,
    //           }
    //           conversationStore.addNewConversations([newConv])
    //         }
    //       }
    //     } catch (e) {
    //       console.error('[IM] Failed to handle friend application notification:', e)
    //     }
        return
      }

      // 过滤掉其他通知消息
      if (msg.contentType >= 1000) {
        return
      }

      // 不在这里创建会话，让OnNewConversation事件处理

      if (conversationStore.isMessageForCurrentConversation(msg)) {
        messageStore.pushNewMessage(msg)
        if (msg.sendID !== loginUserID && conversationStore.chatViewActive) shouldMarkRead = true
      }
    })
    if (shouldPlaySound && isAndroidRuntimeForeground()) playMessageNotificationSound()
    if (shouldMarkRead) scheduleMarkCurrentConversationRead()
  })

  onOwned(Events.OnNewConversation, (conversations) => {
    const conversationStore = useConversationStore()
    conversationStore.addNewConversations(extractIMArray(conversations, ['conversationList']) || [])
  })

  onOwned(Events.OnConversationChanged, (conversations) => {
    const conversationStore = useConversationStore()
    const convArray = extractIMArray(conversations, ['conversationList']) || []
    conversationStore.updateConversations(convArray)
  })

  onOwned(Events.OnTotalUnreadMessageCountChanged, (result) => {
    const conversationStore = useConversationStore()
    conversationStore.applyUnreadCount(unwrapIMData(result))
  })

  onOwned(Events.OnFriendAdded, (friend) => {
    const contactStore = useContactStore()
    contactStore.pushNewFriend(friend.data || friend)
  })

  onOwned(Events.OnFriendDeleted, (friend) => {
    const contactStore = useContactStore()
    const data = friend.data || friend
    contactStore.removeFriend(data.friendUserID || data.userID)
  })

  onOwned(Events.OnFriendInfoChanged, (friend) => {
    const contactStore = useContactStore()
    const data = friend.data || friend
    contactStore.updateFriendInfo(data)
    useConversationStore().updateFriendProfile(data)
  })

  onOwned(Events.OnFriendApplicationAdded, (application) => {
    const contactStore = useContactStore()
    const data = application.data || application

    // 只处理别人发来的申请，不处理自己发起的
    const currentUserID = getLoginUserIDSync()
    if (data.fromUserID === currentUserID) {
      return
    }

    contactStore.pushFriendApplication(data, 'received')
    uni.showToast({
      title: '收到新的好友申请',
      icon: 'none',
      duration: 2000
    })
  })

  onOwned(Events.OnBlackAdded, (black) => {
    const contactStore = useContactStore()
    contactStore.pushBlack(black.data || black)
  })

  onOwned(Events.OnBlackDeleted, (black) => {
    const contactStore = useContactStore()
    const data = black.data || black
    contactStore.removeBlack(data.userID)
  })

  onOwned(Events.OnJoinedGroupAdded, (group) => {
    const contactStore = useContactStore()
    const data = group.data || group
    contactStore.pushGroup(data)
    useConversationStore().setGroupAccessState(data.groupID, Number(data.status) === 2 ? 'dismissed' : 'member')
    const currentUserID = getLoginUserIDSync()
    const isSelfCreatedGroup = currentUserID && String(data.ownerUserID || data.creatorUserID || '') === currentUserID
    if (hasCompletedInitialSync && !isSelfCreatedGroup) enqueueGroupInviteNotice(data)
  })

  onOwned(Events.OnJoinedGroupDeleted, (group) => {
    const contactStore = useContactStore()
    const data = group.data || group
    contactStore.removeGroup(data.groupID)
    const conversations = useConversationStore()
    if (conversations.groupAccessState(data.groupID) !== 'dismissed') conversations.setGroupAccessState(data.groupID, 'left')
  })

  onOwned(Events.OnGroupDismissed, (group) => {
    const data = unwrapIMData(group) || {}
    useConversationStore().setGroupAccessState(data.groupID, 'dismissed')
    useContactStore().removeGroup(data.groupID)
  })

  onOwned(Events.OnGroupMemberDeleted, (member) => {
    const data = unwrapIMData(member) || {}
    if (data.userID !== getLoginUserIDSync()) return
    const conversations = useConversationStore()
    if (conversations.groupAccessState(data.groupID) !== 'dismissed') conversations.setGroupAccessState(data.groupID, 'left')
  })

  onOwned(Events.OnGroupMemberAdded, (member) => {
    const data = unwrapIMData(member) || {}
    if (data.userID === getLoginUserIDSync()) useConversationStore().setGroupAccessState(data.groupID, 'member')
  })

  onOwned(Events.OnGroupInfoChanged, (group) => {
    const contactStore = useContactStore()
    const conversationStore = useConversationStore()
    const data = group.data || group
    contactStore.updateGroupInfo(data)
    if (Number(data.status) === 2) conversationStore.setGroupAccessState(data.groupID, 'dismissed')
    // 如果是当前打开的群，刷新群信息
    if (conversationStore.currentGroup && conversationStore.currentGroup.groupID === data.groupID) {
      conversationStore.currentGroup = { ...conversationStore.currentGroup, ...data }
    }
  })

  onOwned(Events.OnGroupMemberInfoChanged, (member) => {
    const conversationStore = useConversationStore()
    const data = member.data || member
    // 如果是当前群中自己的成员信息变化，刷新角色
    const currentUserID = getLoginUserIDSync()
    if (
      conversationStore.currentGroup &&
      data.groupID === conversationStore.currentGroup.groupID &&
      data.userID === currentUserID
    ) {
      conversationStore.currentMemberInGroup = { ...conversationStore.currentMemberInGroup, ...data }
    }
  })

  onOwned(Events.OnGroupApplicationAdded, (application) => {
    const contactStore = useContactStore()
    const data = application.data || application
    const currentUserID = getLoginUserIDSync()
    const direction = data.userID === currentUserID ? 'sent' : 'received'
    contactStore.pushGroupApplication(data, direction)
    if (direction === 'received') {
      uni.showToast({
        title: `收到新的入群申请${data.groupName ? `：${data.groupName}` : ''}`,
        icon: 'none',
        duration: 2000,
      })
    }
  })

  onOwned(Events.OnFriendApplicationAccepted, async (application) => {
    const contactStore = useContactStore()
    const data = application.data || application
    const direction = data.fromUserID === getLoginUserIDSync() ? 'sent' : 'received'
    contactStore.pushFriendApplication({ ...data, handleResult: 1 }, direction)
    try { await contactStore.getFriendList() } catch { /* The next explicit refresh can recover the list. */ }
  })

  onOwned(Events.OnFriendApplicationRejected, (application) => {
    const contactStore = useContactStore()
    const data = application.data || application
    const direction = data.fromUserID === getLoginUserIDSync() ? 'sent' : 'received'
    contactStore.pushFriendApplication({ ...data, handleResult: -1 }, direction)
  })

  onOwned(Events.OnFriendApplicationDeleted, () => {
    void useContactStore().getFriendApplicationList().catch(() => {})
  })

  onOwned(Events.OnGroupApplicationAccepted, async (application) => {
    const contactStore = useContactStore()
    const data = application.data || application
    const direction = data.userID === getLoginUserIDSync() ? 'sent' : 'received'
    contactStore.pushGroupApplication({ ...data, handleResult: 1 }, direction)
    try { await contactStore.getGroupList() } catch { /* Keep the confirmed application state. */ }
  })

  onOwned(Events.OnGroupApplicationRejected, (application) => {
    const contactStore = useContactStore()
    const data = application.data || application
    const direction = data.userID === getLoginUserIDSync() ? 'sent' : 'received'
    contactStore.pushGroupApplication({ ...data, handleResult: -1 }, direction)
  })

  onOwned(Events.OnGroupApplicationDeleted, () => {
    void useContactStore().getGroupApplicationList().catch(() => {})
  })
}
