import { defineStore } from 'pinia'
import { ref } from 'vue'
import { IMSDK, getLoginUserIDSync, getConversationHistoryClearBoundary, getConversationHistoryClearedIDs } from '@/composables/useIMSDK.js'
import { conversationAfterHistoryClear } from '../utils/conversationHistoryClear.js'
import { conversationSort } from '../utils/imCommon.js'
import { SessionType } from '../config/constants.js'
import { useContactStore } from './contact.js'
import { getIMUserID, getAuthSessionID, isRetiredCustomerService } from '../utils/storage.js'
import { extractIMArray, normalizeIMObject, unwrapIMData } from '../utils/imResponse.js'
import { updateUnreadBadge } from '../utils/appBadge.js'
import { readGroupMembership } from '../utils/groupAccess.js'
import { getAuthoritativeGroupMembership } from '../api/openim.js'

export const useConversationStore = defineStore('conversation', () => {
  const conversationList = ref([])
  const currentConversation = ref(null)
  const chatViewActive = ref(false)
  const unReadCount = ref(0)
  const currentGroup = ref(null)
  const currentMemberInGroup = ref(null)
  const groupAccess = ref({})
  const groupAccessRequests = new Map()
  const groupAccessVersions = new Map()
  let groupAccessEpoch = 0
  let groupContextTarget = ''
  const conversationLoadStatus = ref('idle')
  const conversationLoadError = ref('')
  let conversationLoadRequestID = 0
  let unreadRequestID = 0
  let ownerEpoch = 0
  let ownerIdentity = ''
  let conversationRevision = 0
  const conversationFieldVersions = new Map()
  const conversationRemovals = new Map()

  function recordConversationChange(conversation) {
    const id = conversation?.conversationID
    if (!id) return
    const fields = conversationFieldVersions.get(id) || new Map()
    const version = ++conversationRevision
    for (const [field, value] of Object.entries(conversation)) {
      if (field !== 'conversationID') fields.set(field, { version, value })
    }
    conversationFieldVersions.set(id, fields)
  }

  // A list response is a snapshot from request start. Overlay only fields
  // changed afterwards; keep unrelated snapshot rows and newer added rows.
  function reconcileConversationSnapshot(list, revision) {
    const rows = new Map()
    for (const raw of list) {
      const conversation = normalizeConversation(raw)
      const id = conversation?.conversationID
      if (!id || isRetiredConversation(conversation) || (conversationRemovals.get(id) || 0) > revision) continue
      const changes = {}
      for (const [field, change] of conversationFieldVersions.get(id) || []) {
        if (change.version > revision) changes[field] = change.value
      }
      rows.set(id, { ...conversation, ...changes })
    }
    for (const conversation of conversationList.value) {
      const id = conversation.conversationID
      if (rows.has(id) || (conversationRemovals.get(id) || 0) > revision) continue
      if ([...(conversationFieldVersions.get(id)?.values() || [])].some(change => change.version > revision)) rows.set(id, conversation)
    }
    return conversationSort([...rows.values()])
  }

  function captureOwner() {
    const owner = String(getIMUserID() || '')
    const session = String(getAuthSessionID() || '')
    const identity = JSON.stringify([owner, session])
    if (ownerIdentity && ownerIdentity !== identity) resetConversationState()
    ownerIdentity = identity
    const epoch = ownerEpoch
    return () => Boolean(owner) && owner === String(getIMUserID() || '')
      && owner === String(getLoginUserIDSync() || '')
      && session === String(getAuthSessionID() || '') && epoch === ownerEpoch
  }

  const conversationRetryDelays = [250, 750]

  function isEmptyConversationSnapshotError(error) {
    const message = String(error?.errMsg || error?.message || '')
    return Number(error?.errCode) === 10006
      && message.includes('Cannot convert undefined or null to object')
  }

  async function getConversationList(retryCount = 0, skipRetry = false, requestID = 0, ownership = null, snapshotRevision = null) {
    const owns = ownership || captureOwner()
    if (!owns()) return null
    const activeRequestID = requestID || ++conversationLoadRequestID
    const revision = snapshotRevision ?? conversationRevision
    const current = () => owns() && activeRequestID === conversationLoadRequestID
    if (!current()) return null
    conversationLoadStatus.value = 'loading'
    conversationLoadError.value = ''
    try {
      const res = await IMSDK.getConversationListSplit({ offset: 0, count: 100 })

      if (res?.errCode && res.errCode !== 0) {
        throw new Error('CONVERSATION_LOAD_FAILED')
      }
      const list = extractIMArray(res, ['conversationList', 'list'])
      if (!list) {
        throw new Error('CONVERSATION_LOAD_INVALID')
      }
      if (!current()) return null

      const contactStore = useContactStore()
      conversationList.value = reconcileConversationSnapshot(list, revision)
      conversationLoadStatus.value = 'ready'

      // Friend profile enrichment is useful but not required to render an
      // already valid conversation snapshot. It must never turn the inbox
      // into an error screen when the contact request is temporarily down.
      if (contactStore.friendList.length === 0) {
        Promise.resolve()
          .then(() => current() ? contactStore.getFriendList() : undefined)
          .then(() => {
            if (!current()) return
            conversationList.value = conversationSort(
              conversationList.value.map(normalizeConversation).filter(Boolean)
            )
          })
          .catch(() => {})
      }
      return conversationList.value
    } catch (error) {
      if (!current()) return null
      // OpenIM SDK 3.8.3 rejects an otherwise valid empty inbox because its
      // local conversation cache returns null for a brand-new account. Treat
      // this SDK boundary bug as the confirmed empty state, not a network
      // failure, so first-time H5 registration lands on "暂无消息".
      if (isEmptyConversationSnapshotError(error)) {
        conversationList.value = reconcileConversationSnapshot([], revision)
        conversationLoadStatus.value = 'ready'
        conversationLoadError.value = ''
        return conversationList.value
      }
      if (!skipRetry && retryCount < conversationRetryDelays.length) {
        await new Promise((resolve) => setTimeout(resolve, conversationRetryDelays[retryCount]))
        if (!current()) return null
        return getConversationList(retryCount + 1, false, activeRequestID, owns, revision)
      }
      conversationLoadStatus.value = 'error'
      conversationLoadError.value = '消息加载失败，请检查网络后重试'
      return null
    }
  }

  async function getUnReadCount(retryCount = 0, ownership = null, requestID = 0) {
    const owns = ownership || captureOwner()
    if (!owns()) return
    const activeRequestID = requestID || ++unreadRequestID
    const current = () => owns() && activeRequestID === unreadRequestID
    if (!current()) return
    try {
      const res = await IMSDK.getTotalUnreadMsgCount()
      if (!current()) return
      const count = Number(unwrapIMData(res))
      if (Number(res?.errCode || 0) !== 0 || !Number.isSafeInteger(count) || count < 0) throw new Error('UNREAD_LOAD_INVALID')
      unReadCount.value = count
      updateUnreadBadge(unReadCount.value)
    } catch {
      if (!current()) return
      if (retryCount < 3) {
        await new Promise(resolve => setTimeout(resolve, 1000))
        if (!current()) return
        return getUnReadCount(retryCount + 1, owns, activeRequestID)
      }
      // A failed count query is not evidence that known unread messages vanished.
    }
  }

  function markConversationDataReady() {
    conversationLoadStatus.value = 'ready'
    conversationLoadError.value = ''
  }

  function applyUnreadCount(value) {
    if (value == null || typeof value === 'boolean' || (typeof value === 'string' && !value.trim())) return
    const count = Number(value)
    if (!Number.isSafeInteger(count) || count < 0) return
    unreadRequestID += 1
    unReadCount.value = count
    updateUnreadBadge(count)
  }

  function addNewConversations(list) {
    const newList = [...conversationList.value]
    const convArray = (Array.isArray(list) ? list : [list])
      .map(normalizeConversation)
      .filter((conversation) => conversation && !isRetiredConversation(conversation))
    convArray.forEach((conv) => {
      conversationRemovals.delete(conv.conversationID)
      recordConversationChange(conv)
      const idx = newList.findIndex((c) => c.conversationID === conv.conversationID)
      if (idx > -1) {
        newList[idx] = { ...newList[idx], ...conv }
      } else {
        newList.push(conv)
      }
    })
    conversationList.value = conversationSort(newList)
    if (convArray.some((conversation) => conversation?.conversationID)) markConversationDataReady()
  }

  function updateConversations(list) {
    const newList = [...conversationList.value]
    const convArray = (Array.isArray(list) ? list : [list])
      .map(normalizeConversation)
      .filter((conversation) => conversation && !isRetiredConversation(conversation))
    convArray.forEach((conv) => {
      recordConversationChange(conv)
      const idx = newList.findIndex((c) => c.conversationID === conv.conversationID)
      if (idx > -1) {
        newList[idx] = { ...newList[idx], ...conv }
      }
    })
    conversationList.value = conversationSort(newList)
    if (convArray.some((conversation) => conversation?.conversationID)) markConversationDataReady()
  }

  function markConversationReadLocally(conversationID) {
    const index = conversationList.value.findIndex((conversation) => conversation.conversationID === conversationID)
    if (index < 0) return
    const unreadCount = Math.max(0, Number(conversationList.value[index].unreadCount || 0))
    recordConversationChange({ conversationID, unreadCount: 0 })
    unreadRequestID += 1
    conversationList.value[index] = { ...conversationList.value[index], unreadCount: 0 }
    if (currentConversation.value?.conversationID === conversationID) {
      currentConversation.value = { ...currentConversation.value, unreadCount: 0 }
    }
    unReadCount.value = Math.max(0, Number(unReadCount.value || 0) - unreadCount)
    updateUnreadBadge(unReadCount.value)
  }

  function removeConversation(conversationID) {
    conversationRemovals.set(conversationID, ++conversationRevision)
    conversationFieldVersions.delete(conversationID)
    conversationList.value = conversationList.value.filter(
      (conversation) => conversation.conversationID !== conversationID
    )
    if (currentConversation.value?.conversationID === conversationID) {
      currentConversation.value = null
    }
  }

  async function getCurrentGroup(groupID) {
    const owns = captureOwner()
    if (!owns()) return
    groupContextTarget = groupID
    const epoch = groupAccessEpoch
    const userID = getLoginUserIDSync()
    try {
      const res = await IMSDK.getSpecifiedGroupsInfo([groupID])
      const list = extractIMArray(res, ['groupList'])
      if (!list || !owns() || epoch !== groupAccessEpoch || userID !== getLoginUserIDSync()) return
      const group = list.find((item) => item.groupID === groupID)
      if (Number(group?.status) === 2) setGroupAccessState(groupID, 'dismissed')
      if (groupContextTarget === groupID) {
        currentGroup.value = group || null
      }
    } catch {}
  }

  function groupAccessState(groupID) {
    return groupAccess.value[groupID] || 'unknown'
  }

  function setGroupAccessState(groupID, status) {
    if (!groupID) return
    groupAccessVersions.set(groupID, (groupAccessVersions.get(groupID) || 0) + 1)
    groupAccess.value = { ...groupAccess.value, [groupID]: status }
    if (status !== 'member' && currentMemberInGroup.value?.groupID === groupID) currentMemberInGroup.value = null
  }

  async function getCurrentMemberInGroup(groupID) {
    if (!groupID) return 'unavailable'
    const owns = captureOwner()
    if (!owns()) return 'unavailable'
    groupContextTarget = groupID
    const version = groupAccessVersions.get(groupID) || 0
    const existing = groupAccessRequests.get(groupID)
    if (existing?.version === version && existing.owns()) return existing.promise
    const epoch = groupAccessEpoch
    const userID = getLoginUserIDSync()
    const previous = groupAccessState(groupID)
    const terminal = previous === 'left' || previous === 'dismissed'
    if (!terminal) groupAccess.value = { ...groupAccess.value, [groupID]: 'checking' }
    const isCurrent = () => owns() && epoch === groupAccessEpoch && userID === getLoginUserIDSync()
      && version === (groupAccessVersions.get(groupID) || 0)
    const request = { version, promise: null, owns }
    request.promise = (async () => {
      try {
        if (!userID) throw new Error('GROUP_MEMBERSHIP_UNAVAILABLE')
        const joined = await getAuthoritativeGroupMembership(groupID, userID)
        let member = null
        if (joined && isCurrent()) {
          try {
            const res = await IMSDK.getSpecifiedGroupMembersInfo({ groupID, userIDList: [userID] })
            member = readGroupMembership(res, groupID, userID).member
          } catch { /* Membership is already server-confirmed; missing role grants no admin privileges. */ }
        }
        if (!isCurrent()) return groupAccessState(groupID)
        // A dismissed group can still retain member records for history.
        // Only the authoritative membership result (or a newer join event)
        // can restore a previously left group; native member cache cannot.
        const status = previous === 'dismissed' ? previous : joined ? 'member' : 'left'
        groupAccess.value = { ...groupAccess.value, [groupID]: status }
        if (groupContextTarget === groupID) {
          currentMemberInGroup.value = status === 'member' ? member : null
        }
      } catch {
        if (isCurrent() && !terminal) {
          groupAccess.value = { ...groupAccess.value, [groupID]: 'unavailable' }
          if (currentMemberInGroup.value?.groupID === groupID) currentMemberInGroup.value = null
        }
      } finally {
        if (groupAccessRequests.get(groupID) === request) groupAccessRequests.delete(groupID)
      }
      return groupAccessState(groupID)
    })()
    groupAccessRequests.set(groupID, request)
    return request.promise
  }

  function setCurrentConversation(conv) {
    currentConversation.value = normalizeConversation(conv)
    try {
      if (typeof window !== 'undefined') {
        window.dispatchEvent(new CustomEvent('halo:conversation', { detail: currentConversation.value }))
      }
    } catch { /* Native shell capture is optional. */ }
    const groupID = currentConversation.value?.groupID
    groupContextTarget = groupID || ''
    if (currentGroup.value?.groupID !== groupID) currentGroup.value = null
    if (currentMemberInGroup.value?.groupID !== groupID) currentMemberInGroup.value = null
  }

  function setChatViewActive(active) {
    chatViewActive.value = Boolean(active)
  }

  function isMessageForCurrentConversation(message) {
    const conversation = currentConversation.value
    if (!conversation || !message) return false
    const conversationID = String(conversation.conversationID || '')
    const messageConversationID = String(message.conversationID || '')
    if (conversationID && messageConversationID) return conversationID === messageConversationID
    const sessionType = Number(message.sessionType || message.session_type)
    if (Number(conversation.conversationType) !== sessionType) return false
    if (sessionType === SessionType.Group) {
      const groupID = String(conversation.groupID || '')
      return Boolean(groupID) && groupID === String(message.groupID || '')
    }
    const peerID = String(conversation.userID || '')
    if (!peerID) return false
    return peerID === String(message.sendID || '') || peerID === String(message.recvID || '')
  }

  function normalizeConversation(conv) {
    conv = normalizeIMObject(conv)
    if (!conv) return null
    conv = conversationAfterHistoryClear(conv, getConversationHistoryClearBoundary(conv.conversationID), conversationList.value.find(item => item.conversationID === conv.conversationID), getConversationHistoryClearedIDs(conv.conversationID))
    const conversationType = Number(conv.conversationType ?? conv.sessionType)
    if (Number.isFinite(conversationType) && conversationType > 0 && conv.conversationType !== conversationType) {
      conv = { ...conv, conversationType }
    }
    if (!conv || conv.conversationType !== SessionType.Single || !conv.userID) return conv
    const friend = useContactStore().friendList.find((item) => (
      (item.friendUserID || item.userID) === conv.userID
    ))
    if (!friend) return conv
    return {
      ...conv,
      showName: friend.remark || friend.nickname || conv.showName || conv.userID,
      faceURL: friend.faceURL || conv.faceURL || '',
    }
  }

  function isRetiredConversation(conversation) {
    return conversation?.conversationType === SessionType.Single
      && isRetiredCustomerService(conversation.userID)
  }

  function updateFriendProfile(friend) {
    const profile = friend?.friendInfo || friend
    const friendUserID = profile?.friendUserID || profile?.userID
    if (!friendUserID) return
    conversationList.value = conversationSort(conversationList.value.map((conversation) => (
      conversation.userID === friendUserID ? normalizeConversation(conversation) : conversation
    )))
    if (currentConversation.value?.userID === friendUserID) {
      currentConversation.value = normalizeConversation(currentConversation.value)
    }
  }

  function resetConversationState() {
    ownerEpoch += 1
    unreadRequestID += 1
    conversationLoadRequestID += 1
    conversationRevision += 1
    conversationFieldVersions.clear()
    conversationRemovals.clear()
    groupAccessEpoch += 1
    groupContextTarget = ''
    groupAccessRequests.clear()
    groupAccessVersions.clear()
    groupAccess.value = {}
    conversationList.value = []
    currentConversation.value = null
    chatViewActive.value = false
    currentGroup.value = null
    currentMemberInGroup.value = null
    unReadCount.value = 0
    updateUnreadBadge(0)
    conversationLoadStatus.value = 'idle'
    conversationLoadError.value = ''
  }

  return {
    conversationList,
    currentConversation,
    chatViewActive,
    unReadCount,
    currentGroup,
    currentMemberInGroup,
    groupAccess,
    groupAccessState,
    setGroupAccessState,
    conversationLoadStatus,
    conversationLoadError,
    getConversationList,
    getUnReadCount,
    applyUnreadCount,
    addNewConversations,
    updateConversations,
    markConversationReadLocally,
    removeConversation,
    getCurrentGroup,
    getCurrentMemberInGroup,
    setCurrentConversation,
    setChatViewActive,
    isMessageForCurrentConversation,
    updateFriendProfile,
    resetConversationState,
  }
})
