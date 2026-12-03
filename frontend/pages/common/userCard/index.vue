<template>
  <view class="page-container">
    <NavBar title="详细资料" back-label="返回" />

    <scroll-view class="profile-scroll" scroll-y>
      <view v-if="userInfo" class="profile-content">
        <view class="profile-card">
          <MyAvatar
            :src="userInfo.faceURL || userInfo.avatar"
            :name="userInfo.nickname"
            :user-id="targetUserID"
            :size="128"
            :round="false"
          />
          <view class="identity-copy">
            <view class="name-row">
              <text class="profile-name text-ellipsis">{{ isOfficialService ? 'LINKX 官方客服' : (friendRecord?.remark || userInfo.nickname || userInfo.username) }}</text>
              <OfficialBadge v-if="isOfficialService" compact />
            </view>
            <view v-if="userInfo.registration_no_masked" class="registration-row" @click="copyRegistrationNo">
              <text class="registration-number">LINKX号：{{ userInfo.registration_no_masked }}</text>
              <image src="/static/icons/reference-copy-grey.png" mode="aspectFit" />
            </view>
            <view v-if="presenceText" class="presence-pill" :class="{ online: userInfo.presence?.is_online }">
              <view class="presence-dot" />
              <text>{{ presenceText }}</text>
            </view>
            <text class="profile-subtitle">{{ isOfficialService ? 'LINKX 平台官方服务账号，请认准认证标识' : (userInfo.signature || '这个人还没有填写个性签名') }}</text>
          </view>
        </view>

        <view class="primary-actions">
          <button v-if="canChat" class="primary-action" @click="goChat">
            <image src="/static/icons/reference-message-square-white.png" mode="aspectFit" />
            <text>发消息</text>
          </button>
          <button v-if="canCall" class="primary-action call-action" @click="startDirectCall('c101')">
            <image src="/static/icons/reference-phone-call-blue.png" mode="aspectFit" />
            <text>语音通话</text>
          </button>
          <button v-if="canCall" class="primary-action call-action video" @click="startDirectCall('c100')">
            <image src="/static/icons/reference-video-green.png" mode="aspectFit" />
            <text>视频通话</text>
          </button>
          <button v-if="canAddFriend" class="primary-action" @click="addFriendHandler">
            <image src="/static/icons/reference-user-plus-white.png" mode="aspectFit" />
            <text>添加好友</text>
          </button>
          <button v-if="relationshipStatus === 'pending' && !isBlocked" class="primary-action pending" disabled>
            <image src="/static/icons/reference-clock-blue.png" mode="aspectFit" />
            <text>申请等待对方处理</text>
          </button>
        </view>

        <view v-if="isOfficialService" class="official-card">
          <image src="/static/icons/reference-shield-green.png" mode="aspectFit" />
          <view><text>平台认证账号</text><text>这是 LINKX 唯一官方客服账号</text></view>
        </view>

        <view v-if="canDeleteFriend" class="friend-detail-list">
          <view class="friend-detail-row" hover-class="friend-detail-row-hover" @click="editFriendRemark">
            <view class="friend-detail-icon">备</view>
            <view class="friend-detail-copy"><text>好友备注</text><text>{{ friendRecord?.remark || '未设置，点击添加' }}</text></view>
            <image class="row-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
          </view>
        </view>

        <view v-if="relationshipStatus === 'error' && !isSelf" class="relationship-error">
          <text>关系状态暂时不可用，安全操作已保护性隐藏</text>
          <button class="relationship-retry" @click="loadRelationship">重新同步</button>
        </view>

        <view v-if="!isOfficialService && (canDeleteFriend || (!isSelf && !isBlocked) || isBlocked)" class="security-section">
          <text class="section-title">关系与安全</text>
          <view class="security-card">
            <button v-if="canDeleteFriend" class="security-row danger" hover-class="security-row-hover" @click="deleteFriendHandler">
              <view class="security-leading"><view class="security-icon danger-icon"><image src="/static/icons/reference-trash-red.png" mode="aspectFit" /></view><view><text>删除好友</text><text>删除后将不再出现在联系人列表</text></view></view><image class="row-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </button>
            <button v-if="!isSelf && !isBlocked" class="security-row" hover-class="security-row-hover" @click="addBlackHandler">
              <view class="security-leading"><view class="security-icon"><image src="/static/icons/reference-bell-off-blue.png" mode="aspectFit" /></view><view><text>加入黑名单</text><text>不再接收对方的消息与申请</text></view></view><image class="row-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </button>
            <button v-if="isBlocked" class="security-row" hover-class="security-row-hover" @click="removeBlackHandler">
              <view class="security-leading"><view class="security-icon"><image src="/static/icons/reference-user-plus-blue.png" mode="aspectFit" /></view><view><text>移出黑名单</text><text>恢复接收对方的消息与申请</text></view></view><image class="row-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </button>
          </view>
        </view>
      </view>

      <view v-else-if="userLoadStatus === 'restricted'" class="user-error-state">
        <text>群内资料已隐藏</text>
        <text class="restricted-hint">请使用完整 LINKX号或账号进行精确搜索</text>
      </view>
      <view v-else-if="userLoadStatus === 'error'" class="user-error-state">
        <text>用户资料加载失败</text>
        <button class="relationship-retry" @click="loadUserInfo">重新加载</button>
      </view>
      <view v-else class="loading-state">
        <view class="loading-spinner" />
        <text>正在加载用户资料...</text>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { ref, computed } from 'vue'
import { onLoad } from '@dcloudio/uni-app'
import { getUsersInfo, checkFriend, addFriend, deleteFriend, addBlack, removeBlack, getOneConversation } from '@/composables/useIMSDK.js'
import { updateFriendRemark } from '../../../api/user.js'
import { useContactStore } from '../../../store/contact.js'
import { useConversationStore } from '../../../store/conversation.js'
import { useMessageStore } from '../../../store/message.js'
import { useCallStore } from '../../../store/call.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'
import OfficialBadge from '../../../components/OfficialBadge/index.vue'
import { getIMUserID, isOfficialCustomerService } from '../../../utils/storage.js'
import { accessErrorMessage } from '../../../utils/accessError.js'
import { SessionType } from '../../../config/constants.js'
import { getUserInfo } from '../../../api/user.js'

const contactStore = useContactStore()
const conversationStore = useConversationStore()
const messageStore = useMessageStore()
const callStore = useCallStore()

const userInfo = ref(null)
const isFriend = ref(false)
const isBlocked = ref(false)
const targetUserID = ref('')
const sourceGroupID = ref('')
const canAddFromGroupSource = ref(false)
const userLoadStatus = ref('loading')
const relationshipStatus = ref('loading')

const isSelf = computed(() => targetUserID.value === getIMUserID())
const isOfficialService = computed(() => isOfficialCustomerService(targetUserID.value))
const canChat = computed(() => !isBlocked.value && relationshipStatus.value === 'friend')
const canCall = computed(() => canChat.value && !isSelf.value && !isOfficialService.value)
const canAddFriend = computed(() => !isOfficialService.value && !isSelf.value && !isBlocked.value && relationshipStatus.value === 'stranger' && (!sourceGroupID.value || canAddFromGroupSource.value))
const canDeleteFriend = computed(() => !isOfficialService.value && !isBlocked.value && relationshipStatus.value === 'friend')
const friendRecord = computed(() => contactStore.friendList.find((friend) => (
  (friend.friendUserID || friend.userID) === targetUserID.value
)) || null)
const presenceText = computed(() => {
  const presence = userInfo.value?.presence
  if (!presence?.visible) return ''
  if (presence.is_online) return '在线'
  const lastSeen = presence.last_offline_at || presence.last_online_at
  return lastSeen ? `最后在线：${formatPresenceTime(lastSeen)}` : '离线'
})

function formatPresenceTime(value) {
  return String(value || '').replace('T', ' ').slice(0, 16)
}

function copyRegistrationNo() {
  const registrationNo = userInfo.value?.registration_no_masked || ''
  if (!registrationNo) return
  uni.setClipboardData({
    data: registrationNo,
    success: () => uni.showToast({ title: 'LINKX号已复制', icon: 'success' }),
  })
}

onLoad((query) => {
  targetUserID.value = query.user_id || ''
  sourceGroupID.value = query.source === 'group' ? (query.group_id || '') : ''
  loadUserInfo()
})

async function loadUserInfo() {
  userLoadStatus.value = 'loading'
  userInfo.value = null
  canAddFromGroupSource.value = false
  if (!targetUserID.value) {
    userLoadStatus.value = 'error'
    return
  }
  try {
    let business = null
    if (sourceGroupID.value) {
      // Verify the group-origin capability before asking the SDK for the
      // public profile. This prevents a slow/failed business request from
      // briefly rendering the full SDK nickname or ID.
      try {
        business = await getUserInfo(targetUserID.value, sourceGroupID.value)
      } catch {
        userLoadStatus.value = 'error'
        return
      }
      const groupProfileVisible = business?.data?.group_profile_visible === true
        || Number(business?.data?.group_profile_visible) === 1
      if (!groupProfileVisible) {
        userLoadStatus.value = 'restricted'
        return
      }
    }
    const res = await getUsersInfo([targetUserID.value])
    const sdkUser = res?.data?.[0]
    if (!sdkUser) throw new Error('USER_INFO_RESPONSE_INVALID')
    userInfo.value = sdkUser
    if (business) {
      userInfo.value = { ...userInfo.value, ...(business.data || {}) }
      if (!sourceGroupID.value || business.data?.can_add_from_group === true || Number(business.data?.can_add_from_group) === 1) {
        canAddFromGroupSource.value = true
      }
    }
    const blacks = contactStore.blackList
    isBlocked.value = blacks.some((item) => (item.userID || item.friendUserID) === targetUserID.value)
    userLoadStatus.value = 'ready'
    await loadRelationship()
  } catch {
    userLoadStatus.value = 'error'
    relationshipStatus.value = 'error'
    uni.showToast({ title: '获取用户信息失败', icon: 'none' })
  }
}

function hasPendingFriendApplication() {
  return (contactStore.sentFriendApplications || []).some(
    (application) => application.toUserID === targetUserID.value && Number(application.handleResult) === 0,
  )
}

async function loadRelationship() {
  if (isSelf.value) {
    isFriend.value = false
    relationshipStatus.value = 'self'
    return
  }
  relationshipStatus.value = 'loading'
  try {
    const checkRes = await checkFriend([targetUserID.value])
    const result = Number(checkRes?.data?.[0]?.result)
    if (result !== 0 && result !== 1) throw new Error('FRIEND_RELATION_RESPONSE_INVALID')
    isFriend.value = result === 1
    relationshipStatus.value = isFriend.value
      ? 'friend'
      : (hasPendingFriendApplication() ? 'pending' : 'stranger')
  } catch {
    isFriend.value = false
    relationshipStatus.value = 'error'
  }
}

async function goChat() {
  if (!canChat.value) {
    uni.showToast({ title: '当前关系状态无法发消息', icon: 'none' })
    return
  }
  let targetConv = conversationStore.conversationList.find((conversation) => (
    conversation?.conversationType === SessionType.Single
    && conversation?.userID === targetUserID.value
    && conversation?.conversationID
  )) || null
  try {
    const res = await getOneConversation({
      sourceID: targetUserID.value,
      sessionType: SessionType.Single,
    })
    const conv = res?.data || res
    if (conv?.conversationID) targetConv = conv
  } catch {
  }
  if (!targetConv?.conversationID) {
    uni.showToast({ title: '会话暂时无法打开，请从消息列表重试', icon: 'none' })
    return
  }
  if (messageStore.lastConversationID !== targetConv.conversationID) messageStore.resetMessageState()
  conversationStore.setCurrentConversation(targetConv)
  uni.navigateTo({ url: '/pages/conversation/chat/index' })
}

async function startDirectCall(type) {
  if (!canCall.value || !userInfo.value) return
  try {
    await callStore.startOutgoing({
      userID: targetUserID.value,
      nickname: userInfo.value.nickname || userInfo.value.username || targetUserID.value,
      faceURL: userInfo.value.faceURL || userInfo.value.avatar || '',
    }, type)
  } catch (error) {
    const message = accessErrorMessage(error) || error?.message
    if (message) uni.showToast({ title: message, icon: 'none' })
  }
}

async function addFriendHandler() {
  if (!canAddFriend.value) {
    uni.showToast({ title: relationshipStatus.value === 'pending' ? '好友申请正在等待处理' : '关系状态尚未就绪', icon: 'none' })
    return
  }

  try {
    if (sourceGroupID.value) {
      const sourceCheck = await getUserInfo(targetUserID.value, sourceGroupID.value)
      const allowed = sourceCheck?.data?.can_add_from_group === true || Number(sourceCheck?.data?.can_add_from_group) === 1
      if (!allowed) {
        canAddFromGroupSource.value = false
        uni.showToast({ title: '群内添加入口已关闭，请使用完整 LINKX号精确搜索', icon: 'none' })
        return
      }
    }
    await addFriend({
      toUserID: targetUserID.value,
      reqMsg: '请求添加你为好友',
    })
    await contactStore.getFriendApplicationList()
    relationshipStatus.value = 'pending'
    uni.showToast({ title: '好友申请已发送', icon: 'success' })
  } catch (e) {
    uni.showToast({ title: '发送申请失败', icon: 'none' })
  }
}

function editFriendRemark() {
  if (!canDeleteFriend.value) return
  uni.showModal({
    title: '设置好友备注',
    editable: true,
    content: friendRecord.value?.remark || '',
    placeholderText: userInfo.value?.nickname || '输入备注名称',
    confirmText: '保存',
    success: async (result) => {
      if (!result.confirm) return
      const remark = String(result.content || '').trim().slice(0, 32)
      try {
        await updateFriendRemark(targetUserID.value, remark)
        await contactStore.getFriendList()
        contactStore.updateFriendInfo({
          friendUserID: targetUserID.value,
          userID: targetUserID.value,
          remark,
        })
        const conversation = conversationStore.conversationList.find((item) => item.userID === targetUserID.value)
        if (conversation) conversationStore.updateConversations({ ...conversation, showName: remark || userInfo.value?.nickname || conversation.showName })
        uni.showToast({ title: '备注已保存', icon: 'success' })
      } catch (error) {
        uni.showToast({ title: '备注保存失败', icon: 'none' })
      }
    },
  })
}

async function deleteFriendHandler() {
  if (!canDeleteFriend.value) {
    uni.showToast({ title: '当前关系状态无法删除好友', icon: 'none' })
    return
  }
  uni.showModal({
    title: '确认删除',
    content: '确定要删除该好友吗？',
    success: async (res) => {
      if (res.confirm) {
        if (!canDeleteFriend.value) {
          uni.showToast({ title: '关系状态已变更，操作已取消', icon: 'none' })
          return
        }
        try {
          await deleteFriend(targetUserID.value)
          isFriend.value = false
          relationshipStatus.value = 'stranger'
          contactStore.removeFriend(targetUserID.value)
          uni.showToast({ title: '已删除', icon: 'success' })
        } catch (e) {
          uni.showToast({ title: '删除失败', icon: 'none' })
        }
      }
    },
  })
}

async function addBlackHandler() {
  if (isSelf.value || isBlocked.value) return
  try {
    await addBlack({ toUserID: targetUserID.value })
    await contactStore.getBlackList()
    isBlocked.value = true
    uni.showToast({ title: '已加入黑名单', icon: 'success' })
  } catch (e) {
    uni.showToast({ title: '操作失败', icon: 'none' })
  }
}

async function removeBlackHandler() {
  if (!isBlocked.value) return
  try {
    await removeBlack(targetUserID.value)
    isBlocked.value = false
    contactStore.removeBlack(targetUserID.value)
    uni.showToast({ title: '已移出黑名单', icon: 'success' })
  } catch (e) {
    uni.showToast({ title: '操作失败', icon: 'none' })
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

.profile-scroll { flex: 1; min-height: 0; }
.profile-scroll :deep(.uni-scroll-view-content) { padding-bottom: calc(32px + env(safe-area-inset-bottom)); box-sizing: border-box; }
.profile-content { padding: 16px; display: flex; flex-direction: column; gap: 16px; }

.profile-card {
  padding: 20px;
  display: flex;
  align-items: flex-start;
  gap: 16px;
  border: 1px solid rgba(255, 255, 255, .9);
  border-radius: 24px;
  background: #fff;
  box-shadow: 0 1px 3px rgba(15, 23, 42, .08);
}

.profile-card :deep(.avatar-wrapper),
.profile-card :deep(.avatar-img),
.profile-card :deep(.avatar-default) {
  width: 64px !important;
  height: 64px !important;
  border-radius: 16px !important;
  box-shadow: 0 4px 8px rgba(15, 23, 42, .12) !important;
}

.identity-copy { flex: 1; min-width: 0; }
.name-row { display: flex; align-items: center; gap: 8px; min-width: 0; }
.profile-name { min-width: 0; color: #0f172a; font-size: 18px; font-weight: 600; letter-spacing: -.02em; line-height: 24px; }

.registration-row { margin-top: 4px; display: flex; align-items: center; gap: 4px; color: #64748b; }
.registration-number { font-family: var(--linkx-font-display); font-size: 12px; font-weight: 500; line-height: 17px; }
.registration-row image { width: 14px; height: 14px; }

.presence-pill { width: max-content; margin-top: 6px; padding: 2px 7px; display: flex; align-items: center; gap: 5px; border-radius: 999px; color: #64748b; background: #f1f5f9; font-size: 10px; line-height: 15px; }
.presence-dot { width: 6px; height: 6px; border-radius: 50%; background: #94a3b8; }
.presence-pill.online { color: #047857; background: #ecfdf5; }
.presence-pill.online .presence-dot { background: #10b981; }
.profile-subtitle { display: block; max-width: 100%; margin-top: 8px; color: #94a3b8; font-size: 12px; line-height: 17px; }

.primary-actions { display: flex; gap: 12px; }
.primary-action {
  flex: 1;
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

.primary-action::after, .security-row::after, .relationship-retry::after { border: 0; }
.primary-action:active { transform: scale(.95); background: #1d4ed8; }
.primary-action image { width: 20px; height: 20px; }
.primary-action.call-action { color: #0f172a; background: #fff; border: 1px solid #e2e8f0; box-shadow: 0 1px 2px rgba(15, 23, 42, .06); }
.primary-action.call-action:active { background: #f8fafc; }
.primary-action.pending { color: #64748b; background: #fff; box-shadow: 0 1px 2px rgba(15, 23, 42, .06); }

.official-card {
  padding: 16px;
  display: flex;
  align-items: center;
  gap: 12px;
  border: 1px solid #d1fae5;
  border-radius: 24px;
  background: rgba(236, 253, 245, .8);
}

.official-card > image { flex: 0 0 auto; width: 24px; height: 24px; }
.official-card > view { display: flex; flex-direction: column; }
.official-card text:first-child { color: #064e3b; font-size: 12px; font-weight: 600; line-height: 17px; }
.official-card text:last-child { margin-top: 2px; color: #047857; font-size: 11px; line-height: 16px; }

.friend-detail-list { overflow: hidden; border: 1px solid #e8eef7; border-radius: 16px; background: #fff; }
.friend-detail-row { min-height: 68px; padding: 12px 16px; display: flex; align-items: center; gap: 12px; box-sizing: border-box; }
.friend-detail-row-hover { background: #f8fafc; }
.friend-detail-icon { width: 38px; height: 38px; display: flex; align-items: center; justify-content: center; flex: 0 0 38px; border-radius: 12px; color: #1558ff; background: #edf3ff; font-size: 14px; font-weight: 600; }
.friend-detail-copy { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.friend-detail-copy text:first-child { color: #1e293b; font-size: 14px; font-weight: 600; line-height: 20px; }
.friend-detail-copy text:last-child { margin-top: 2px; overflow: hidden; color: #94a3b8; font-size: 12px; line-height: 17px; text-overflow: ellipsis; white-space: nowrap; }

.security-section { display: flex; flex-direction: column; gap: 8px; }
.section-title { padding: 0 8px; color: #64748b; font-size: 12px; font-weight: 600; line-height: 17px; }
.security-card { overflow: hidden; border: 1px solid rgba(255, 255, 255, .9); border-radius: 24px; background: #fff; box-shadow: 0 1px 3px rgba(15, 23, 42, .08); }

.security-row {
  width: 100%;
  min-height: 76px;
  margin: 0;
  padding: 16px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  border: 0;
  border-bottom: 1px solid #f1f5f9;
  border-radius: 0;
  color: #0f172a;
  background: transparent;
  line-height: 1.2;
  text-align: left;
  transition: background-color .15s ease;
}

.security-row:last-child { border-bottom: 0; }
.security-row-hover { background: #f8fafc; }
.security-leading { flex: 1; min-width: 0; display: flex; align-items: center; gap: 14px; }
.security-leading > view:last-child { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.security-leading > view:last-child > text:first-child { color: #0f172a; font-size: 15px; font-weight: 600; line-height: 20px; }
.security-leading > view:last-child > text:last-child { margin-top: 2px; color: #94a3b8; font-size: 12px; line-height: 17px; }
.security-row.danger .security-leading > view:last-child > text:first-child { color: #dc2626; }

.security-icon { flex: 0 0 auto; width: 44px; height: 44px; display: flex; align-items: center; justify-content: center; border-radius: 16px; background: #eff6ff; }
.security-icon image { width: 20px; height: 20px; }
.danger-icon { background: #fef2f2; }
.row-chevron { flex: 0 0 auto; width: 16px; height: 16px; }

.relationship-error, .user-error-state, .loading-state { min-height: 180px; padding: 24px; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 12px; color: #64748b; text-align: center; }
.restricted-hint { color: #94a3b8; font-size: 13px; line-height: 19px; }
.relationship-error { min-height: 112px; border: 1px solid #e2e8f0; border-radius: 24px; background: #fff; font-size: 13px; }
.relationship-retry { min-width: 96px; min-height: 44px; margin: 0; padding: 0 16px; border: 0; border-radius: 12px; color: #fff; background: #2563eb; font-size: 12px; line-height: 44px; }
.loading-spinner { width: 24px; height: 24px; border: 3px solid #dbeafe; border-top-color: #2563eb; border-radius: 50%; animation: spin .8s linear infinite; }

@keyframes spin { to { transform: rotate(360deg); } }

@media (orientation: landscape) and (max-height: 500px) {
  .profile-content { padding: 10px 18px 18px; display: grid; grid-template-columns: minmax(300px, .88fr) minmax(390px, 1.12fr); gap: 10px 14px; align-items: start; }
  .profile-card, .primary-actions, .official-card, .relationship-error { grid-column: 1; }
  .security-section { grid-column: 2; grid-row: 1 / span 4; }
}
</style>
