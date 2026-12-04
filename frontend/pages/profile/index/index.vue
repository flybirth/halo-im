<template>
  <view class="profile-page">
    <NavBar title="我的" :showBack="false" variant="primary" align="start" />
    <scroll-view class="profile-scroll" scroll-y>
      <view class="profile-content">
        <view class="user-card" hover-class="user-card-hover" hover-stay-time="80" @click="goEditInfo">
          <MyAvatar
            :src="selfInfo.faceURL || selfInfo.avatar"
            :name="selfInfo.nickname"
            :size="128"
          />
          <view class="user-info">
            <text class="user-name text-ellipsis">{{ selfInfo.nickname || '未设置昵称' }}</text>
            <view class="user-number-row">
              <text class="number-label">Halo号</text>
              <text class="number-value text-ellipsis">{{ selfInfo.registration_no || '—' }}</text>
            </view>
          </view>
          <image class="card-arrow" src="/static/icons/reference-chevron-right-white.png" mode="aspectFit" />
        </view>

        <view class="profile-group">
          <text class="section-label">连接与服务</text>
          <view class="menu-section">
            <view class="menu-item" @click="goWallet">
              <view class="menu-icon"><text>分</text></view>
              <view class="menu-copy"><text class="menu-title">我的积分</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
            <view v-if="hasMeeting" class="menu-item" hover-class="menu-item-hover" hover-stay-time="80" @click="goMeetings">
              <view class="menu-icon"><image src="/static/icons/reference-calendar-blue.png" mode="aspectFit" /></view>
              <view class="menu-copy"><text class="menu-title">会议中心</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
            <view v-if="hasLive" class="menu-item" hover-class="menu-item-hover" hover-stay-time="80" @click="goLive">
              <view class="menu-icon"><image src="/static/icons/reference-video.png" mode="aspectFit" /></view>
              <view class="menu-copy"><text class="menu-title">直播中心</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
            <view v-if="hasVideoCall" class="menu-item" hover-class="menu-item-hover" hover-stay-time="80" @click="goCallRecords">
              <view class="menu-icon"><image src="/static/icons/reference-phone-call-blue.png" mode="aspectFit" /></view>
              <view class="menu-copy"><text class="menu-title">通话记录</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
            <view class="menu-item" hover-class="menu-item-hover" hover-stay-time="80" @click="goFavorites">
              <view class="menu-icon favorite-icon"><text>★</text></view>
              <view class="menu-copy"><text class="menu-title">我的收藏</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
            <view class="menu-item" hover-class="menu-item-hover" hover-stay-time="80" @click="goInvite">
              <view class="menu-icon"><image src="/static/icons/reference-user-plus-blue.png" mode="aspectFit" /></view>
              <view class="menu-copy"><text class="menu-title">邀请好友</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
          </view>
        </view>

        <view class="profile-group">
          <text class="section-label">账户与支持</text>
          <view class="menu-section">
            <view class="menu-item" hover-class="menu-item-hover" hover-stay-time="80" @click="goSettings">
              <view class="menu-icon"><image src="/static/icons/reference-settings-blue.png" mode="aspectFit" /></view>
              <view class="menu-copy"><text class="menu-title">设置</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
            <view class="menu-item" hover-class="menu-item-hover" hover-stay-time="80" @click="goHelp">
              <view class="menu-icon"><image src="/static/icons/reference-help-circle-blue.png" mode="aspectFit" /></view>
              <view class="menu-copy"><text class="menu-title">帮助与反馈</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
          </view>
        </view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { computed } from 'vue'
import { storeToRefs } from 'pinia'
import { useUserStore } from '../../../store/user.js'
import { hasProjectFeature } from '../../../utils/projectFeatures.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'

const { selfInfo } = storeToRefs(useUserStore())
const hasVideoCall = computed(() => hasProjectFeature(selfInfo.value, 'video_call'))
const hasMeeting = computed(() => hasProjectFeature(selfInfo.value, 'meeting'))
const hasLive = computed(() => hasProjectFeature(selfInfo.value, 'live'))
const goEditInfo = () => uni.navigateTo({ url: '/pages/profile/editInfo/index' })
const goWallet = () => uni.navigateTo({ url: '/pages/profile/wallet/index' })
const goMeetings = () => uni.navigateTo({ url: '/pages/meeting/entry' })
const goLive = () => uni.navigateTo({ url: '/pages/live/index' })
const goCallRecords = () => uni.navigateTo({ url: '/pages/call/records' })
const goFavorites = () => uni.navigateTo({ url: '/pages/profile/favorites/index' })
const goInvite = () => uni.navigateTo({ url: '/pages/profile/invite/index' })
const goSettings = () => uni.navigateTo({ url: '/pages/profile/settings/index' })
const goHelp = () => uni.navigateTo({ url: '/pages/profile/help/index' })
</script>

<style scoped>
.profile-page {
  display: flex;
  flex-direction: column;
  height: 100vh;
  height: 100dvh;
  overflow: hidden;
  color: var(--im-ink);
  background: #F5F6F8;
}

.profile-scroll { flex: 1; min-height: 0; box-sizing: border-box; }
.profile-scroll :deep(.uni-scroll-view-content) { padding-bottom: calc(88px + env(safe-area-inset-bottom)); box-sizing: border-box; }
.profile-content { padding: 0 0 32px; display: flex; flex-direction: column; gap: 12px; }

.user-card {
  position: relative;
  min-height: 96px;
  margin: 0 12px;
  padding: 16px;
  display: flex;
  align-items: center;
  gap: 14px;
  overflow: hidden;
  border-radius: 12px;
  color: #fff;
  background: #0090FC;
  box-shadow: none;
  box-sizing: border-box;
  transition: background-color .12s ease;
}

.user-card-hover { background: #0078D4; }

.user-card :deep(.avatar-wrapper) {
  position: relative;
  z-index: 1;
  width: 64px !important;
  height: 64px !important;
  border: 2px solid rgba(255, 255, 255, .9);
  box-shadow: 0 4px 8px rgba(15, 23, 42, .18);
  box-sizing: content-box;
}

.user-card :deep(.avatar-img),
.user-card :deep(.avatar-default) {
  width: 64px !important;
  height: 64px !important;
}

.user-info { position: relative; z-index: 1; flex: 1; min-width: 0; }
.user-name { display: block; color: #fff; font-size: 18px; font-weight: 600; line-height: 24px; }

.user-number-row { margin-top: 4px; display: flex; align-items: center; gap: 8px; }
.number-label { padding: 1px 8px; border-radius: 4px; color: #fff; background: rgba(255, 255, 255, .18); font-size: 11px; font-weight: 500; line-height: 16px; }
.number-value { min-width: 0; color: rgba(255, 255, 255, .95); font-size: 13px; font-weight: 400; line-height: 18px; }
.card-arrow { position: relative; z-index: 1; flex: 0 0 auto; width: 20px; height: 20px; }

.profile-group { display: flex; flex-direction: column; gap: 0; }
.section-label { padding: 10px 28px 6px; color: #8A8A8A; font-size: 12px; font-weight: 400; line-height: 16px; }

.menu-section {
  overflow: hidden;
  margin: 0 12px;
  border: 0;
  border-radius: 10px;
  background: #fff;
  box-shadow: none;
}

.menu-item {
  min-height: 52px;
  padding: 0 16px;
  display: flex;
  align-items: center;
  gap: 12px;
  border-bottom: .5px solid #F0F2F5;
  box-sizing: border-box;
  transition: background-color .12s ease;
}

.menu-item:last-child { border-bottom: 0; }
.menu-item-hover { background: #F0F2F5; }
.menu-item.disabled { pointer-events: none; opacity: .58; }

.menu-icon {
  flex: 0 0 auto;
  width: 32px;
  height: 32px;
  display: flex;
  align-items: center;
  justify-content: center;
  border-radius: 8px;
  color: #0090FC;
  background: #E8F1FF;
}

.menu-icon image { width: 18px; height: 18px; display: block; }
.favorite-icon text { color: #0090FC; font-size: 16px; line-height: 16px; }
.menu-copy { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.menu-title { color: #1A1A1A; font-size: 16px; font-weight: 400; line-height: 22px; }
.menu-arrow { flex: 0 0 auto; width: 14px; height: 14px; opacity: .45; }

@media (orientation: landscape) and (max-height: 500px) {
  .profile-scroll :deep(.uni-scroll-view-content) { padding-bottom: 72px; }
  .profile-content { padding: 8px 14px 18px; display: grid; grid-template-columns: .92fr 1fr 1fr; gap: 10px; align-items: start; }
  .user-card { min-height: 244px; padding: 16px; flex-direction: column; align-items: flex-start; gap: 10px; }
  .card-arrow { position: absolute; right: 16px; top: 50%; }
  .menu-item { min-height: 68px; padding: 12px; gap: 10px; }
  .menu-icon { width: 40px; height: 40px; border-radius: 14px; }
}
</style>
