<template>
  <view class="page-container">
    <NavBar title="群聊信息" back-label="返回" />

    <scroll-view class="group-scroll" scroll-y>
      <view v-if="groupInfo" class="group-content">
        <view class="group-profile-card">
          <MyAvatar :src="groupInfo.faceURL" :name="groupInfo.groupName" :size="128" :round="false" />
          <view class="group-copy">
            <text class="group-name text-ellipsis">{{ groupInfo.groupName }}</text>
            <view class="group-id-row" @click.stop="copyGroupID">
              <text class="group-id text-ellipsis">群组 ID：{{ groupInfo.groupID }}</text>
              <image src="/static/icons/reference-copy-grey.png" mode="aspectFit" />
            </view>
            <view class="member-count">
              <image src="/static/icons/reference-users-blue.png" mode="aspectFit" />
              <text>{{ groupInfo.memberCount || 0 }} 位成员</text>
            </view>
          </view>
        </view>

        <button class="enter-chat" @click="goChat">
          <image src="/static/icons/reference-message-square-white.png" mode="aspectFit" />
          <text>进入群聊</text>
        </button>

        <view v-if="groupInfo.notification" class="announcement-card">
          <text class="section-label">群公告</text>
          <text class="announcement-text">{{ groupInfo.notification }}</text>
        </view>

      </view>

      <view v-else-if="loadStatus === 'error'" class="group-state">
        <view class="state-icon">!</view>
        <text class="state-title">群资料加载失败</text>
        <text class="state-desc">请检查网络后重新加载</text>
        <button @click="loadGroup">重新加载</button>
      </view>
      <view v-else class="group-state">
        <view class="state-loading" />
        <text class="state-desc">正在加载群资料...</text>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { ref } from 'vue'
import { onLoad } from '@dcloudio/uni-app'
import { getSpecifiedGroupsInfo, getOneConversation } from '@/composables/useIMSDK.js'
import { useConversationStore } from '../../../store/conversation.js'
import { useMessageStore } from '../../../store/message.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'
import { SessionType } from '../../../config/constants.js'

const conversationStore = useConversationStore()
const messageStore = useMessageStore()
const groupInfo = ref(null)
const groupID = ref('')
const loadStatus = ref('loading')

onLoad(async (query) => {
  groupID.value = query.group_id || ''
  loadGroup()
})

async function loadGroup() {
  if (!groupID.value) { loadStatus.value = 'error'; return }
  loadStatus.value = 'loading'
  try {
    const res = await getSpecifiedGroupsInfo([groupID.value])
    const data = res.data
    groupInfo.value = Array.isArray(data) ? data[0] : null
    loadStatus.value = groupInfo.value ? 'ready' : 'error'
  } catch {
    groupInfo.value = null
    loadStatus.value = 'error'
  }
}

function copyGroupID() {
  if (!groupInfo.value?.groupID) return
  uni.setClipboardData({ data: groupInfo.value.groupID, success: () => uni.showToast({ title: '群组 ID 已复制', icon: 'success' }) })
}

async function goChat() {
  try {
    const conv = await getOneConversation({
      sourceID: groupInfo.value.groupID,
      sessionType: SessionType.Group,
    })
    const data = conv?.data || conv
    conversationStore.setCurrentConversation(data)
    conversationStore.getCurrentGroup(groupInfo.value.groupID)
    conversationStore.getCurrentMemberInGroup(groupInfo.value.groupID)
    messageStore.resetMessageState()
    uni.navigateTo({ url: '/pages/conversation/chat/index' })
  } catch {
    uni.showToast({ title: '进入群聊失败，请稍后重试', icon: 'none' })
  }
}

</script>

<style scoped>
.page-container {
  display: flex;
  flex-direction: column;
  height: 100vh;
  height: 100dvh;
  overflow: hidden;
  color: var(--im-ink);
  background: linear-gradient(180deg, #ebf3ff 0%, #f4f8fd 44%, #f7fafc 100%);
}

.group-scroll { flex: 1; min-height: 0; }
.group-scroll :deep(.uni-scroll-view-content) { padding-bottom: calc(32px + env(safe-area-inset-bottom)); box-sizing: border-box; }
.group-content { padding: 16px; display: flex; flex-direction: column; gap: 16px; }

.group-profile-card {
  padding: 20px;
  display: flex;
  align-items: flex-start;
  gap: 16px;
  border: 1px solid rgba(255, 255, 255, .9);
  border-radius: 24px;
  background: #fff;
  box-shadow: 0 1px 3px rgba(15, 23, 42, .08);
}

.group-profile-card :deep(.avatar-wrapper),
.group-profile-card :deep(.avatar-img),
.group-profile-card :deep(.avatar-default) {
  width: 64px !important;
  height: 64px !important;
  border-radius: 16px !important;
  box-shadow: 0 4px 8px rgba(15, 23, 42, .12) !important;
}

.group-copy { flex: 1; min-width: 0; }
.group-name { display: block; color: #0f172a; font-size: 18px; font-weight: 600; letter-spacing: -.02em; line-height: 24px; }
.group-id-row { margin-top: 4px; display: flex; align-items: center; gap: 4px; color: #64748b; }
.group-id { min-width: 0; font-family: var(--linkx-font-display); font-size: 12px; font-weight: 500; line-height: 17px; }
.group-id-row image { flex: 0 0 auto; width: 14px; height: 14px; }
.member-count { width: max-content; margin-top: 8px; padding: 3px 8px; display: flex; align-items: center; gap: 5px; border-radius: 999px; color: #2563eb; background: #eff6ff; font-size: 11px; font-weight: 600; line-height: 16px; }
.member-count image { width: 14px; height: 14px; }

.enter-chat {
  min-height: 62px;
  margin: 0;
  padding: 12px;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 6px;
  border: 0;
  border-radius: 16px;
  color: #fff;
  background: #2563eb;
  box-shadow: 0 4px 8px rgba(37, 99, 235, .2);
  font-size: 12px;
  font-weight: 600;
  line-height: 17px;
  transition: transform .15s ease, background-color .15s ease;
}

.enter-chat::after, .group-state button::after { border: 0; }
.enter-chat:active { transform: scale(.95); background: #1d4ed8; }
.enter-chat image { width: 20px; height: 20px; }

.announcement-card { padding: 16px; display: flex; flex-direction: column; border: 1px solid rgba(255, 255, 255, .9); border-radius: 24px; background: #fff; box-shadow: 0 1px 3px rgba(15, 23, 42, .08); }
.section-label { color: #475569; font-size: 12px; font-weight: 600; line-height: 17px; }
.announcement-text { margin-top: 8px; color: #64748b; font-size: 13px; line-height: 20px; }

.group-state { min-height: 260px; padding: 24px; display: flex; align-items: center; justify-content: center; flex-direction: column; gap: 10px; color: #64748b; text-align: center; }
.state-icon { width: 44px; height: 44px; display: flex; align-items: center; justify-content: center; border-radius: 16px; color: #2563eb; background: #eff6ff; font-size: 20px; font-weight: 600; }
.state-title { color: #0f172a; font-size: 15px; font-weight: 600; }
.state-desc { color: #64748b; font-size: 12px; }
.group-state button { min-width: 96px; min-height: 44px; margin: 4px 0 0; padding: 0 16px; border: 0; border-radius: 12px; color: #fff; background: #2563eb; font-size: 12px; line-height: 44px; }
.state-loading { width: 24px; height: 24px; border: 3px solid #dbeafe; border-top-color: #2563eb; border-radius: 50%; animation: spin .8s linear infinite; }

@keyframes spin { to { transform: rotate(360deg); } }
</style>
