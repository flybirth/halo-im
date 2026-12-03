<template>
  <view class="page-container reference-subpage">
    <NavBar title="群设置" />
    <scroll-view class="settings-scroll" scroll-y>
      <view v-if="currentGroup" class="group-profile-card">
        <view class="group-avatar" :class="{ editable: isAdmin }" @click="changeGroupAvatar">
          <MyAvatar :src="currentGroup.faceURL" :name="currentGroup.groupName" :size="112" :round="false" />
          <text v-if="isAdmin" class="avatar-action">{{ avatarUploading ? '上传中' : '更换' }}</text>
        </view>
        <view class="group-detail">
          <text class="group-name text-ellipsis">{{ currentGroup.groupName }}</text>
          <text class="group-count">{{ currentGroup.memberCount || 0 }} 位成员</text>
          <text v-if="isAdmin && onlineStats" class="group-online">在线 {{ onlineStats.online_count || 0 }} 人</text>
        </view>
      </view>

      <view class="members-card">
        <view class="card-heading" @click="goMembers">
          <text class="card-title">群成员（{{ currentGroup?.memberCount || 0 }} 人）</text>
          <view class="heading-action"><text>查看全部</text><image src="/static/icons/reference-chevron-right.png" mode="aspectFit" /></view>
        </view>
        <view class="member-grid">
          <view v-for="member in groupPreviewMembers" :key="member.userID" class="preview-member" @click="goMemberCard(member)">
            <MyAvatar :src="member.faceURL" :name="member.nickname" :size="88" />
            <text class="preview-name">{{ member.nickname || member.userID }}</text>
          </view>
          <view class="preview-member invite-member" @click="goInviteMembers">
            <view class="invite-avatar"><image src="/static/icons/reference-user-plus-blue.png" mode="aspectFit" /></view>
            <text class="preview-name muted">邀请</text>
          </view>
        </view>
      </view>

      <view class="menu-section basic-section">
        <view v-if="isAdmin" class="menu-item" @click="editGroupName">
          <text class="menu-text">群聊名称</text>
          <text class="menu-value text-ellipsis">{{ currentGroup?.groupName }}</text>
        </view>
        <view class="menu-item" @click="editMyGroupNickname">
          <text class="menu-text">我在本群的昵称</text>
          <text class="menu-value text-ellipsis">{{ currentMemberInGroup?.nickname || '未设置' }}</text>
        </view>
        <view class="announcement-item" @click="showAnnouncement">
          <view class="announcement-heading"><text class="menu-text">群公告</text><text class="announcement-role">{{ isAdmin ? '群主/管理员可编辑' : '点击查看' }}</text></view>
          <text class="announcement-copy">{{ currentGroup?.notification || '暂未设置群公告' }}</text>
        </view>
        <view class="menu-item" @click="goGroupInvite">
          <text class="menu-text">群邀请</text>
          <view class="row-end"><text class="menu-value invite-code">{{ inviteCode || '加载中' }}</text><image class="menu-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" /></view>
        </view>
        <view v-if="isAdmin" class="menu-item" @click="goGroupManage">
          <text class="menu-text">群管理</text>
          <image class="menu-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
        </view>
      </view>

      <view class="menu-section preference-section">
        <view class="setting-item">
          <view class="setting-main"><view class="setting-icon"><image src="/static/icons/reference-pin-blue.png" mode="aspectFit" /></view><view class="setting-copy"><text class="setting-label">置顶聊天</text><text class="setting-note">将此群常驻在消息列表顶部</text></view></view>
          <switch :checked="isPinned" :disabled="pinPending" color="#1558FF" @change="togglePin" />
        </view>
        <view class="setting-item">
          <view class="setting-main"><view class="setting-icon"><image src="/static/icons/reference-bell-off-blue.png" mode="aspectFit" /></view><view class="setting-copy"><text class="setting-label">消息免打扰</text><text class="setting-note">开启后仍接收消息，但不播放提示音或发送系统通知</text></view></view>
          <switch :checked="isMuted" :disabled="mutePending" color="#1558FF" @change="toggleMute" />
        </view>
      </view>

      <view class="menu-section action-section">
        <view class="menu-item" @click="goMessageSearch">
          <text class="menu-text">查找聊天记录</text>
          <image class="menu-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
        </view>
        <view class="menu-item" @click="clearChat">
          <text class="menu-text">清空聊天记录</text>
          <image class="row-icon" src="/static/icons/reference-trash-2.png" mode="aspectFit" />
        </view>
      </view>

      <view v-if="memberRoleLoaded" class="danger-section">
        <button v-if="isOwner" class="danger-btn" @click="dissolveGroup"><image src="/static/icons/reference-trash-red.png" mode="aspectFit" />解散群组</button>
        <button v-else class="danger-btn" @click="quitGroup"><image src="/static/icons/reference-log-out-red.png" mode="aspectFit" />退出群聊</button>
      </view>
    </scroll-view>

    <view v-if="announcementEditorVisible" class="announcement-editor-mask" @click="closeAnnouncementEditor">
      <view class="announcement-editor" role="dialog" aria-modal="true" aria-label="编辑群公告" @click.stop>
        <view class="announcement-editor-heading">
          <text class="announcement-editor-title">编辑群公告</text>
          <text class="announcement-editor-count">{{ announcementDraft.length }}/500</text>
        </view>
        <textarea
          v-model="announcementDraft"
          class="announcement-input"
          maxlength="500"
          placeholder="请输入群公告"
          :disabled="announcementSaving"
        />
        <view class="announcement-editor-actions">
          <button class="announcement-cancel" :disabled="announcementSaving" @click="closeAnnouncementEditor">取消</button>
          <button class="announcement-save" :disabled="announcementSaving" @click="saveAnnouncement">{{ announcementSaving ? '保存中' : '保存' }}</button>
        </view>
      </view>
    </view>

    <view v-if="textEditorVisible" class="group-text-editor-mask" @click="closeTextEditor">
      <view class="group-text-editor" role="dialog" aria-modal="true" :aria-label="textEditorTitle" @click.stop>
        <text class="group-text-editor-title">{{ textEditorTitle }}</text>
        <input
          v-model="textEditorDraft"
          class="group-text-input"
          :maxlength="textEditorMode === 'nickname' ? 32 : 64"
          :placeholder="textEditorMode === 'nickname' ? '输入群昵称' : '输入群聊名称'"
          :disabled="textEditorSaving"
          confirm-type="done"
          @confirm="saveTextEditor"
        />
        <view class="group-text-editor-actions">
          <button class="group-text-cancel" :disabled="textEditorSaving" @click="closeTextEditor">取消</button>
          <button class="group-text-save" :disabled="textEditorSaving" @click="saveTextEditor">{{ textEditorSaving ? '保存中' : '保存' }}</button>
        </view>
      </view>
    </view>
  </view>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { onLoad, onShow } from '@dcloudio/uni-app'
import {
  setConversation,
  clearConversationAndDeleteAllMsg,
  getGroupMemberList,
  quitGroup as sdkQuitGroup,
  getLoginUserIDSync,
} from '@/composables/useIMSDK.js'
import { storeToRefs } from 'pinia'
import { useConversationStore } from '../../../store/conversation.js'
import { useContactStore } from '../../../store/contact.js'
import { useMessageStore } from '../../../store/message.js'
import * as chatSettingApi from '../../../api/chatSetting.js'
import * as groupApi from '../../../api/group.js'
import config from '../../../config/index.js'
import { getBusinessToken, getIMUserID, getAuthSessionID } from '../../../utils/storage.js'
import { conversationAfterHistoryClear } from '../../../utils/conversationHistoryClear.js'
import { canCurrentUserManageGroup, isCurrentGroupOwner } from '../../../utils/groupRole.mjs'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'

const conversationStore = useConversationStore()
const contactStore = useContactStore()
const messageStore = useMessageStore()
const { currentConversation, currentGroup, currentMemberInGroup } = storeToRefs(conversationStore)

const isPinned = ref(false)
const isMuted = ref(false)
const onlineStats = ref(null)
const avatarUploading = ref(false)
const inviteCode = ref('')
const pinPending = ref(false)
const mutePending = ref(false)
const groupPreviewMembers = ref([])
const announcementEditorVisible = ref(false)
const announcementDraft = ref('')
const announcementSaving = ref(false)
const textEditorVisible = ref(false)
const textEditorMode = ref('nickname')
const textEditorDraft = ref('')
const textEditorSaving = ref(false)
const textEditorTitle = computed(() => textEditorMode.value === 'nickname' ? '我在本群的昵称' : '修改群名称')

const memberRoleLoaded = computed(() => {
  const roleLevel = currentMemberInGroup.value?.roleLevel
  return roleLevel !== undefined && roleLevel !== null
})

const isOwner = computed(() => {
  return isCurrentGroupOwner(currentGroup.value, currentMemberInGroup.value, getLoginUserIDSync())
})

const isAdmin = computed(() => {
  return canCurrentUserManageGroup(currentGroup.value, currentMemberInGroup.value, getLoginUserIDSync())
})

onLoad(() => {
  if (currentConversation.value) {
    isPinned.value = currentConversation.value.isPinned || false
    isMuted.value = Number(currentConversation.value.recvMsgOpt || 0) === 2
  }
})

onShow(async () => {
  const groupID = currentConversation.value?.groupID || currentGroup.value?.groupID
  if (!groupID) return
  await Promise.allSettled([
    conversationStore.getCurrentGroup(groupID),
    conversationStore.getCurrentMemberInGroup(groupID),
  ])
})

watch(
  [() => currentGroup.value?.groupID, () => currentMemberInGroup.value?.roleLevel],
  ([groupID, roleLevel]) => {
    if (groupID) loadGroupPreviewMembers(groupID)
    if (groupID) loadInviteCode(groupID)
    if (groupID && Number(roleLevel) >= 60) {
      loadOnlineStats(groupID)
    } else {
      onlineStats.value = null
    }
  },
  { immediate: true },
)

async function loadGroupPreviewMembers(groupID) {
  try {
    const res = await getGroupMemberList({ groupID, filter: 0, offset: 0, count: 5 })
    const list = res?.data || res
    groupPreviewMembers.value = Array.isArray(list) ? list.slice(0, 4) : []
  } catch {
    groupPreviewMembers.value = []
  }
}

async function loadOnlineStats(groupID) {
  try {
    const res = await groupApi.getGroupOnlineStats(groupID)
    onlineStats.value = res?.data || null
  } catch (error) {
    onlineStats.value = null
  }
}

async function loadInviteCode(groupID) {
  inviteCode.value = ''
  try {
    const res = await groupApi.getGroupInviteCode(groupID)
    inviteCode.value = res?.data?.invite_code || ''
  } catch (error) {
  }
}

function copyInviteCode() {
  if (!inviteCode.value) {
    uni.showToast({ title: '邀请码加载失败，请稍后重试', icon: 'none' })
    if (currentGroup.value?.groupID) loadInviteCode(currentGroup.value.groupID)
    return
  }
  uni.setClipboardData({
    data: inviteCode.value,
    success: () => uni.showToast({ title: '群邀请码已复制', icon: 'success' }),
  })
}

function changeGroupAvatar() {
  if (!isAdmin.value || avatarUploading.value || !currentGroup.value?.groupID) return
  uni.chooseImage({
    count: 1,
    sizeType: ['compressed'],
    success: (res) => uploadGroupAvatar(res.tempFilePaths?.[0]),
  })
}

function uploadGroupAvatar(filePath) {
  if (!filePath) return
  const groupID = currentGroup.value.groupID
  avatarUploading.value = true
  uni.uploadFile({
    url: config.getBusinessUrl() + '/front/api/group/upload_avatar',
    filePath,
    name: 'file',
    formData: { group_id: groupID },
    header: { Authorization: `Bearer ${getBusinessToken()}` },
    success: async (res) => {
      try {
        const payload = JSON.parse(res.data)
        if (res.statusCode >= 400 || payload.code !== 0 || !payload.data?.avatar) {
          throw new Error(payload.msg || '群头像上传失败')
        }

        const avatar = payload.data.avatar
        currentGroup.value = { ...currentGroup.value, faceURL: avatar }
        if (currentConversation.value) {
          currentConversation.value = { ...currentConversation.value, faceURL: avatar }
          conversationStore.updateConversations(currentConversation.value)
        }
        await conversationStore.getCurrentGroup(groupID)
        uni.showToast({ title: '群头像已更新', icon: 'success' })
      } catch (error) {
        uni.showToast({ title: error.message || '群头像上传失败', icon: 'none' })
      }
    },
    fail: (error) => {
      uni.showToast({ title: '群头像上传失败', icon: 'none' })
    },
    complete: () => {
      avatarUploading.value = false
    },
  })
}

function groupMembersUrl(mode = '') {
  const groupID = encodeURIComponent(currentGroup.value?.groupID || '')
  const query = mode ? `mode=${mode}&groupID=${groupID}` : `groupID=${groupID}`
  return `/pages/conversation/groupMembers/index?${query}`
}

function goMembers() {
  uni.navigateTo({ url: groupMembersUrl() })
}

function goInviteMembers() {
  uni.navigateTo({ url: groupMembersUrl('invite') })
}

function goMemberCard(member) {
  if (!member?.userID) return
  const groupID = currentGroup.value?.groupID || ''
  if (!groupID) return
  uni.navigateTo({
    url: `/pages/common/userCard/index?user_id=${encodeURIComponent(member.userID)}&source=group&group_id=${encodeURIComponent(groupID)}`,
  })
}

function goGroupManage() {
  if (!isAdmin.value || !currentGroup.value?.groupID) {
    uni.showToast({ title: '群管理权限尚未就绪', icon: 'none' })
    return
  }
  const groupID = encodeURIComponent(currentGroup.value.groupID)
  uni.navigateTo({ url: `/pages/conversation/groupManage/index?groupID=${groupID}` })
}

function goMessageSearch() {
  if (!currentConversation.value?.conversationID) return
  uni.navigateTo({ url: '/pages/conversation/search/index' })
}

function goGroupInvite() {
  const groupID = currentGroup.value?.groupID
  if (!groupID) return
  uni.navigateTo({ url: `/pages/conversation/groupQr/index?group_id=${encodeURIComponent(groupID)}` })
}

function editMyGroupNickname() {
  const groupID = currentGroup.value?.groupID
  if (!groupID || !currentMemberInGroup.value?.userID) return
  textEditorMode.value = 'nickname'
  textEditorDraft.value = currentMemberInGroup.value?.nickname || ''
  textEditorVisible.value = true
}

function showAnnouncement() {
  if (isAdmin.value) {
    announcementDraft.value = currentGroup.value?.notification || ''
    announcementEditorVisible.value = true
  } else {
    // 普通成员只能看
    uni.showModal({
      title: '群公告',
      content: currentGroup.value?.notification || '暂无公告',
      showCancel: false,
    })
  }
}

function closeAnnouncementEditor() {
  if (announcementSaving.value) return
  announcementEditorVisible.value = false
}

async function saveAnnouncement() {
  const groupID = currentGroup.value?.groupID
  if (!groupID || announcementSaving.value) return
  if (!isAdmin.value) {
    uni.showToast({ title: '群公告编辑权限已变更', icon: 'none' })
    return
  }
  announcementSaving.value = true
  try {
    await groupApi.setAnnouncement({
      group_id: groupID,
      announcement: announcementDraft.value.trim(),
    })
    await conversationStore.getCurrentGroup(groupID)
    announcementEditorVisible.value = false
    uni.showToast({ title: '公告已更新', icon: 'success' })
  } catch (error) {
    uni.showToast({ title: error?.message || '群公告设置失败', icon: 'none' })
  } finally {
    announcementSaving.value = false
  }
}

function editGroupName() {
  if (!isAdmin.value) return
  textEditorMode.value = 'groupName'
  textEditorDraft.value = currentGroup.value?.groupName || ''
  textEditorVisible.value = true
}

function closeTextEditor() {
  if (textEditorSaving.value) return
  textEditorVisible.value = false
}

async function saveTextEditor() {
  const groupID = currentGroup.value?.groupID
  if (!groupID || textEditorSaving.value) return
  const value = textEditorDraft.value.trim().slice(0, textEditorMode.value === 'nickname' ? 32 : 64)
  if (textEditorMode.value === 'groupName' && !value) {
    uni.showToast({ title: '群名称不能为空', icon: 'none' })
    return
  }
  textEditorSaving.value = true
  try {
    if (textEditorMode.value === 'nickname') {
      await groupApi.setGroupNickname(groupID, value)
      await conversationStore.getCurrentMemberInGroup(groupID)
      uni.showToast({ title: '群昵称已保存', icon: 'success' })
    } else {
      await groupApi.updateGroupName({ group_id: groupID, name: value })
      await conversationStore.getCurrentGroup(groupID)
      uni.showToast({ title: '群名称已修改', icon: 'success' })
    }
    textEditorVisible.value = false
  } catch (error) {
    uni.showToast({ title: textEditorMode.value === 'nickname' ? '群昵称保存失败' : '修改失败', icon: 'none' })
  } finally {
    textEditorSaving.value = false
  }
}

async function togglePin(e) {
  if (pinPending.value || !currentConversation.value?.conversationID) return
  const previousValue = isPinned.value
  const nextValue = Boolean(e.detail.value)
  pinPending.value = true
  try {
    await setConversation({
      conversationID: currentConversation.value.conversationID,
      isPinned: nextValue,
    })
    try {
      await chatSettingApi.setPinned({
        chat_id: currentConversation.value.conversationID,
        chat_type: 2,
        is_pinned: nextValue ? 1 : 0,
      })
    } catch (syncError) {
      try {
        await setConversation({
          conversationID: currentConversation.value.conversationID,
          isPinned: previousValue,
        })
      } catch {}
      throw syncError
    }
    isPinned.value = nextValue
    updateCurrentConversation({ isPinned: nextValue })
	uni.showToast({ title: '设置成功', icon: 'success' })
  } catch {
    isPinned.value = previousValue
    updateCurrentConversation({ isPinned: previousValue })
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
        chat_type: 2,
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
        } catch (error) {
          uni.showToast({ title: error?.userMessage || '清空失败，请稍后重试', icon: 'none' })
        }
      }
    },
  })
}

function dissolveGroup() {
  const groupID = currentGroup.value?.groupID
  const userID = getLoginUserIDSync()
  if (!groupID) return
  uni.showModal({
    title: '解散群组',
    content: '确定要解散该群组吗？此操作不可撤销。',
    success: async (res) => {
      if (res.confirm) {
        try {
          if (userID !== getLoginUserIDSync()) return
          await groupApi.dissolveGroup({ group_id: groupID })
          if (userID !== getLoginUserIDSync()) return
          conversationStore.setGroupAccessState(groupID, 'dismissed')
          contactStore.removeGroup(groupID)
          uni.showToast({ title: '群组已解散', icon: 'success' })
          setTimeout(() => uni.switchTab({ url: '/pages/conversation/list/index' }), 500)
        } catch (e) {
          uni.showToast({ title: '解散失败', icon: 'none' })
        }
      }
    },
  })
}

function quitGroup() {
  const groupID = currentGroup.value?.groupID
  const userID = getLoginUserIDSync()
  if (!groupID) return
  uni.showModal({
    title: '退出群聊',
    content: '确定要退出该群聊吗？',
    success: async (res) => {
      if (res.confirm) {
        try {
          if (userID !== getLoginUserIDSync()) return
          await sdkQuitGroup(groupID)
          if (userID !== getLoginUserIDSync()) return
          conversationStore.setGroupAccessState(groupID, 'left')
          contactStore.removeGroup(groupID)
          uni.showToast({ title: '已退出', icon: 'success' })
          setTimeout(() => uni.switchTab({ url: '/pages/conversation/list/index' }), 500)
        } catch (e) {
          uni.showToast({ title: '退出失败', icon: 'none' })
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
.group-info-section {
  position: relative;
  margin: 28rpx 24rpx !important;
  overflow: hidden;
  border: 0;
  border-radius: 40rpx;
  color: #fff;
  background: linear-gradient(145deg,#0b2dd1,#1558ff 62%,#3973ff) !important;
  box-shadow: 0 20rpx 50rpx rgba(7,38,112,.14);
}

.group-header {
  display: flex;
  align-items: center;
  min-height: 190rpx;
  padding: 34rpx;
}

.group-detail {
  display: flex;
  flex-direction: column;
  margin-left: 20rpx;
}

.group-avatar {
  position: relative;
  flex-shrink: 0;
}

.group-avatar.editable {
  cursor: pointer;
}

.avatar-action {
  position: absolute;
  right: 0;
  bottom: 0;
  padding: 4rpx 8rpx;
  border-radius: 10rpx 0 0 0;
  color: #ffffff;
  background: rgba(0, 0, 0, 0.58);
  font-size: 20rpx;
  line-height: 28rpx;
}

.group-name {
  font-size: 32rpx;
  font-weight: 500;
  color: #ffffff;
}

.group-count {
  font-size: 26rpx;
  color: rgba(255,255,255,.56);
  margin-top: 4rpx;
}

.group-online {
  margin-top: 6rpx;
  color: #b9dcff;
  font-size: 24rpx;
}

.menu-section {
  background: #ffffff;
  margin-bottom: 20rpx;
}

.menu-item {
  display: flex;
  align-items: center;
  min-height: 44px;
  padding: 28rpx 30rpx;
  border-bottom: 1rpx solid #f3f7ff;
}

.menu-item:last-child {
  border-bottom: none;
}

.menu-text {
  flex: 1;
  font-size: 30rpx;
  color: #0d1d3b;
}

.menu-count, .menu-value {
  font-size: 26rpx;
  color: #74829b;
  margin-right: 12rpx;
  max-width: 300rpx;
}

.text-ellipsis {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.invite-code {
  color: var(--im-primary);
  font-weight: 500;
  letter-spacing: 4rpx;
}

.menu-arrow {
  font-size: 32rpx;
  color: #b9c5d9;
}

.setting-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 28rpx 30rpx;
  border-bottom: 1rpx solid #f3f7ff;
}

.setting-label {
  font-size: 30rpx;
  color: #0d1d3b;
}

.danger-section {
  padding: 40rpx 30rpx calc(40rpx + env(safe-area-inset-bottom));
}

.danger-btn {
  height: 44px;
  line-height: 44px;
  background: #ffffff;
  color: #ee0a24;
  font-size: 32rpx;
  border-radius: 16rpx;
  border: none;
}

@media (orientation: landscape) and (max-height: 500px) {
  .group-info-section { margin: 10px 16px !important; border-radius: 18px; box-shadow: 0 8px 24px rgba(7,38,112,.12); }
  .group-header { min-height: 80px; padding: 10px 16px; }
  .group-detail { margin-left: 12px; }
  .group-name { font-size: 18px; }
  .group-count { margin-top: 2px; font-size: 13px; }
  .group-online { margin-top: 2px; font-size: 12px; }
  .menu-section { margin-bottom: 8px; }
  .menu-item,
  .setting-item { min-height: 44px; padding: 0 18px; }
  .menu-text,
  .setting-label { font-size: 15px; }
  .menu-count,
  .menu-value { max-width: 360px; margin-right: 8px; font-size: 13px; }
  .menu-arrow { font-size: 22px; }
  .danger-section { padding: 12px 18px calc(12px + env(safe-area-inset-bottom)); }
  .danger-btn { border-radius: 12px; font-size: 16px; }
  :deep(.avatar-wrapper),
  :deep(.avatar-img),
  :deep(.avatar-default) { width: 64px !important; height: 64px !important; }
  :deep(.avatar-default) { font-size: 22px !important; }
}

/* LINKX group settings */
.group-info-section { margin: 24rpx; border: 1rpx solid rgba(255,255,255,.34); border-radius: 38rpx; background: radial-gradient(circle at 88% 10%,rgba(103,199,255,.46),transparent 28%),linear-gradient(145deg,#0b2dd1,#1558ff 58%,#3973ff)!important; box-shadow: 0 24rpx 62rpx rgba(17,57,207,.22); }
.menu-section { overflow: hidden; margin: 0 24rpx 18rpx; border: 1rpx solid rgba(23,71,255,.075); border-radius: 30rpx; background: rgba(255,255,255,.84); box-shadow: 0 14rpx 38rpx rgba(7,38,112,.045); }
.menu-item,.setting-item { border-bottom-color: rgba(23,71,255,.07); }
.danger-section { padding: 18rpx 24rpx calc(34rpx + env(safe-area-inset-bottom)); }
.danger-btn { min-height: 48px; border: 1rpx solid rgba(214,58,69,.18); border-radius: 24rpx; background: rgba(255,255,255,.82); box-shadow: 0 12rpx 32rpx rgba(128,25,38,.06); }

/* Reference GroupInfoSubpage structure, backed by LINKX group data and actions. */
.reference-subpage { display:flex; flex-direction:column; height:100vh; height:100dvh; min-height:0; padding:0; overflow:hidden; box-sizing:border-box; background:linear-gradient(180deg,#ebf3ff 0,#f4f8fd 42%,#f7fafc 100%); animation:reference-settings-enter .2s ease-out both; }
.settings-scroll { width:100%; height:0; flex:1; min-height:0; box-sizing:border-box; }
.group-profile-card,.members-card,.menu-section { margin:16px 16px 0; border:1px solid rgba(255,255,255,.9); border-radius:24px; background:#fff; box-shadow:0 1px 3px rgba(15,23,42,.06); box-sizing:border-box; }
.group-profile-card { display:flex; min-height:96px; padding:20px; align-items:center; }
.group-avatar { position:relative; width:56px; height:56px; flex:0 0 56px; }
.group-avatar :deep(.avatar-wrapper),.group-avatar :deep(.avatar-img),.group-avatar :deep(.avatar-default) { width:56px!important; height:56px!important; border-radius:16px!important; }
.group-avatar :deep(.avatar-default) { font-size:20px!important; }
.avatar-action { right:-2px; bottom:-2px; padding:1px 5px; border:2px solid #fff; border-radius:8px; color:#fff; background:#2563eb; font-size:9px; line-height:14px; }
.group-detail { flex:1; min-width:0; margin-left:14px; }
.group-name,.group-count,.group-online,.card-title,.preview-name,.menu-text,.announcement-role,.announcement-copy,.setting-label,.setting-note { display:block; }
.group-name { max-width:100%; color:#0f172a; font-size:18px; font-weight:600; line-height:25px; }
.group-count { margin-top:3px; color:#64748b; font-size:12px; line-height:17px; }
.group-online { margin-top:2px; color:#059669; font-size:11px; line-height:16px; }
.members-card { padding:16px; }
.card-heading { display:flex; margin-bottom:14px; align-items:center; justify-content:space-between; }
.card-title { color:#1e293b; font-size:12px; font-weight:600; line-height:17px; }
.heading-action { display:flex; align-items:center; color:#2563eb; font-size:12px; font-weight:600; line-height:17px; }
.heading-action image { width:14px; height:14px; margin-left:2px; }
.member-grid { display:grid; grid-template-columns:repeat(5,minmax(0,1fr)); gap:12px; }
.preview-member { min-width:0; display:flex; align-items:center; flex-direction:column; transition:transform .15s ease; }
.preview-member:active { transform:scale(.96); }
.preview-member :deep(.avatar-wrapper),.preview-member :deep(.avatar-img),.preview-member :deep(.avatar-default),.invite-avatar { width:44px!important; height:44px!important; border-radius:16px!important; }
.preview-member :deep(.avatar-default) { font-size:15px!important; }
.preview-name { width:48px; margin-top:4px; overflow:hidden; color:#475569; font-size:11px; font-weight:500; line-height:16px; text-align:center; text-overflow:ellipsis; white-space:nowrap; }
.preview-name.muted { color:#94a3b8; }
.invite-avatar { display:flex; align-items:center; justify-content:center; border:2px dashed #d7e0eb; background:#f8fafc; box-sizing:border-box; }
.invite-avatar image { width:20px; height:20px; opacity:.8; }
.menu-section { overflow:hidden; padding:0; }
.menu-item,.setting-item { min-height:64px; padding:14px 16px; border-bottom:1px solid #f1f5f9; box-sizing:border-box; }
.menu-item:last-child,.setting-item:last-child { border-bottom:0; }
.menu-text,.setting-label { color:#1e293b; font-size:14px; font-weight:600; line-height:20px; }
.menu-value { max-width:52%; margin:0; color:#64748b; font-size:12px; font-weight:500; line-height:18px; text-align:right; }
.menu-chevron,.row-icon { width:18px; height:18px; flex:0 0 18px; }
.row-end { display:flex; min-width:0; align-items:center; gap:8px; }
.invite-code { color:#2563eb; letter-spacing:.08em; }
.announcement-item { padding:14px 16px; border-bottom:1px solid #f1f5f9; }
.announcement-heading { display:flex; align-items:center; justify-content:space-between; }
.announcement-role { color:#94a3b8; font-size:11px; line-height:16px; }
.announcement-copy { margin-top:8px; padding:12px; overflow:hidden; border-radius:12px; color:#475569; background:#f8fafc; font-size:12px; line-height:18px; text-overflow:ellipsis; }
.announcement-editor-mask { position:fixed; z-index:1200; inset:0; padding:24px; display:flex; align-items:center; justify-content:center; background:rgba(15,23,42,.42); box-sizing:border-box; }
.announcement-editor { width:100%; max-width:420px; padding:22px; border-radius:24px; background:#fff; box-shadow:0 24px 64px rgba(15,23,42,.22); box-sizing:border-box; }
.announcement-editor-heading { display:flex; align-items:center; justify-content:space-between; }
.announcement-editor-title { color:#0f172a; font-size:18px; font-weight:600; line-height:26px; }
.announcement-editor-count { color:#94a3b8; font-size:11px; line-height:18px; }
.announcement-input { width:100%; height:160px; margin-top:16px; padding:14px; border:1px solid #dbe3ee; border-radius:16px; color:#0f172a; background:#f8fafc; font-family:var(--linkx-font-sans); font-size:14px; line-height:22px; box-sizing:border-box; }
.announcement-input::placeholder { color:#94a3b8; }
.announcement-editor-actions { margin-top:18px; display:flex; justify-content:flex-end; gap:10px; }
.announcement-cancel,.announcement-save { min-width:84px; height:44px; min-height:44px; margin:0; padding:0 18px; border:0; border-radius:14px; font-family:var(--linkx-font-sans); font-size:14px; line-height:44px; }
.announcement-cancel { color:#475569; background:#f1f5f9; }
.announcement-save { color:#fff; background:#1558ff; }
.announcement-cancel::after,.announcement-save::after { border:0; }
.announcement-cancel[disabled],.announcement-save[disabled] { opacity:.55; }
.group-text-editor-mask { position:fixed; z-index:1210; inset:0; padding:24px; display:flex; align-items:center; justify-content:center; background:rgba(15,23,42,.42); box-sizing:border-box; }
.group-text-editor { width:100%; max-width:380px; padding:22px; border-radius:24px; background:#fff; box-shadow:0 24px 64px rgba(15,23,42,.22); box-sizing:border-box; }
.group-text-editor-title { display:block; color:#0f172a; font-size:18px; font-weight:600; line-height:26px; }
.group-text-input { width:100%; height:48px; margin-top:16px; padding:0 14px; border:1px solid #dbe3ee; border-radius:14px; color:#0f172a; background:#f8fafc; font-family:var(--linkx-font-sans); font-size:14px; line-height:48px; box-sizing:border-box; }
.group-text-input::placeholder { color:#94a3b8; }
.group-text-editor-actions { margin-top:18px; display:flex; justify-content:flex-end; gap:10px; }
.group-text-cancel,.group-text-save { min-width:84px; height:44px; min-height:44px; margin:0; padding:0 18px; border:0; border-radius:14px; font-family:var(--linkx-font-sans); font-size:14px; line-height:44px; }
.group-text-cancel { color:#475569; background:#f1f5f9; }
.group-text-save { color:#fff; background:#1558ff; }
.group-text-cancel::after,.group-text-save::after { border:0; }
.group-text-cancel[disabled],.group-text-save[disabled] { opacity:.55; }
.setting-main { display:flex; min-width:0; align-items:center; }
.setting-icon { display:flex; width:36px; height:36px; margin-right:12px; align-items:center; justify-content:center; flex:0 0 36px; border-radius:12px; background:#eff6ff; }
.setting-icon image { width:17px; height:17px; }
.setting-copy { min-width:0; }
.setting-note { margin-top:1px; color:#94a3b8; font-size:11px; line-height:16px; }
.setting-item :deep(.uni-switch-input) { transform:scale(.82); transform-origin:right center; }
.action-section .menu-item { min-height:52px; }
.danger-section { padding:16px 16px calc(28px + env(safe-area-inset-bottom)); }
.danger-btn { display:flex; width:100%; height:48px; min-height:48px; margin:0; padding:0; align-items:center; justify-content:center; gap:8px; border:1px solid #fecdd3; border-radius:16px; color:#e11d48; background:#fff1f2; box-shadow:0 1px 2px rgba(15,23,42,.03); font-size:14px; font-weight:600; line-height:46px; }
.danger-btn image { width:17px; height:17px; }
.danger-btn::after { border:0; }
@keyframes reference-settings-enter { from { opacity:.65; transform:translateX(12px); } to { opacity:1; transform:translateX(0); } }
@media (orientation:landscape) and (max-height:500px) { .settings-scroll { padding:8px 20px 16px; }.group-profile-card,.members-card,.menu-section { margin:0 0 8px; }.group-profile-card { min-height:72px; padding:8px 14px; }.members-card { padding:10px 14px; }.card-heading { margin-bottom:8px; }.member-grid { grid-template-columns:repeat(5,64px); }.menu-item,.setting-item { min-height:48px; padding:6px 14px; }.danger-section { padding:2px 0 12px; }.danger-btn { width:220px; margin:auto; } }
</style>
