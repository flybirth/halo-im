<template>
  <view class="video-preview-page">
    <view
      class="video-preview-player-shell"
      :style="{
        top: `${headerHeight}px`,
        bottom: `${actionBarHeight}px`,
      }"
    >
      <video
        v-if="videoURL && !showMoreSheet"
        id="chat-video-preview-player"
        class="video-preview-player"
        :src="videoURL"
        :poster="posterURL"
        autoplay
        controls
        playsinline
        object-fit="contain"
        :enable-progress-gesture="true"
        :show-center-play-btn="true"
        :show-fullscreen-btn="false"
        @error="handleVideoError"
      ></video>
    </view>
    <view
      class="video-preview-header"
      :style="{ height: `${headerHeight}px` }"
      @click="goBack"
    >
      <view
        class="video-preview-header-content"
        :style="{ marginTop: `${statusBarHeight}px` }"
      >
        <button class="video-preview-back" aria-label="返回" @click.stop="goBack">
          <image src="/static/icons/reference-chevron-left.png" mode="aspectFit" />
        </button>
        <text class="video-preview-title">视频</text>
      </view>
    </view>
    <view
      class="video-preview-action-bar"
      :style="{
        height: `${actionBarHeight}px`,
        paddingBottom: `${bottomSafeAreaHeight}px`,
      }"
    >
      <view class="video-preview-action-bar-content">
        <button class="video-preview-action" aria-label="转发" @click="emitVideoAction('forward')">
          <image src="/static/icons/share.png" mode="aspectFit" />
        </button>
        <button class="video-preview-action" aria-label="保存到相册" @click="emitVideoAction('save', videoURL)">
          <view class="video-preview-download-icon">
            <view class="video-preview-download-arrow"></view>
            <view class="video-preview-download-line"></view>
          </view>
        </button>
        <button class="video-preview-action" aria-label="引用消息" @click="emitVideoAction('quote')">
          <view class="video-preview-grid-icon">
            <view v-for="cell in 9" :key="cell"></view>
          </view>
        </button>
        <button class="video-preview-action" aria-label="更多操作" @click="showMoreActions">
          <image src="/static/meeting-icons/more.png" mode="aspectFit" />
        </button>
      </view>
    </view>
    <view v-if="showMoreSheet" class="video-preview-more-layer" @click.stop="closeMoreActions">
      <view class="video-preview-more-sheet" @click.stop>
        <text class="video-preview-more-title">更多操作</text>
        <button class="video-preview-more-item" @click="selectMoreAction('forward')">转发</button>
        <button class="video-preview-more-item" @click="selectMoreAction('quote')">引用</button>
        <button class="video-preview-more-item" @click="selectMoreAction('save')">保存到相册</button>
        <button class="video-preview-more-item" @click="selectMoreAction('favorite')">收藏消息</button>
        <button class="video-preview-more-cancel" @click="closeMoreActions">取消</button>
      </view>
    </view>
  </view>
</template>

<script setup>
import { computed, ref } from 'vue'
import { onLoad, onUnload } from '@dcloudio/uni-app'

const videoURL = ref('')
const posterURL = ref('')
const previewMessage = ref(null)
const statusBarHeight = ref(getTopSafeAreaHeight())
const bottomSafeAreaHeight = ref(0)
const headerHeight = computed(() => statusBarHeight.value + 56)
const actionBarHeight = computed(() => bottomSafeAreaHeight.value + 54)
const showMoreSheet = ref(false)
let navigatingBack = false
let openerEventChannel = null

onLoad((options = {}) => {
  const systemInfo = uni.getSystemInfoSync()
  setNativePreviewBackground(systemInfo)
  statusBarHeight.value = getTopSafeAreaHeight(systemInfo)
  const screenHeight = Number(systemInfo?.screenHeight || 0)
  const safeAreaBottom = Number(systemInfo?.safeArea?.bottom || 0)
  bottomSafeAreaHeight.value = Math.max(
    Number(systemInfo?.safeAreaInsets?.bottom || 0),
    screenHeight > 0 && safeAreaBottom > 0 ? screenHeight - safeAreaBottom : 0,
  )
  const currentPage = getCurrentPages().slice(-1)[0]
  openerEventChannel = currentPage?.getOpenerEventChannel?.() || null
  openerEventChannel?.on?.('videoPreviewMessage', (data) => {
    previewMessage.value = data?.message || null
  })
  videoURL.value = decodeQueryValue(options.url)
  posterURL.value = decodeQueryValue(options.poster)
})

onUnload(() => {
  try { uni.createVideoContext('chat-video-preview-player').stop() } catch {}
})

function setNativePreviewBackground(systemInfo) {
  if (String(systemInfo?.platform || '').toLowerCase() !== 'ios') return
  // #ifdef APP-PLUS
  try {
    plus.webview.currentWebview()?.setStyle({ background: '#000000' })
  } catch (error) {
    console.warn('[Chat] failed to set video preview webview background:', error)
  }
  // #endif
}

function decodeQueryValue(value) {
  if (!value) return ''
  try { return decodeURIComponent(String(value)) } catch { return String(value) }
}

function getTopSafeAreaHeight(systemInfo = null) {
  try {
    const info = systemInfo || uni.getSystemInfoSync()
    const top = Math.max(
      Number(info?.statusBarHeight || 0),
      Number(info?.safeArea?.top || 0),
    )
    if (top > 0) return top
  } catch {}
  // #ifdef APP-PLUS
  return 24
  // #endif
  return 0
}

function handleVideoError(error) {
  console.warn('[Chat] video preview failed:', error, { url: videoURL.value })
  uni.showToast({ title: '视频播放失败', icon: 'none' })
}

function emitVideoAction(action, url = '') {
  if (!previewMessage.value || !openerEventChannel) {
    uni.showToast({ title: '消息信息不可用', icon: 'none' })
    return
  }
  openerEventChannel.emit('videoAction', { action, url: String(url || '') })
  if (action === 'quote') goBack()
}

function showMoreActions() {
  if (!previewMessage.value || !openerEventChannel) {
    uni.showToast({ title: '消息信息不可用', icon: 'none' })
    return
  }
  showMoreSheet.value = true
}

function closeMoreActions() {
  showMoreSheet.value = false
}

function selectMoreAction(action) {
  closeMoreActions()
  emitVideoAction(action)
}

function goBack() {
  if (navigatingBack) return
  navigatingBack = true
  try { uni.createVideoContext('chat-video-preview-player').stop() } catch {}
  const pages = getCurrentPages()
  if (pages.length <= 1) {
    leaveToConversationList()
    return
  }
  uni.navigateBack({
    delta: 1,
    success: () => { navigatingBack = false },
    fail: (error) => {
      console.warn('[Chat] video preview navigateBack failed:', error)
      navigatingBack = false
      leaveToConversationList()
    },
  })
}

function leaveToConversationList() {
  navigatingBack = false
  uni.switchTab({
    url: '/pages/conversation/list/index',
    fail: () => uni.reLaunch({ url: '/pages/conversation/list/index' }),
  })
}
</script>

<style scoped>
page,
.video-preview-page {
  width: 100%;
  height: 100%;
  overflow: hidden;
  background: #000;
}

.video-preview-page {
  position: fixed;
  inset: 0;
  min-height: 100vh;
  min-height: 100dvh;
  z-index: 1;
  background: #000;
}

.video-preview-player-shell {
  position: fixed;
  right: 0;
  bottom: 0;
  left: 0;
  background: #000;
}

.video-preview-player {
  width: 100%;
  height: 100%;
  background: #000;
}

.video-preview-header {
  position: fixed;
  top: 0;
  right: 0;
  left: 0;
  z-index: 10;
  box-sizing: border-box;
  background: #000;
}

.video-preview-header-content {
  width: 100%;
  height: 56px;
  padding: 0 16px;
  display: flex;
  align-items: center;
  box-sizing: border-box;
}

.video-preview-back {
  width: 44px;
  height: 44px;
  margin: 0;
  padding: 0;
  display: flex;
  align-items: center;
  justify-content: center;
  border: 0;
  border-radius: 22px;
  box-sizing: border-box;
  background: transparent;
}

.video-preview-back::after {
  border: 0;
}

.video-preview-back:active {
  background: rgba(255, 255, 255, .14);
}

.video-preview-back image {
  width: 24px;
  height: 24px;
  filter: brightness(0) invert(1);
}

.video-preview-title {
  margin-left: 8px;
  color: #fff;
  font-family: var(--linkx-font-sans);
  font-size: 16px;
  font-weight: 500;
  line-height: 22px;
  text-shadow: 0 1px 3px rgba(0, 0, 0, .5);
}

.video-preview-action-bar {
  position: fixed;
  right: 0;
  bottom: 0;
  left: 0;
  z-index: 10;
  box-sizing: border-box;
  background: #000;
}

.video-preview-action-bar-content {
  display: flex;
  align-items: flex-end;
  justify-content: flex-end;
  gap: 6px;
  height: 54px;
  padding: 0 10px 6px;
  box-sizing: border-box;
}

.video-preview-action {
  width: 34px;
  height: 34px;
  margin: 0;
  padding: 0;
  display: flex;
  align-items: center;
  justify-content: center;
  border: 0;
  border-radius: 17px;
  background: #303033;
}

.video-preview-action::after {
  border: 0;
}

.video-preview-action:active {
  background: rgba(95, 95, 98, .95);
}

.video-preview-action image {
  width: 17px;
  height: 17px;
  filter: brightness(0) invert(1);
}

.video-preview-download-icon {
  position: relative;
  width: 18px;
  height: 20px;
}

.video-preview-download-arrow {
  position: absolute;
  top: 1px;
  left: 7px;
  width: 4px;
  height: 12px;
  border-radius: 2px;
  background: #fff;
}

.video-preview-download-arrow::after {
  position: absolute;
  right: -5px;
  bottom: -1px;
  width: 9px;
  height: 9px;
  border-right: 3px solid #fff;
  border-bottom: 3px solid #fff;
  content: '';
  transform: rotate(45deg);
  transform-origin: center;
}

.video-preview-download-line {
  position: absolute;
  right: 1px;
  bottom: 1px;
  left: 1px;
  height: 2px;
  border-radius: 2px;
  background: #fff;
}

.video-preview-grid-icon {
  width: 18px;
  height: 18px;
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 2px;
}

.video-preview-grid-icon view {
  width: 100%;
  height: 100%;
  border-radius: 1px;
  background: #fff;
}

.video-preview-more-layer {
  position: fixed;
  inset: 0;
  z-index: 100;
  display: flex;
  align-items: flex-end;
  box-sizing: border-box;
  padding: 0 12px calc(12px + env(safe-area-inset-bottom));
  background: rgba(0, 0, 0, .42);
}

.video-preview-more-sheet {
  width: 100%;
  padding: 8px;
  border-radius: 16px;
  box-sizing: border-box;
  background: #252527;
}

.video-preview-more-title {
  display: block;
  padding: 12px 8px 10px;
  color: rgba(255, 255, 255, .58);
  font-family: var(--linkx-font-sans);
  font-size: 13px;
  text-align: center;
}

.video-preview-more-item,
.video-preview-more-cancel {
  width: 100%;
  height: 46px;
  margin: 0;
  padding: 0 12px;
  border: 0;
  border-radius: 10px;
  color: #fff;
  background: transparent;
  font-family: var(--linkx-font-sans);
  font-size: 16px;
  line-height: 46px;
  text-align: center;
}

.video-preview-more-item:active,
.video-preview-more-cancel:active {
  background: rgba(255, 255, 255, .12);
}

.video-preview-more-cancel {
  margin-top: 8px;
  color: #63a0ff;
  background: #303033;
}
</style>
