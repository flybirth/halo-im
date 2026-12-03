<template>
  <view
    class="conversation-page"
    :style="{ '--message-status-bar-height': `${statusBarHeight}px` }"
  >
    <view class="message-header">
      <button class="header-edit" :class="{ active: editing }" @click="toggleEditing">{{ editing ? '完成' : '编辑' }}</button>
      <text class="header-title">聊天</text>
      <view class="header-actions">
        <button class="header-icon-button" aria-label="添加联系人" @click="showActions"><image class="header-action-icon" src="/static/icons/reference-user-plus.png" mode="aspectFit" /></button>
        <button class="header-icon-button" aria-label="写新消息" @click="showNewConversationComposer"><image class="header-action-icon" src="/static/icons/reference-square-pen.png" mode="aspectFit" /></button>
      </view>
    </view>

    <!-- 搜索栏 -->
    <view class="search-bar" @click="goSearch">
      <image class="search-icon" src="/static/icons/search.png" mode="aspectFit" />
      <text class="search-placeholder">搜索</text>
    </view>

    <view v-if="editing" class="edit-action-bar">
      <button class="edit-action-button" @click="toggleSelectAll">
        {{ selectedConversationIDs.length === conversationList.length ? '取消全选' : '全选' }}
      </button>
      <text class="edit-selection-count">已选中 {{ selectedConversationIDs.length }} 项</text>
      <view class="edit-action-group">
        <button class="edit-action-button" :disabled="selectedConversationIDs.length === 0" @click="markSelectedAsRead">标记已读</button>
        <button class="edit-action-button is-danger" :disabled="selectedConversationIDs.length === 0" @click="deleteSelectedConversations">
          <image class="edit-trash-icon" src="/static/icons/reference-trash-2.png" mode="aspectFit" aria-hidden="true" />
          <text>删除</text>
        </button>
      </view>
    </view>

    <!-- 会话列表 -->
    <scroll-view
      class="conversation-list"
      scroll-y
      :refresher-enabled="true"
      :refresher-triggered="refreshing"
      @refresherrefresh="onRefresh"
    >
      <view v-if="refundNotice && !editing" class="group-invite-notice" @click="openRefundNotice">
        <view class="group-invite-notice-icon"><text>退</text></view>
        <view class="group-invite-notice-copy">
          <text class="group-invite-notice-title">系统通知 · 群红包退款</text>
          <text class="group-invite-notice-note">群已解散，已退回 {{ refundNotice.refunded }} 积分</text>
        </view>
        <button class="group-invite-notice-close" aria-label="关闭退款提示" @click.stop="dismissRefundNotice">×</button>
      </view>
      <view v-if="pendingGroupInviteNotice" class="group-invite-notice" @click="openInvitedGroup">
        <view class="group-invite-notice-icon"><image src="/static/icons/reference-users-blue.png" mode="aspectFit" /></view>
        <view class="group-invite-notice-copy">
          <text class="group-invite-notice-title">你已加入“{{ pendingGroupInviteNotice.groupName }}”</text>
          <text class="group-invite-notice-note">点击进入群聊</text>
        </view>
        <button class="group-invite-notice-close" aria-label="关闭入群提示" @click.stop="dismissInvitedGroup">×</button>
      </view>
      <view v-if="conversationLoadStatus === 'error'" class="conversation-error-state">
        <text class="state-title">消息加载失败</text>
        <text class="state-description">{{ conversationLoadError }}</text>
        <button class="state-retry" @click="retryConversationLoad">重新加载</button>
      </view>
      <view
        v-else-if="(conversationLoadStatus !== 'ready' || isSyncing) && conversationList.length === 0"
        class="conversation-skeleton-list"
        role="status"
        aria-label="正在加载聊天"
      >
        <view v-for="index in 7" :key="index" class="conversation-skeleton-row" aria-hidden="true">
          <view class="skeleton-avatar" />
          <view class="skeleton-content">
            <view class="skeleton-line skeleton-name" />
            <view class="skeleton-line skeleton-message" />
          </view>
          <view class="skeleton-line skeleton-time" />
        </view>
      </view>
      <view v-else-if="conversationLoadStatus === 'ready' && !isSyncing && conversationList.length === 0 && !refreshing" class="empty-wrapper">
        <EmptyState text="暂无消息" hint="点击右上角开始新会话或添加好友" />
      </view>

      <view
        v-for="(conv, index) in conversationList"
        :key="conv.conversationID"
        class="conversation-item"
        :class="{ 'has-unread': conv.unreadCount > 0, 'is-pinned': conv.isPinned, 'is-last': index === conversationList.length - 1, 'is-editing': editing, 'is-selected': isConversationSelected(conv) }"
        @click="goChat(conv)"
        @longpress="handleConversationLongPress(conv)"
      >
        <view v-if="editing" class="selection-shell" aria-hidden="true">
          <view class="selection-checkbox" :class="{ checked: isConversationSelected(conv) }">
            <image v-if="isConversationSelected(conv)" class="selection-check-icon" src="/static/icons/reference-check.png" mode="aspectFit" />
          </view>
        </view>
        <view class="item-avatar">
          <MyAvatar
            :src="conv.faceURL"
            :name="conv.showName"
            :user-id="conv.userID"
            :size="108"
          />
        </view>

        <view class="item-content">
          <view class="item-top">
            <view class="item-identity">
              <text class="item-name text-ellipsis">{{ isOfficialCustomerService(conv.userID) ? 'LINKX 官方客服' : (conv.showName || '未知') }}</text>
              <OfficialBadge v-if="isOfficialCustomerService(conv.userID)" compact />
            </view>
            <view class="item-time-wrap">
              <text v-if="getDeliveryStatus(conv)" class="delivery-status" :aria-label="getDeliveryStatus(conv) === '✓✓' ? '已读' : '已发送'">{{ getDeliveryStatus(conv) }}</text>
              <text class="item-time" :class="{ unread: conv.unreadCount > 0 }">{{ formatTime(conv.latestMsgSendTime) }}</text>
            </view>
          </view>
          <view class="item-bottom">
            <view class="item-msg-line" :class="{ 'mentions-me': isConversationMentioningMe(conv) }">
              <text v-if="isConversationMentioningMe(conv)" class="mention-me-label">[有人@我]</text>
              <text class="item-msg text-ellipsis">{{ getLastMsg(conv) }}</text>
            </view>
            <view class="item-meta">
              <text v-if="conv.isPinned" class="pin-tag">置顶</text>
              <view v-if="conv.unreadCount > 0" class="badge">
                <text class="badge-text">{{ conv.unreadCount > 99 ? '99+' : conv.unreadCount }}</text>
              </view>
            </view>
          </view>
        </view>
      </view>

      <view v-if="conversationList.length > 0" class="list-end">
        <view class="list-end-line" />
        <text>已显示全部会话</text>
        <view class="list-end-line" />
      </view>
    </scroll-view>

    <view v-if="showQuickActions" class="quick-action-mask" @click="closeQuickActions">
      <view class="quick-action-popover" role="dialog" aria-modal="true" aria-label="添加与群聊" @click.stop>
        <button class="quick-action-item" @click="openAddContact">
          <image class="quick-action-icon" src="/static/icons/reference-user-plus.png" mode="aspectFit" aria-hidden="true" />
          <text class="quick-action-title">添加好友</text>
        </button>
        <button class="quick-action-item" @click="openCreateGroup">
          <image class="quick-action-icon" src="/static/icons/reference-users-indigo.png" mode="aspectFit" aria-hidden="true" />
          <text class="quick-action-title">发起群聊</text>
        </button>
      </view>
    </view>

    <view v-if="showNewChatModal" class="new-chat-mask" @click="closeNewConversationComposer">
      <view class="new-chat-dialog" role="dialog" aria-modal="true" aria-label="发起新会话" @click.stop>
        <view class="new-chat-heading">
          <text class="new-chat-title">发起新会话</text>
          <button class="new-chat-close" aria-label="关闭" @click="closeNewConversationComposer">
            <image src="/static/icons/reference-x-grey.png" mode="aspectFit" />
          </button>
        </view>
        <view class="new-chat-form">
          <text class="new-chat-label">联系人名称 / 昵称</text>
          <input
            v-model="newChatName"
            class="new-chat-input"
            placeholder="例如: Leo, 设计师..."
            confirm-type="done"
            :focus="showNewChatModal"
            @confirm="confirmNewConversation"
          />
        </view>
        <view class="new-chat-actions">
          <button class="new-chat-button is-cancel" @click="closeNewConversationComposer">取消</button>
          <button class="new-chat-button is-confirm" :disabled="!newChatName.trim()" @click="confirmNewConversation">确认发起</button>
        </view>
      </view>
    </view>
  </view>
</template>

<script setup>
import { nextTick, ref } from 'vue'
import { onHide, onShow, onUnload } from '@dcloudio/uni-app'
import { storeToRefs } from 'pinia'
import { useConversationStore } from '../../../store/conversation.js'
import { useMessageStore } from '../../../store/message.js'
import { useUserStore } from '../../../store/user.js'
import { useContactStore } from '../../../store/contact.js'
import { markConversationMessageAsRead, setConversation, deleteConversationAndDeleteAllMsg, getLoginUserIDSync, getOneConversation } from '@/composables/useIMSDK.js'
import MyAvatar from '../../../components/MyAvatar/index.vue'
import OfficialBadge from '../../../components/OfficialBadge/index.vue'
import EmptyState from '../../../components/EmptyState/index.vue'
import { getIMUserID, isLoggedIn, isOfficialCustomerService } from '../../../utils/storage.js'
import { ordinaryPacketNotices } from '../../../api/ordinaryPackets.js'
import { formatConversationTime, isLiveInviteMessage, isMeetingInviteMessage, parseMessageByType } from '../../../utils/imCommon.js'
import { SessionType } from '../../../config/constants.js'
import * as chatSettingApi from '../../../api/chatSetting.js'
import { getLatestGroupInviteNotice, dismissGroupInviteNotice } from '../../../utils/groupInviteNotice.js'
import { unwrapIMData } from '../../../utils/imResponse.js'
import { ensureAndroidKeepAlive } from '../../../services/android-keepalive.js'
import { logIMError } from '../../../utils/imError.js'

const conversationStore = useConversationStore()
const messageStore = useMessageStore()
const userStore = useUserStore()
const contactStore = useContactStore()
const { conversationList, conversationLoadStatus, conversationLoadError } = storeToRefs(conversationStore)
const { isSyncing } = storeToRefs(userStore)
const { friendList } = storeToRefs(contactStore)
const refreshing = ref(false)
const showQuickActions = ref(false)
const showNewChatModal = ref(false)
const newChatName = ref('')
const editing = ref(false)
const selectedConversationIDs = ref([])
const pendingGroupInviteNotice = ref(getLatestGroupInviteNotice())
const refundNotice = ref(null)
let refundNoticeTimer
const refundNoticeKey = user => 'ordinary-refund-notice:' + user
async function refreshRefundNotice() {
  const user = getIMUserID()
  if (!user) { refundNotice.value = null; return }
  try {
    const notices = await ordinaryPacketNotices()
    if (user !== getIMUserID()) return
    const seen = uni.getStorageSync(refundNoticeKey(user)) || []
    refundNotice.value = notices.find(notice => !seen.includes(notice.id)) || null
  } catch {}
}
function dismissRefundNotice() {
  const key = refundNoticeKey(getIMUserID())
  const seen = uni.getStorageSync(key) || []
  uni.setStorageSync(key, [refundNotice.value.id, ...seen].slice(0, 50))
  refundNotice.value = null
}
function openRefundNotice() {
  dismissRefundNotice()
  uni.navigateTo({ url: '/pages/profile/wallet/index' })
}
const statusBarHeight = getStatusBarHeight()

function getStatusBarHeight() {
  try {
    const systemInfo = uni.getSystemInfoSync()
    const height = Number(systemInfo?.statusBarHeight || systemInfo?.safeArea?.top || 0)
    if (height > 0) return height
  } catch {}
  // #ifdef APP-PLUS
  return 24
  // #endif
  // #ifndef APP-PLUS
  return 0
  // #endif
}

function restoreInboxTabBar() {
  // #ifdef APP-PLUS
  // hideTabBar in the call page survives call -> chat -> inbox navigation.
  // Restore from the visible tab page, not while the call/chat is unmounting.
  nextTick(() => {
    const pages = getCurrentPages()
    if (pages[pages.length - 1]?.route !== 'pages/conversation/list/index') return
    if (typeof uni.showTabBar !== 'function') return
    uni.showTabBar({
      animation: false,
      fail: () => logIMError('inbox-restore-tab-bar', { message: 'Tab bar restoration failed' }),
    })
  })
  // #endif
}

onShow(async () => {
  restoreInboxTabBar()
  // #ifdef APP-PLUS
  try {
    if (typeof uni.showTabBar === 'function') uni.showTabBar({ animation: false })
  } catch {}
  // #endif
  pendingGroupInviteNotice.value = getLatestGroupInviteNotice()
  if (!isLoggedIn()) {
    uni.reLaunch({ url: '/pages/login/index' })
    return
  }
  void refreshRefundNotice()
  clearInterval(refundNoticeTimer)
  refundNoticeTimer = setInterval(refreshRefundNotice, 30000)
  // Request Android notification permission after the inbox is visible. The
  // permission dialog must never extend the authentication critical path.
  void ensureAndroidKeepAlive({ requestPermission: true })
  // App auto-login and the sync-finish listener own the first inbox refresh.
  // Reading IndexedDB before that transaction completes produces a false
  // "message loading failed" state on direct URL entry or a hard refresh.
  if (isSyncing.value) return
  if (conversationLoadStatus.value !== 'loading') {
    await conversationStore.getConversationList()
    await conversationStore.getUnReadCount()
  }
})

const handleGroupInvited = (notice) => { pendingGroupInviteNotice.value = notice }
uni.$on('linkx:group-invited', handleGroupInvited)
onUnload(() => {
  clearInterval(refundNoticeTimer)
  uni.$off('linkx:group-invited', handleGroupInvited)
})

onHide(() => {
  clearInterval(refundNoticeTimer)
  if (showQuickActions.value) closeQuickActions()
  if (showNewChatModal.value) closeNewConversationComposer()
})

function formatTime(ts) {
  return formatConversationTime(ts)
}

function getLastMsg(conv) {
  if (!conv.latestMsg) return ''
  try {
    const msg = typeof conv.latestMsg === 'string' ? JSON.parse(conv.latestMsg) : conv.latestMsg
    if (isMeetingInviteMessage(msg) || isLiveInviteMessage(msg)) return ''
    return parseMessageByType(msg)
  } catch {
    return ''
  }
}

function dismissInvitedGroup() {
  if (!pendingGroupInviteNotice.value) return
  dismissGroupInviteNotice(pendingGroupInviteNotice.value.groupID)
  pendingGroupInviteNotice.value = getLatestGroupInviteNotice()
}

async function openInvitedGroup() {
  const notice = pendingGroupInviteNotice.value
  if (!notice?.groupID) return
  try {
    const response = await getOneConversation({ sourceID: notice.groupID, sessionType: SessionType.Group })
    const conversation = unwrapIMData(response) || response
    if (!conversation?.conversationID) throw new Error('CONVERSATION_INVALID')
    dismissGroupInviteNotice(notice.groupID)
    pendingGroupInviteNotice.value = getLatestGroupInviteNotice()
    if (messageStore.lastConversationID !== conversation.conversationID) messageStore.resetMessageState()
    conversationStore.setCurrentConversation(conversation)
    await Promise.allSettled([
      conversationStore.getCurrentGroup(notice.groupID),
      conversationStore.getCurrentMemberInGroup(notice.groupID),
    ])
    uni.navigateTo({ url: '/pages/conversation/chat/index' })
  } catch {
    uni.showToast({ title: '群聊正在同步，请稍后重试', icon: 'none' })
  }
}

function parseLatestMessage(conv) {
  if (!conv?.latestMsg) return null
  try {
    return typeof conv.latestMsg === 'string' ? JSON.parse(conv.latestMsg) : conv.latestMsg
  } catch {
    return null
  }
}

function isConversationMentioningMe(conv) {
  if (Number(conv?.sessionType) !== SessionType.Group || Number(conv?.unreadCount || 0) <= 0) return false
  const msg = parseLatestMessage(conv)
  const selfUserID = getLoginUserIDSync()
  if (!msg?.atTextElem || !selfUserID || msg.sendID === selfUserID) return false
  if (msg.atTextElem.isAtSelf === true) return true
  return Array.isArray(msg.atTextElem.atUserList) && msg.atTextElem.atUserList.includes(selfUserID)
}

function getDeliveryStatus(conv) {
  if (!conv.latestMsg) return false
  try {
    const msg = typeof conv.latestMsg === 'string' ? JSON.parse(conv.latestMsg) : conv.latestMsg
    if (!msg?.sendID || msg.sendID !== getLoginUserIDSync()) return ''
    return msg.isRead ? '✓✓' : '✓'
  } catch {
    return ''
  }
}

function toggleEditing() {
  editing.value = !editing.value
  if (!editing.value) selectedConversationIDs.value = []
}

function isConversationSelected(conv) {
  return selectedConversationIDs.value.includes(conv.conversationID)
}

function toggleConversationSelection(conv) {
  const conversationID = conv?.conversationID
  if (!conversationID) return
  selectedConversationIDs.value = selectedConversationIDs.value.includes(conversationID)
    ? selectedConversationIDs.value.filter((id) => id !== conversationID)
    : [...selectedConversationIDs.value, conversationID]
}

function toggleSelectAll() {
  selectedConversationIDs.value = selectedConversationIDs.value.length === conversationList.value.length
    ? []
    : conversationList.value.map((conv) => conv.conversationID).filter(Boolean)
}

async function markSelectedAsRead() {
  const selected = conversationList.value.filter((conv) => selectedConversationIDs.value.includes(conv.conversationID))
  if (selected.length === 0) return
  const results = await Promise.allSettled(selected.map((conv) => markConversationMessageAsRead(conv.conversationID)))
  let completed = 0
  results.forEach((result, index) => {
    if (result.status !== 'fulfilled') return
    completed += 1
    conversationStore.updateConversations({ ...selected[index], unreadCount: 0 })
  })
  await conversationStore.getUnReadCount()
  selectedConversationIDs.value = []
  editing.value = false
  uni.showToast({ title: completed === selected.length ? '已标记为已读' : `已处理 ${completed}/${selected.length} 项`, icon: completed === selected.length ? 'success' : 'none' })
}

function deleteSelectedConversations() {
  const selected = conversationList.value.filter((conv) => selectedConversationIDs.value.includes(conv.conversationID))
  if (selected.length === 0) return
  uni.showModal({
    title: '删除会话',
    content: `确定删除选中的 ${selected.length} 个会话及其聊天记录吗？`,
    confirmText: '删除',
    confirmColor: '#ef4444',
    success: async (result) => {
      if (!result.confirm) return
      const outcomes = await Promise.allSettled(selected.map((conv) => deleteConversationAndDeleteAllMsg(conv.conversationID)))
      const failedIDs = []
      outcomes.forEach((outcome, index) => {
        const conversationID = selected[index].conversationID
        if (outcome.status === 'fulfilled') conversationStore.removeConversation(conversationID)
        else failedIDs.push(conversationID)
      })
      await conversationStore.getUnReadCount()
      selectedConversationIDs.value = failedIDs
      editing.value = failedIDs.length > 0
      const completed = selected.length - failedIDs.length
      uni.showToast({ title: failedIDs.length === 0 ? '会话已删除' : `已删除 ${completed}/${selected.length} 项`, icon: failedIDs.length === 0 ? 'success' : 'none' })
    },
  })
}

async function onRefresh() {
  refreshing.value = true
  await conversationStore.getConversationList()
  refreshing.value = false
}

async function retryConversationLoad() {
  if (conversationLoadStatus.value === 'loading') return
  await conversationStore.getConversationList()
}

async function goChat(conv) {
  if (editing.value) {
    toggleConversationSelection(conv)
    return
  }
  // 只在切换到不同会话时才重置消息
  if (messageStore.lastConversationID !== conv.conversationID) {
    messageStore.resetMessageState()
  }

  conversationStore.setCurrentConversation(conv)

  // 标记已读
  if (conv.unreadCount > 0) {
    try {
      await markConversationMessageAsRead(conv.conversationID)
      conversationStore.markConversationReadLocally(conv.conversationID)
    } catch (e) {
    }
  }

  // 加载群信息
  if (conv.conversationType === SessionType.Group && conv.groupID) {
    conversationStore.getCurrentGroup(conv.groupID)
    conversationStore.getCurrentMemberInGroup(conv.groupID)
  }

  uni.navigateTo({ url: '/pages/conversation/chat/index' })
}

function handleConversationLongPress(conv) {
  if (editing.value) {
    toggleConversationSelection(conv)
    return
  }
  onLongPress(conv)
}

function goSearch() {
  uni.navigateTo({ url: '/pages/common/searchUser/index' })
}

function showActions() {
  if (showNewChatModal.value) closeNewConversationComposer()
  showQuickActions.value = true
}

function closeQuickActions() {
  showQuickActions.value = false
}

function showNewConversationComposer() {
  closeQuickActions()
  newChatName.value = ''
  showNewChatModal.value = true
}

function closeNewConversationComposer() {
  showNewChatModal.value = false
  newChatName.value = ''
}

function openCreateGroup() {
  closeQuickActions()
  uni.navigateTo({ url: '/pages/common/createGroup/index' })
}

async function startSingleConversation(target) {
  const userID = target?.targetID || target?.friendUserID || target?.userID
  if (!userID) return
  try {
    const response = await getOneConversation({ sourceID: userID, sessionType: SessionType.Single })
    const conversation = response?.data || response
    if (!conversation?.conversationID) throw new Error('CONVERSATION_INVALID')
    if (messageStore.lastConversationID !== conversation.conversationID) messageStore.resetMessageState()
    conversationStore.setCurrentConversation(conversation)
    uni.navigateTo({ url: '/pages/conversation/chat/index' })
  } catch {
    uni.showToast({ title: '暂时无法发起会话', icon: 'none' })
  }
}

function openNewConversation(initialKeyword = '') {
  closeQuickActions()
  showNewChatModal.value = false
  const query = String(initialKeyword || '').trim()
  uni.navigateTo({
    url: `/pages/common/contactChoose/index?mode=contact${query ? `&keyword=${encodeURIComponent(query)}` : ''}`,
    events: {
      onChoose: ({ selected = [] } = {}) => startSingleConversation(selected[0]),
    },
  })
}

function confirmNewConversation() {
  const keyword = newChatName.value.trim()
  if (!keyword) return
  const normalized = keyword.toLocaleLowerCase()
  const exactMatches = friendList.value.filter((friend) => (
    [friend.remark, friend.nickname, friend.friendUserID, friend.userID]
      .some((value) => String(value || '').trim().toLocaleLowerCase() === normalized)
  ))
  newChatName.value = ''
  showNewChatModal.value = false
  if (exactMatches.length === 1) {
    startSingleConversation(exactMatches[0])
    return
  }
  openNewConversation(keyword)
}

function openAddContact() {
  closeQuickActions()
  uni.navigateTo({ url: '/pages/contact/addContact/index' })
}

function onLongPress(conv) {
  const items = [conv.isPinned ? '取消置顶' : '置顶']
  items.push('删除会话')

  uni.showActionSheet({
    itemList: items,
    success: async (res) => {
      const action = items[res.tapIndex]
      if (action === '置顶' || action === '取消置顶') {
        const isPinned = action === '置顶'
        try {
          await setConversation({
            conversationID: conv.conversationID,
            isPinned,
          })
          try {
            await syncSetting(conv, isPinned)
          } catch (syncError) {
            await setConversation({
              conversationID: conv.conversationID,
              isPinned: Boolean(conv.isPinned),
            })
            throw syncError
          }
          conversationStore.updateConversations({ ...conv, isPinned })
          uni.showToast({ title: isPinned ? '已置顶' : '已取消置顶', icon: 'success' })
        } catch (e) {
          uni.showToast({ title: '设置失败', icon: 'none' })
        }
      } else if (action === '删除会话') {
        confirmDeleteConversation(conv)
      }
    },
  })
}

function syncSetting(conv, value) {
  const payload = {
    chat_id: conv.conversationID,
    chat_type: conv.conversationType === SessionType.Group ? 2 : 1,
  }
  return chatSettingApi.setPinned({ ...payload, is_pinned: value ? 1 : 0 })
}

function confirmDeleteConversation(conv) {
  uni.showModal({
    title: '删除会话',
    content: `确定删除与“${conv.showName || '该用户'}”的会话及聊天记录吗？`,
    confirmText: '删除',
    confirmColor: '#ee0a24',
    success: async (result) => {
      if (!result.confirm) return
      try {
        await deleteConversationAndDeleteAllMsg(conv.conversationID)
        conversationStore.removeConversation(conv.conversationID)
        uni.showToast({ title: '会话已删除', icon: 'success' })
      } catch (error) {
        uni.showToast({ title: '删除失败', icon: 'none' })
      }
    },
  })
}
</script>

<style scoped src="./message-list-reference.css"></style>
