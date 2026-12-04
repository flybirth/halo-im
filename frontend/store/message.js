import { defineStore } from 'pinia'
import { ref } from 'vue'
import { IMSDK, getConversationHistoryClearBoundary, getConversationHistoryClearedIDs } from '@/composables/useIMSDK.js'
import { historyMessageSurvivesClear } from '../utils/conversationHistoryClear.js'
import { normalizeIMObject, normalizeIMObjectList, parseIMContainer, unwrapIMData } from '../utils/imResponse.js'
import { logIMError } from '../utils/imError.js'
import { getAuthSessionID, getIMUserID } from '../utils/storage.js'

const HISTORY_RETRY_DELAYS = [350, 850]
const MAX_ACTIVE_MESSAGES = 1000
const MAX_CACHED_MESSAGES = 300
const wait = (duration) => new Promise((resolve) => setTimeout(resolve, duration))

function messageIdentity(message) {
  return String(message?.clientMsgID || message?.serverMsgID || '')
}

function mergeMessages(messages) {
  const seen = new Set()
  return messages.filter((message) => {
    const identity = messageIdentity(message)
    if (!identity) return true
    if (seen.has(identity)) return false
    seen.add(identity)
    return true
  })
}

export const useMessageStore = defineStore('message', () => {
  const historyMessageList = ref([])
  const hasMoreMessage = ref(true)
  const lastConversationID = ref('')
  // 按会话ID缓存消息，避免SDK返回空时丢失数据
  const messageCache = ref({})
  const historyLoadStatus = ref('idle')
  const historyLoadError = ref('')

  function historyClearFilter(conversationID, minSeq = getConversationHistoryClearBoundary(conversationID)) {
    // Both getters are scoped by the IM service to its current owner, auth
    // session and origin. Never keep a second cross-account ID tombstone here.
    // Native returns a zero boundary and retains its existing clear behavior.
    const clearedIDs = minSeq > 0 ? getConversationHistoryClearedIDs(conversationID) : []
    return message => historyMessageSurvivesClear(message, minSeq, clearedIDs)
  }

  function saveToCache(conversationID) {
    if (conversationID && historyMessageList.value.length > 0) {
      messageCache.value[conversationID] = historyMessageList.value.slice(-MAX_CACHED_MESSAGES)
    }
  }

  function loadFromCache(conversationID) {
    return (messageCache.value[conversationID] || []).filter(historyClearFilter(conversationID))
  }

  async function refreshLatestHistory(conversationID) {
    if (lastConversationID.value !== conversationID) return
    const owner = getIMUserID()
    const session = getAuthSessionID()
    const response = await IMSDK.getAdvancedHistoryMessageList({
      conversationID, startClientMsgID: '', count: 100, lastMinSeq: 0,
    })
    if (lastConversationID.value !== conversationID || getIMUserID() !== owner || getAuthSessionID() !== session) return
    const data = normalizeHistoryResponse(response)
    if (!data) return
    const survives = historyClearFilter(conversationID)
    const latest = normalizeIMObjectList(data.messageList)
    historyMessageList.value = mergeMessages([...historyMessageList.value, ...latest].filter(survives))
      .sort((left, right) => Number(left.sendTime || 0) - Number(right.sendTime || 0))
      .slice(-MAX_ACTIVE_MESSAGES)
    saveToCache(conversationID)
  }

  async function getHistoryMessageList(params) {
    historyLoadStatus.value = 'loading'
    historyLoadError.value = ''
    let lastError = null
    for (let attempt = 0; attempt <= HISTORY_RETRY_DELAYS.length; attempt += 1) {
      try {
        const res = await IMSDK.getAdvancedHistoryMessageList({
          conversationID: params.conversationID,
          startClientMsgID: params.startClientMsgID || '',
          count: params.count || 20,
          lastMinSeq: params.lastMinSeq || 0,
        })
        const data = normalizeHistoryResponse(res)
        if (!data) throw new Error('MESSAGE_HISTORY_RESPONSE_INVALID')

        const minSeq = getConversationHistoryClearBoundary(params.conversationID)
        const survives = historyClearFilter(params.conversationID, minSeq)
        const msgList = normalizeIMObjectList(data.messageList).filter(survives)
        if (params.startClientMsgID) {
          historyMessageList.value = mergeMessages([...msgList, ...historyMessageList.value].filter(survives))
            .slice(0, MAX_ACTIVE_MESSAGES)
        } else if (msgList.length > 0 || minSeq > 0) {
          const newer = minSeq > 0 ? (lastConversationID.value === params.conversationID ? historyMessageList.value : loadFromCache(params.conversationID)).filter(survives) : []
          historyMessageList.value = mergeMessages([...newer, ...msgList]).slice(-MAX_ACTIVE_MESSAGES)
        } else {
          const cached = loadFromCache(params.conversationID)
          historyMessageList.value = cached.length > 0 ? cached : []
        }

        lastConversationID.value = params.conversationID
        hasMoreMessage.value = !data.isEnd && msgList.length >= (params.count || 20)
        historyLoadStatus.value = 'ready'
        return { ...data, messageList: msgList }
      } catch (error) {
        lastError = error
        if (attempt < HISTORY_RETRY_DELAYS.length) {
          await wait(HISTORY_RETRY_DELAYS[attempt])
          continue
        }
      }
    }

    const cached = loadFromCache(params.conversationID)
    if (cached.length > 0) historyMessageList.value = cached
    hasMoreMessage.value = false
    historyLoadStatus.value = 'error'
    historyLoadError.value = logIMError('history', lastError, {
      conversationID: params.conversationID,
      attempts: HISTORY_RETRY_DELAYS.length + 1,
    }).userMessage
    return null
  }

  function pushNewMessage(msg) {
    const message = normalizeIMObject(msg)
    if (!message) return
    if (!historyClearFilter(lastConversationID.value)(message)) return
    const identity = messageIdentity(message)
    if (identity && historyMessageList.value.some((item) => messageIdentity(item) === identity)) return
    historyMessageList.value = [...historyMessageList.value, message].slice(-MAX_ACTIVE_MESSAGES)
    // 同时更新缓存
    if (lastConversationID.value) {
      saveToCache(lastConversationID.value)
    }
  }

  function updateOneMessage(clientMsgID, updates) {
    const idx = historyMessageList.value.findIndex(
      (m) => m.clientMsgID === clientMsgID
    )
    if (idx > -1) {
      if (!historyClearFilter(lastConversationID.value)({ ...historyMessageList.value[idx], ...updates })) {
        historyMessageList.value = historyMessageList.value.filter((_, index) => index !== idx)
        if (lastConversationID.value) saveToCache(lastConversationID.value)
        return
      }
      historyMessageList.value[idx] = {
        ...historyMessageList.value[idx],
        ...updates,
      }
      historyMessageList.value = [...historyMessageList.value]
      // 同时更新缓存
      if (lastConversationID.value) {
        saveToCache(lastConversationID.value)
      }
    }
  }

  function markMessagesRead(messageIDs, readTime = 0) {
    const ids = new Set((messageIDs || []).filter(Boolean))
    if (!ids.size) return
    let changed = false
    historyMessageList.value = historyMessageList.value.map((message) => {
      if (!ids.has(message.clientMsgID) && !ids.has(message.serverMsgID)) return message
      changed = true
      return {
        ...message,
        isRead: true,
        attachedInfoElem: {
          ...(message.attachedInfoElem || {}),
          hasReadTime: readTime || message.attachedInfoElem?.hasReadTime || 0,
        },
      }
    })
    if (changed && lastConversationID.value) saveToCache(lastConversationID.value)
  }

  function updateGroupReadInfo(readInfoList) {
    const infoMap = new Map()
    ;(readInfoList || []).forEach((info) => {
      if (info?.clientMsgID) infoMap.set(info.clientMsgID, info)
      if (info?.serverMsgID) infoMap.set(info.serverMsgID, info)
    })
    if (!infoMap.size) return
    let changed = false
    historyMessageList.value = historyMessageList.value.map((message) => {
      const info = infoMap.get(message.clientMsgID) || infoMap.get(message.serverMsgID)
      if (!info) return message
      changed = true
      return {
        ...message,
        attachedInfoElem: {
          ...(message.attachedInfoElem || {}),
          groupHasReadInfo: {
            hasReadCount: Number(info.hasReadCount || 0),
            unreadCount: Number(info.unreadCount || 0),
            readUserIDs: Array.isArray(info.readUserIDs) ? info.readUserIDs : [],
            unreadUserIDs: Array.isArray(info.unreadUserIDs) ? info.unreadUserIDs : [],
          },
        },
      }
    })
    if (changed && lastConversationID.value) saveToCache(lastConversationID.value)
  }

  function removeMessage(clientMsgID) {
    historyMessageList.value = historyMessageList.value.filter(
      (m) => m.clientMsgID !== clientMsgID
    )
  }

  function resetMessageState() {
    // 切换会话前，把当前消息存入缓存
    if (lastConversationID.value) {
      saveToCache(lastConversationID.value)
    }
    historyMessageList.value = []
    hasMoreMessage.value = true
    lastConversationID.value = ''
    historyLoadStatus.value = 'idle'
    historyLoadError.value = ''
  }

  function clearConversationMessages(conversationID, minSeq = 0) {
    const targetID = String(conversationID || lastConversationID.value || '')
    if (Number.isSafeInteger(minSeq) && minSeq > 0) {
      const survives = historyClearFilter(targetID, minSeq)
      if (targetID && messageCache.value[targetID]) messageCache.value = { ...messageCache.value, [targetID]: messageCache.value[targetID].filter(survives) }
      if (lastConversationID.value === targetID) {
        historyMessageList.value = historyMessageList.value.filter(survives)
        hasMoreMessage.value = false; historyLoadStatus.value = 'ready'; historyLoadError.value = ''
      }
      return
    }
    if (targetID) {
      const nextCache = { ...messageCache.value }
      delete nextCache[targetID]
      messageCache.value = nextCache
    }

    if (!targetID || lastConversationID.value === targetID) {
      historyMessageList.value = []
      hasMoreMessage.value = false
      lastConversationID.value = targetID
      historyLoadStatus.value = 'ready'
      historyLoadError.value = ''
    }
  }

  function updateMessageUploadProgress(clientMsgID, progress) {
    const value = Number(progress)
    if (!clientMsgID || !Number.isFinite(value)) return
    updateOneMessage(clientMsgID, {
      uploadProgress: Math.max(0, Math.min(100, Math.round(value))),
    })
  }

  function setHistoryLoadError(message) {
    historyLoadStatus.value = 'error'
    historyLoadError.value = message || '消息暂时无法加载，请稍后重试'
  }

  return {
    historyMessageList,
    hasMoreMessage,
    lastConversationID,
    historyLoadStatus,
    historyLoadError,
    getHistoryMessageList,
    refreshLatestHistory,
    pushNewMessage,
    updateOneMessage,
    updateMessageUploadProgress,
    markMessagesRead,
    updateGroupReadInfo,
    removeMessage,
    setHistoryLoadError,
    resetMessageState,
    clearConversationMessages,
  }
})

function normalizeHistoryResponse(response) {
  const data = unwrapIMData(response)
  if (!data || Array.isArray(data) || typeof data !== 'object') return null
  const messageList = parseIMContainer(data.messageList)
  if (!Array.isArray(messageList)) return null
  return { ...data, messageList }
}
