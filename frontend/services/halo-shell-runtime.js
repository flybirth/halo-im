import { getOneConversation } from '../composables/useIMSDK.js'
import { SessionType } from '../config/constants.js'
import { useCallStore } from '../store/call.js'
import { useConversationStore } from '../store/conversation.js'
import { useMessageStore } from '../store/message.js'
import { unwrapIMData } from '../utils/imResponse.js'
import { isHaloShell } from './halo-shell.js'

export function bindHaloShellRuntime(target = globalThis) {
  if (!isHaloShell(target.location) || target.__haloShellRuntimeBound) return false
  target.__haloShellRuntimeBound = true
  try {
    target.addEventListener?.('halo:open-chat', (event) => {
      void openHaloNoticeChat(event?.detail || {})
    })
    target.addEventListener?.('halo:open-call', () => {
      openHaloNoticeCall()
    })
  } catch {
    return false
  }
  return true
}

function openHaloNoticeCall() {
  const callStore = useCallStore()
  callStore.startStatusPolling()
  void callStore.pollCallStatus()
  callStore.ensureActiveCallPage()
}

async function openHaloNoticeChat(detail = {}) {
  const conversationID = String(detail.conversationID || '').trim()
  const groupID = String(detail.groupID || '').trim()
  const userID = String(detail.userID || detail.senderID || detail.sendID || '').trim()
  const conversationStore = useConversationStore()
  const messageStore = useMessageStore()
  let conversation = conversationID
    ? conversationStore.conversationList.find((item) => item?.conversationID === conversationID)
    : null
  if (!conversation && (groupID || userID)) {
    try {
      const response = await getOneConversation({
        sourceID: groupID || userID,
        sessionType: groupID ? SessionType.Group : SessionType.Single,
      })
      conversation = unwrapIMData(response) || response
    } catch {
      return
    }
  }
  if (!conversation?.conversationID) return
  if (messageStore.lastConversationID !== conversation.conversationID) messageStore.resetMessageState()
  conversationStore.setCurrentConversation(conversation)
  uni.navigateTo({ url: '/pages/conversation/chat/index' })
}
