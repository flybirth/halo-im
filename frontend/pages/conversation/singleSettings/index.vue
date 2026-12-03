<template>
  <view class="page-container reference-subpage">
    <NavBar title="聊天设置" />

    <view class="peer-card">
      <MyAvatar :src="currentConversation?.faceURL" :name="currentConversation?.showName" :user-id="currentConversation?.userID" :size="112" />
      <view class="peer-copy"><view class="peer-name-row"><text class="peer-name">{{ isOfficialService ? 'LINKX 官方客服' : (currentConversation?.showName || '联系人') }}</text><OfficialBadge v-if="isOfficialService" compact /></view><text class="peer-id">{{ currentConversation?.userID || 'LINKX 联系人' }}</text><text class="peer-note">{{ isOfficialService ? 'LINKX 平台官方认证服务账号' : '设置仅影响当前会话' }}</text></view>
    </view>

    <view class="settings-list">
      <view v-if="canEditFriendRemark" class="setting-item setting-link" @click="editFriendRemark">
        <view class="setting-main"><view class="setting-icon"><image src="/static/icons/user.png" mode="aspectFit" /></view><view class="setting-copy"><text class="setting-label">好友备注</text><text class="setting-note">{{ friendRemark || '设置仅自己可见的备注名称' }}</text></view></view>
        <text class="setting-arrow">›</text>
      </view>
      <view class="setting-item">
        <view class="setting-main"><view class="setting-icon"><image src="/static/icons/reference-pin-blue.png" mode="aspectFit" /></view><view class="setting-copy"><text class="setting-label">置顶聊天</text><text class="setting-note">将此会话固定在消息列表顶部</text></view></view>
        <switch :checked="isPinned" :disabled="pinPending" color="#1558FF" @change="togglePin" />
      </view>
      <view class="setting-item">
        <view class="setting-main"><view class="setting-icon"><image src="/static/icons/reference-bell-off-blue.png" mode="aspectFit" /></view><view class="setting-copy"><text class="setting-label">消息免打扰</text><text class="setting-note">开启后仍接收消息，但不播放提示音或发送系统通知</text></view></view>
        <switch :checked="isMuted" :disabled="mutePending" color="#1558FF" @change="toggleMute" />
      </view>
    </view>
    <view class="settings-list action-list">
      <view class="setting-item clear-row" @click="goMessageSearch">
        <text class="setting-label">查找聊天记录</text>
        <image class="setting-action-icon" src="/static/icons/reference-search-blue.png" mode="aspectFit" />
      </view>
      <view class="setting-item clear-row" @click="clearChat">
        <text class="setting-label">清空聊天记录</text>
        <image class="setting-action-icon" src="/static/icons/reference-trash-2.png" mode="aspectFit" />
      </view>
    </view>
  </view>
</template>

<script setup>
import { ref, computed } from 'vue'
import { onLoad } from '@dcloudio/uni-app'
import { setConversation, clearConversationAndDeleteAllMsg } from '@/composables/useIMSDK.js'
import { storeToRefs } from 'pinia'
import { useConversationStore } from '../../../store/conversation.js'
import { useMessageStore } from '../../../store/message.js'
import { useContactStore } from '../../../store/contact.js'
import { updateFriendRemark } from '../../../api/user.js'
import * as chatSettingApi from '../../../api/chatSetting.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'
import OfficialBadge from '../../../components/OfficialBadge/index.vue'
import { isOfficialCustomerService, getIMUserID, getAuthSessionID } from '../../../utils/storage.js'
import { conversationAfterHistoryClear } from '../../../utils/conversationHistoryClear.js'

const conversationStore = useConversationStore()
const messageStore = useMessageStore()
const contactStore = useContactStore()
const { currentConversation } = storeToRefs(conversationStore)

const isPinned = ref(false)
const pinPending = ref(false)
const isMuted = ref(false)
const mutePending = ref(false)
const isOfficialService = computed(() => isOfficialCustomerService(currentConversation.value?.userID))
const friendRecord = computed(() => contactStore.friendList.find((friend) => (
  (friend.friendUserID || friend.userID) === currentConversation.value?.userID
)))
const friendRemark = computed(() => String(friendRecord.value?.remark || '').trim())
const canEditFriendRemark = computed(() => !isOfficialService.value && Boolean(friendRecord.value))

onLoad(async () => {
  if (currentConversation.value) {
    isPinned.value = currentConversation.value.isPinned || false
    isMuted.value = Number(currentConversation.value.recvMsgOpt || 0) === 2
  }
  if (!isOfficialService.value && contactStore.friendList.length === 0) {
    await contactStore.getFriendList()
  }
})

async function togglePin(e) {
  if (pinPending.value || !currentConversation.value?.conversationID) return
  const value = e.detail.value
  const previousValue = isPinned.value
  pinPending.value = true
  try {
    await setConversation({
      conversationID: currentConversation.value.conversationID,
      isPinned: value,
    })

    try {
      await chatSettingApi.setPinned({
        chat_id: currentConversation.value.conversationID,
        chat_type: 1,
        is_pinned: value ? 1 : 0,
      })
    } catch (syncError) {
      await setConversation({
        conversationID: currentConversation.value.conversationID,
        isPinned: previousValue,
      })
      throw syncError
    }

    isPinned.value = value
    updateCurrentConversation({ isPinned: value })
    uni.showToast({ title: '已保存', icon: 'success' })
  } catch (e) {
    isPinned.value = previousValue
    uni.showToast({ title: '设置失败', icon: 'none' })
  } finally {
    pinPending.value = false
  }
}

async function toggleMute(e) {
  if (mutePending.value || !currentConversation.value?.conversationID) return
  const previousValue = isMuted.value
  const previousRecvMsgOpt = Number(currentConversation.value.recvMsgOpt || 0)
  const nextValue = Boolean(e.detail.value)
  const nextRecvMsgOpt = nextValue ? 2 : 0
  mutePending.value = true
  try {
    await setConversation({
      conversationID: currentConversation.value.conversationID,
      recvMsgOpt: nextRecvMsgOpt,
    })
    try {
      await chatSettingApi.setMute({
        chat_id: currentConversation.value.conversationID,
        chat_type: 1,
        is_muted: nextValue ? 1 : 0,
      })
    } catch (syncError) {
      try {
        await setConversation({
          conversationID: currentConversation.value.conversationID,
          recvMsgOpt: previousRecvMsgOpt,
        })
      } catch {}
      throw syncError
    }
    isMuted.value = nextValue
    updateCurrentConversation({ recvMsgOpt: nextRecvMsgOpt })
    uni.showToast({ title: '设置成功', icon: 'success' })
  } catch {
    isMuted.value = previousValue
    updateCurrentConversation({ recvMsgOpt: previousRecvMsgOpt })
    uni.showToast({ title: '设置失败', icon: 'none' })
  } finally {
    mutePending.value = false
  }
}

function goMessageSearch() {
  if (!currentConversation.value?.conversationID) return
  uni.navigateTo({ url: '/pages/conversation/search/index' })
}

function editFriendRemark() {
  const userID = currentConversation.value?.userID
  if (!userID || !canEditFriendRemark.value) return
  uni.showModal({
    title: '设置好友备注',
    editable: true,
    content: friendRemark.value,
    placeholderText: currentConversation.value?.showName || '输入备注名称',
    confirmText: '保存',
    success: async (result) => {
      if (!result.confirm) return
      const remark = String(result.content || '').trim().slice(0, 32)
      try {
        await updateFriendRemark(userID, remark)
        contactStore.updateFriendInfo({ friendUserID: userID, userID, remark })
        await contactStore.getFriendList()
        const refreshed = contactStore.friendList.find((friend) => (
          (friend.friendUserID || friend.userID) === userID
        ))
        const showName = remark || refreshed?.nickname || currentConversation.value?.showName || userID
        updateCurrentConversation({ showName })
        conversationStore.updateFriendProfile(refreshed || { friendUserID: userID, userID, remark, nickname: showName })
        uni.showToast({ title: '备注已保存', icon: 'success' })
      } catch {
        uni.showToast({ title: '备注保存失败', icon: 'none' })
      }
    },
  })
}

function clearChat() {
  uni.showModal({
    title: '确认',
    content: '确定要清空聊天记录吗？',
    success: async (res) => {
      if (res.confirm) {
        try {
          const id = currentConversation.value?.conversationID, owner = getIMUserID(), session = getAuthSessionID()
          const result = await clearConversationAndDeleteAllMsg(id)
          if (owner !== getIMUserID() || session !== getAuthSessionID()) return
          messageStore.clearConversationMessages(id, result?.data?.minSeq)
          if (currentConversation.value?.conversationID === id) updateCurrentConversation(result?.data?.minSeq ? conversationAfterHistoryClear(currentConversation.value, result.data.minSeq) : { latestMsg: '', latestMsgSendTime: 0 })
          uni.showToast({ title: '已清空', icon: 'success' })
        } catch (e) {
          uni.showToast({ title: e?.userMessage || '清空失败，请稍后重试', icon: 'none' })
        }
      }
    },
  })
}

function updateCurrentConversation(patch) {
  if (!currentConversation.value) return
  const updated = { ...currentConversation.value, ...patch }
  currentConversation.value = updated
  conversationStore.updateConversations(updated)
}
</script>

<style scoped>
.peer-card { display: flex; align-items: center; margin: 24rpx 24rpx 18rpx; padding: 26rpx; border: 1rpx solid rgba(255,255,255,.62); border-radius: 34rpx; color: #fff; background: radial-gradient(circle at 88% 8%,rgba(103,199,255,.44),transparent 32%),linear-gradient(145deg,#0b2dd1,#1558ff 62%,#3973ff); box-shadow: 0 24rpx 62rpx rgba(17,57,207,.20); }.peer-card :deep(.avatar-wrapper) { border: 3rpx solid rgba(255,255,255,.62); }.peer-copy { flex: 1; min-width: 0; margin-left: 20rpx; }.peer-kicker,.peer-name,.peer-note { display: block; }.peer-kicker { color: rgba(255,255,255,.68); font-size: 18rpx; letter-spacing: .12em; }.peer-name-row { display: flex; align-items: center; gap: 10rpx; margin-top: 5rpx; }.peer-name { min-width: 0; overflow: hidden; font-size: 31rpx; font-weight: 550; text-overflow: ellipsis; white-space: nowrap; }.peer-note { margin-top: 6rpx; color: rgba(255,255,255,.66); font-size: 20rpx; }
.settings-list {
  overflow: hidden;
  margin: 0 24rpx;
  border: 1rpx solid rgba(36,83,158,.08);
  border-radius: 30rpx;
  background: rgba(255,255,255,.86);
  box-shadow: var(--im-shadow-soft);
}

.setting-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 28rpx 30rpx;
  border-bottom: 1rpx solid #f3f7ff;
}

.setting-item:last-child {
  border-bottom: none;
}

.setting-label {
  font-size: 30rpx;
  color: #0d1d3b;
}


.setting-arrow {
  font-size: 32rpx;
  color: #b9c5d9;
}
@media (orientation: landscape) and (max-height: 500px) { .page-container { height: 100vh; height: 100dvh; overflow: hidden; }.peer-card { min-height: 92px; margin: 8px 24px 7px; padding: 12px 18px; border-radius: 22px; box-sizing: border-box; }.peer-card :deep(.avatar-wrapper),.peer-card :deep(.avatar-img),.peer-card :deep(.avatar-default) { width: 64px !important; height: 64px !important; }.peer-copy { margin-left: 14px; }.peer-kicker { font-size: 11px; }.peer-name { margin-top: 2px; font-size: 20px; }.peer-note { margin-top: 2px; font-size: 12px; }.settings-list { margin: 0 24px; border-radius: 20px; }.setting-item { min-height: 54px; padding: 5px 18px; box-sizing: border-box; }.setting-label { font-size: 15px; } }

/* Reference contact/settings cards with existing conversation actions preserved. */
.reference-subpage { height:100vh; height:100dvh; min-height:0; overflow:hidden; padding:0; background:linear-gradient(180deg,#ebf3ff 0,#f4f8fd 42%,#f7fafc 100%); animation:reference-single-enter .2s ease-out both; }
.peer-card { min-height:104px; margin:16px 16px 0; padding:20px; border:1px solid rgba(255,255,255,.9); border-radius:24px; color:#0f172a; background:#fff; box-shadow:0 1px 3px rgba(15,23,42,.06); box-sizing:border-box; }
.peer-card :deep(.avatar-wrapper),.peer-card :deep(.avatar-img),.peer-card :deep(.avatar-default) { width:56px!important; height:56px!important; border:0; border-radius:16px!important; }
.peer-card :deep(.avatar-default) { font-size:20px!important; }
.peer-copy { margin-left:14px; }
.peer-name-row { margin:0; }
.peer-name,.peer-id,.peer-note,.setting-label,.setting-note { display:block; }
.peer-name { color:#0f172a; font-size:17px; font-weight:600; line-height:24px; }
.peer-id { max-width:240px; margin-top:2px; overflow:hidden; color:#64748b; font-family:var(--linkx-font-mono); font-size:11px; line-height:16px; text-overflow:ellipsis; white-space:nowrap; }
.peer-note { margin-top:2px; color:#94a3b8; font-size:11px; line-height:16px; }
.settings-list { margin:16px 16px 0; overflow:hidden; border:1px solid rgba(255,255,255,.9); border-radius:24px; background:#fff; box-shadow:0 1px 3px rgba(15,23,42,.06); }
.setting-item { min-height:68px; padding:12px 16px; border-bottom:1px solid #f1f5f9; box-sizing:border-box; }
.setting-item:last-child { border-bottom:0; }
.setting-main { display:flex; min-width:0; align-items:center; }
.setting-icon { display:flex; width:40px; height:40px; margin-right:12px; align-items:center; justify-content:center; flex:0 0 40px; border-radius:14px; background:#eff6ff; }
.setting-icon image { width:19px; height:19px; }
.setting-copy { min-width:0; }
.setting-label { color:#1e293b; font-size:13px; font-weight:600; line-height:18px; }
.setting-note { margin-top:2px; color:#94a3b8; font-size:11px; line-height:16px; }
.setting-item :deep(.uni-switch-input) { transform:scale(.82); transform-origin:right center; }
.action-list { margin-top:16px; }
.clear-row { min-height:54px; }
.setting-action-icon { width:18px; height:18px; }
@keyframes reference-single-enter { from { opacity:.65; transform:translateX(12px); } to { opacity:1; transform:translateX(0); } }
@media (orientation:landscape) and (max-height:500px) { .reference-subpage { overflow:hidden; }.peer-card { min-height:76px; margin:8px 20px; padding:10px 14px; border-radius:20px; }.peer-card :deep(.avatar-wrapper),.peer-card :deep(.avatar-img),.peer-card :deep(.avatar-default) { width:52px!important; height:52px!important; }.settings-list { margin:0 20px 8px; display:grid; grid-template-columns:repeat(2,minmax(0,1fr)); }.action-list { display:block; }.setting-item { min-height:58px; padding:8px 14px; } }
</style>
