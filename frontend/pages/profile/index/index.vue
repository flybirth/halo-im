<template>
  <view class="profile-page">
    <NavBar title="我的" :showBack="false" variant="profile" />
    <scroll-view class="profile-scroll" scroll-y>
      <view class="profile-content">
        <view class="user-card" hover-class="user-card-hover" hover-stay-time="80" @click="goEditInfo">
          <view class="hero-glow hero-glow-top" />
          <view class="hero-glow hero-glow-bottom" />
          <MyAvatar
            :src="selfInfo.faceURL || selfInfo.avatar"
            :name="selfInfo.nickname"
            :size="128"
          />
          <view class="user-info">
            <text class="user-kicker">个人资料</text>
            <text class="user-name text-ellipsis">{{ selfInfo.nickname || '未设置昵称' }}</text>
            <view class="user-number-row">
              <text class="number-label">LINKX号</text>
              <text class="number-value text-ellipsis">{{ selfInfo.registration_no || '—' }}</text>
            </view>
            <text class="user-hint">点击查看和编辑资料</text>
          </view>
          <image class="card-arrow" src="/static/icons/reference-chevron-right-white.png" mode="aspectFit" />
        </view>

        <view class="profile-group">
          <text class="section-label">连接与服务</text>
          <view class="menu-section">
            <view class="menu-item" @click="goWallet">
              <view class="menu-icon"><text>分</text></view>
              <view class="menu-copy"><text class="menu-title">我的积分</text><text class="menu-description">查看红包及调账流水</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
            <view class="menu-item" hover-class="menu-item-hover" hover-stay-time="80" @click="goCallRecords">
              <view class="menu-icon"><image src="/static/icons/reference-phone-call-blue.png" mode="aspectFit" /></view>
              <view class="menu-copy"><text class="menu-title">通话记录</text><text class="menu-description">查看语音与视频通话历史</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
            <view class="menu-item" hover-class="menu-item-hover" hover-stay-time="80" @click="goFavorites">
              <view class="menu-icon favorite-icon"><text>★</text></view>
              <view class="menu-copy"><text class="menu-title">我的收藏</text><text class="menu-description">查看收藏的聊天消息与附件</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
            <view class="menu-item" hover-class="menu-item-hover" hover-stay-time="80" @click="goInvite">
              <view class="menu-icon"><image src="/static/icons/reference-user-plus-blue.png" mode="aspectFit" /></view>
              <view class="menu-copy"><text class="menu-title">邀请好友</text><text class="menu-description">分享邀请链接，认识更多朋友</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
          </view>
        </view>

        <view class="profile-group">
          <text class="section-label">账户与支持</text>
          <view class="menu-section">
            <view class="menu-item" hover-class="menu-item-hover" hover-stay-time="80" @click="goSettings">
              <view class="menu-icon"><image src="/static/icons/reference-settings-blue.png" mode="aspectFit" /></view>
              <view class="menu-copy"><text class="menu-title">设置</text><text class="menu-description">账户隐私、服务支持与存储管理</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
            <view class="menu-item" hover-class="menu-item-hover" hover-stay-time="80" @click="goHelp">
              <view class="menu-icon"><image src="/static/icons/reference-help-circle-blue.png" mode="aspectFit" /></view>
              <view class="menu-copy"><text class="menu-title">帮助与反馈</text><text class="menu-description">常见问题、建议和问题反馈</text></view>
              <image class="menu-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
          </view>
        </view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { ref } from 'vue'
import { storeToRefs } from 'pinia'
import { useUserStore } from '../../../store/user.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'

const { selfInfo } = storeToRefs(useUserStore())
const goEditInfo = () => uni.navigateTo({ url: '/pages/profile/editInfo/index' })
const goWallet = () => uni.navigateTo({ url: '/pages/profile/wallet/index' })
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
  background: linear-gradient(180deg, #ebf3ff 0%, #f4f8fd 44%, #f7fafc 100%);
}

.profile-scroll { flex: 1; min-height: 0; box-sizing: border-box; }
.profile-scroll :deep(.uni-scroll-view-content) { padding-bottom: calc(88px + env(safe-area-inset-bottom)); box-sizing: border-box; }
.profile-content { padding: 8px 16px 32px; display: flex; flex-direction: column; gap: 16px; }

.user-card {
  position: relative;
  min-height: 144px;
  padding: 20px;
  display: flex;
  align-items: center;
  gap: 16px;
  overflow: hidden;
  border-radius: 28px;
  color: #fff;
  background: linear-gradient(90deg, #2563eb 0%, #3b82f6 50%, #2563eb 100%);
  box-shadow: 0 10px 22px rgba(37, 99, 235, .2);
  box-sizing: border-box;
  transition: transform .15s ease, filter .15s ease;
}

.user-card-hover { transform: scale(.99); filter: brightness(.98); }

.hero-glow { position: absolute; pointer-events: none; }
.hero-glow-top { top: -40px; right: -40px; width: 176px; height: 176px; border-radius: 50%; background: rgba(255, 255, 255, .1); filter: blur(12px); }
.hero-glow-bottom { right: 0; bottom: 0; width: 144px; height: 144px; border: 20px solid rgba(255, 255, 255, .05); border-radius: 50%; transform: translate(25%, 35%); box-sizing: border-box; }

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
.user-kicker { display: block; margin-bottom: 2px; color: rgba(219, 234, 254, .9); font-size: 12px; font-weight: 500; line-height: 17px; }
.user-name { display: block; color: #fff; font-size: 20px; font-weight: 600; letter-spacing: -.02em; line-height: 25px; }

.user-number-row { margin-top: 6px; display: flex; align-items: center; gap: 8px; }
.number-label { padding: 2px 10px; border-radius: 999px; color: #fff; background: rgba(255, 255, 255, .2); font-size: 11px; font-weight: 600; line-height: 16px; }
.number-value { min-width: 0; color: rgba(255, 255, 255, .95); font-family: var(--linkx-font-display); font-size: 12px; font-weight: 500; line-height: 17px; }
.user-hint { display: block; margin-top: 4px; color: rgba(219, 234, 254, .8); font-size: 12px; line-height: 17px; }
.card-arrow { position: relative; z-index: 1; flex: 0 0 auto; width: 20px; height: 20px; }

.profile-group { display: flex; flex-direction: column; gap: 8px; }
.section-label { padding: 0 8px; color: #64748b; font-size: 12px; font-weight: 600; letter-spacing: -.01em; line-height: 17px; }

.menu-section {
  overflow: hidden;
  border: 1px solid rgba(255, 255, 255, .9);
  border-radius: 24px;
  background: #fff;
  box-shadow: 0 1px 3px rgba(15, 23, 42, .08);
}

.menu-item {
  min-height: 76px;
  padding: 16px;
  display: flex;
  align-items: center;
  gap: 14px;
  border-bottom: 1px solid #f1f5f9;
  box-sizing: border-box;
  transition: background-color .15s ease;
}

.menu-item:last-child { border-bottom: 0; }
.menu-item-hover { background: rgba(248, 250, 252, .8); }
.menu-item.disabled { pointer-events: none; opacity: .58; }

.menu-icon {
  flex: 0 0 auto;
  width: 44px;
  height: 44px;
  display: flex;
  align-items: center;
  justify-content: center;
  border-radius: 16px;
  color: #2563eb;
  background: #eff6ff;
}

.menu-icon image { width: 20px; height: 20px; display: block; }
.favorite-icon text { color: #2563eb; font-size: 20px; line-height: 20px; }
.menu-copy { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.menu-title { color: #0f172a; font-size: 15px; font-weight: 600; line-height: 20px; }
.menu-description { margin-top: 2px; overflow: hidden; color: #94a3b8; font-size: 12px; line-height: 17px; text-overflow: ellipsis; white-space: nowrap; }
.menu-arrow { flex: 0 0 auto; width: 16px; height: 16px; transition: transform .15s ease; }
.menu-item-hover .menu-arrow { transform: translateX(2px); }

@media (orientation: landscape) and (max-height: 500px) {
  .profile-scroll :deep(.uni-scroll-view-content) { padding-bottom: 72px; }
  .profile-content { padding: 8px 14px 18px; display: grid; grid-template-columns: .92fr 1fr 1fr; gap: 10px; align-items: start; }
  .user-card { min-height: 244px; padding: 16px; flex-direction: column; align-items: flex-start; gap: 10px; }
  .card-arrow { position: absolute; right: 16px; top: 50%; }
  .menu-item { min-height: 68px; padding: 12px; gap: 10px; }
  .menu-icon { width: 40px; height: 40px; border-radius: 14px; }
}
</style>
