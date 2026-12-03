<template>
  <view
    class="browser-page"
    aria-label="LINKX 浏览器"
    :style="{ '--browser-status-bar-height': `${statusBarHeight}px` }"
  >
    <view class="browser-chrome">
      <button class="chrome-button" :aria-label="canGoBack ? '返回上一页' : '关闭浏览器'" @click="handleBrowserBack">
        <image class="chrome-icon" src="/static/icons/reference-chevron-left.png" mode="aspectFit" />
      </button>
      <view class="address-shell" :class="{ focused: addressFocused }">
        <view class="address-security" :class="{ insecure: isInsecure }"><view class="security-dot" /></view>
        <input
          v-model="address"
          class="address-input"
          placeholder="搜索或输入网址"
          confirm-type="go"
          @focus="handleAddressFocus"
          @blur="addressFocused = false"
          @confirm="openAddress(address)"
        />
        <button class="address-submit" :disabled="!address.trim()" aria-label="前往" @click="openAddress(address)">
          <image class="address-submit-icon" src="/static/icons/reference-chevron-right-white.png" mode="aspectFit" />
        </button>
      </view>
      <button class="chrome-button" :disabled="!currentUrl" aria-label="刷新网页" @click="reload">
        <image class="chrome-icon" src="/static/icons/rotate-cw.png" mode="aspectFit" />
      </button>
      <button class="chrome-button" :disabled="!currentUrl" aria-label="在外部浏览器打开" @click="openExternal">
        <image class="chrome-icon" src="/static/icons/external-link.png" mode="aspectFit" />
      </button>
    </view>

    <view v-if="!currentUrl" class="browser-start">
      <view class="start-orbit"><image src="/static/images/linkx-mark.png" mode="aspectFit" alt="LINKX" /></view>
      <text class="start-title">连接全球价值网络</text>
      <text class="start-desc">输入关键词进行搜索，或输入完整网址直接访问。</text>
      <view class="start-actions">
        <button @click="useSuggestion('LINKX')">搜索 LINKX</button>
        <button @click="useSuggestion('区块链资讯')">区块链资讯</button>
        <button @click="useSuggestion('人工智能')">人工智能</button>
      </view>
      <view v-if="recentItems.length" class="recent-card">
        <view class="recent-heading"><text>最近访问</text><text @click="clearRecents">清除</text></view>
        <view v-for="item in recentItems" :key="item.url" class="recent-item" @click="openAddress(item.url)">
          <view class="recent-icon">{{ item.domain.slice(0, 1).toUpperCase() }}</view>
          <view><text class="recent-domain">{{ item.domain }}</text><text class="recent-url">{{ item.url }}</text></view>
          <text class="recent-arrow">›</text>
        </view>
      </view>
    </view>

    <view v-else class="web-stage">
      <view v-if="loading" class="loading-line"><view /></view>
      <view v-if="loadError" class="browser-error">
        <view class="error-symbol">!</view>
        <text class="error-title">页面暂时无法打开</text>
        <text class="error-desc">可能是网络异常，或该网站不允许在应用内显示。</text>
        <view class="error-actions"><button @click="reload">重新加载</button><button @click="openExternal">外部打开</button></view>
      </view>
      <web-view
        v-else
        :key="webKey"
        class="browser-webview"
        :src="currentUrl"
        :webview-styles="webviewStyles"
        @load="onWebLoad"
        @error="onWebError"
      />
    </view>
  </view>
</template>

<script setup>
import { computed, nextTick, ref } from 'vue'
import { onBackPress, onLoad, onUnload } from '@dcloudio/uni-app'

const RECENT_KEY = 'LINKX_BROWSER_RECENTS'
const MAX_RECENTS = 8
const address = ref('')
const addressFocused = ref(false)
const currentUrl = ref('')
const loading = ref(false)
const loadError = ref(false)
const webKey = ref(0)
const historyItems = ref([])
const historyIndex = ref(-1)
const recentItems = ref([])
const systemInfo = uni.getSystemInfoSync()
const statusBarHeight = Math.max(
  0,
  Number(systemInfo?.statusBarHeight || systemInfo?.safeArea?.top || 0),
)
const webviewStyles = {
  top: `${statusBarHeight + 60}px`,
  bottom: '0px',
  width: '100%',
}

const canGoBack = computed(() => historyIndex.value > 0)
const canGoForward = computed(() => historyIndex.value >= 0 && historyIndex.value < historyItems.value.length - 1)
const isInsecure = computed(() => currentUrl.value.startsWith('http://'))
const domainText = computed(() => {
  if (!currentUrl.value) return '安全、直接地访问网络'
  try { return new URL(currentUrl.value).hostname || '网页' } catch { return '网页' }
})

onLoad((query) => {
  if (typeof document !== 'undefined') document.body.classList.add('linkx-browser-open')
  loadRecents()
  const value = decodeQuery(query?.query || query?.url || '')
  if (value) {
    address.value = value
    openAddress(value)
  }
})

onUnload(() => {
  if (typeof document !== 'undefined') document.body.classList.remove('linkx-browser-open')
})

onBackPress(() => {
  if (!canGoBack.value) return false
  goBack()
  return true
})

function decodeQuery(value) {
  try { return decodeURIComponent(String(value || '')) } catch { return String(value || '') }
}

function normalizeTarget(value) {
  const target = String(value || '').trim()
  if (!target) return ''
  if (/^https?:\/\//i.test(target)) return target
  if (/^(?:localhost|\d{1,3}(?:\.\d{1,3}){3})(?::\d+)?(?:\/.*)?$/i.test(target)) return `http://${target}`
  if (/^(?:[\w-]+\.)+[a-z]{2,}(?::\d+)?(?:\/.*)?$/i.test(target)) return `https://${target}`
  return `https://www.bing.com/search?q=${encodeURIComponent(target)}`
}

function openAddress(value, options = {}) {
  const target = normalizeTarget(value)
  if (!target) return
  address.value = target
  currentUrl.value = target
  loading.value = true
  loadError.value = false
  webKey.value += 1

  if (!options.fromHistory) {
    historyItems.value = historyItems.value.slice(0, historyIndex.value + 1)
    historyItems.value.push(target)
    historyIndex.value = historyItems.value.length - 1
  }
  remember(target)
}

function goBack() {
  if (!canGoBack.value) return
  historyIndex.value -= 1
  openAddress(historyItems.value[historyIndex.value], { fromHistory: true })
}

function handleBrowserBack() {
  if (canGoBack.value) {
    goBack()
    return
  }
  closeBrowser()
}

function goForward() {
  if (!canGoForward.value) return
  historyIndex.value += 1
  openAddress(historyItems.value[historyIndex.value], { fromHistory: true })
}

function goHome() {
  currentUrl.value = ''
  address.value = ''
  loading.value = false
  loadError.value = false
}

function reload() {
  if (!currentUrl.value) return
  loading.value = true
  loadError.value = false
  webKey.value += 1
}

function onWebLoad() { loading.value = false; loadError.value = false }
function onWebError() { loading.value = false; loadError.value = true }
function closeBrowser() { uni.navigateBack({ fail: () => uni.switchTab({ url: '/pages/discover/index/index' }) }) }
function handleAddressFocus(event) {
  addressFocused.value = true
  nextTick(() => event?.target?.select?.())
}
function useSuggestion(value) { address.value = value; openAddress(value) }

function openExternal() {
  if (!currentUrl.value) return
  // #ifdef H5
  window.open(currentUrl.value, '_blank', 'noopener,noreferrer')
  // #endif
  // #ifndef H5
  plus.runtime.openURL(currentUrl.value)
  // #endif
}

function loadRecents() {
  try {
    const stored = uni.getStorageSync(RECENT_KEY)
    recentItems.value = Array.isArray(stored) ? stored : []
  } catch { recentItems.value = [] }
}

function remember(url) {
  let domain = '网页'
  try { domain = new URL(url).hostname || '网页' } catch {}
  const next = [{ url, domain, visitedAt: Date.now() }, ...recentItems.value.filter((item) => item.url !== url)].slice(0, MAX_RECENTS)
  recentItems.value = next
  try { uni.setStorageSync(RECENT_KEY, next) } catch {}
}

function clearRecents() {
  recentItems.value = []
  try { uni.removeStorageSync(RECENT_KEY) } catch {}
  uni.showToast({ title: '浏览记录已清除', icon: 'none' })
}
</script>

<style scoped>
.browser-page { position: fixed; z-index: 10000; inset: 0; width: 100vw; max-width: none; height: 100vh; height: 100dvh; display: flex; flex-direction: column; overflow: hidden; color: var(--im-ink); background: linear-gradient(180deg,#ebf3ff 0,#f4f8fd 42%,#f7fafc 100%); animation:reference-browser-enter .2s ease-out both; }
:global(body.linkx-browser-open > iframe) { z-index: 10001 !important; }
.browser-chrome { flex: 0 0 auto; min-height: calc(60px + max(env(safe-area-inset-top),var(--browser-status-bar-height,0px))); padding: max(env(safe-area-inset-top),var(--browser-status-bar-height,0px)) 12px 0; display: flex; align-items: center; gap: 8px; border-bottom: 1px solid #f1f5f9; background: rgba(255,255,255,.92); box-shadow: none; backdrop-filter: blur(20px); box-sizing: border-box; }
.chrome-button,.address-submit { position: relative; width: 44px; height: 44px; min-width: 44px; min-height: 44px; flex: 0 0 44px; margin: 0; padding: 0; display: flex; align-items: center; justify-content: center; border: 1px solid #e2e8f0; border-radius: 14px; color: var(--im-primary); background: #fff; box-shadow: 0 1px 2px rgba(15,23,42,.04); font-size: 0; line-height: 1; box-sizing: border-box; transition: transform .15s ease,background-color .15s ease,border-color .15s ease; }
.chrome-button::after,.address-submit::after { border: 0; }
.chrome-button:active,.address-submit:active { transform: scale(.94); border-color: rgba(21,88,255,.20); background: #eaf1ff; }
.chrome-button[disabled] { border-color: rgba(36,83,158,.05); color: #aab5c5; background: #f1f4f8; box-shadow: none; opacity: 1; }
.chrome-button[disabled] .chrome-icon { opacity: .36; }
.chrome-icon { width: 21px; height: 21px; display: block; margin: 0; }
.address-shell { flex: 1; min-width: 0; height: 44px; display: flex; align-items: center; padding: 0 3px 0 12px; overflow: hidden; border: 1px solid #e2e8f0; border-radius: 14px; background:#f8fafc; box-shadow:none; box-sizing:border-box; transition:border-color .15s ease,box-shadow .15s ease,background-color .15s ease; }
.address-shell.focused { border-color:#60a5fa; background:#fff; box-shadow:0 0 0 3px rgba(59,130,246,.12); }
.address-security { width: 18px; height: 18px; flex: 0 0 18px; display: flex; align-items: center; justify-content: center; border-radius: 6px; background: #e9f0ff; }
.security-dot { width: 6px; height: 6px; border-radius: 50%; background: #2f7bff; }
.address-security.insecure { background: #fff0db; }.address-security.insecure .security-dot { background: #c6872b; }
.address-input { flex: 1; min-width: 0; height: 40px; margin-left: 8px; padding: 0; border: 0 !important; color: var(--im-ink); background: transparent !important; box-shadow: none !important; font-size: 14px; line-height: 40px; }
.address-submit { width: 34px; height: 34px; min-width: 34px; min-height: 34px; flex-basis: 34px; border: 0; border-radius: 10px; color: #fff; background: var(--im-primary); box-shadow: none; }
.address-submit[disabled] { color: #a7b2c2; background: #edf1f6; opacity: 1; }
.address-submit-icon { width: 18px; height: 18px; display: block; filter: brightness(0) invert(1); }
.address-submit[disabled] .address-submit-icon { filter: none; opacity: .46; }
.browser-start { flex: 1; width:100%; max-width:520px; min-height:0; margin:0 auto; padding:50rpx 24rpx 32rpx; overflow-y:auto; display:flex; align-items:center; flex-direction:column; box-sizing:border-box; }
.start-orbit { width: 150rpx; height: 150rpx; display: flex; align-items: center; justify-content: center; border: 1rpx solid rgba(21,88,255,.18); border-radius: 50%; box-shadow: 0 0 0 22rpx rgba(21,88,255,.035); }
.start-orbit image { width: 92rpx; height: 92rpx; mix-blend-mode: multiply; }
.start-title { margin-top: 38rpx; color: var(--im-ink); font-size: 34rpx; font-weight: 550; }
.start-desc { max-width: 560rpx; margin-top: 12rpx; color: var(--im-muted); font-size: 23rpx; line-height: 1.6; text-align: center; }
.start-actions { width: 100%; display: flex; gap: 12rpx; margin-top: 34rpx; }
.start-actions button { flex: 1; min-width: 0; min-height: 44px; margin: 0; padding: 0 10rpx; border: 1rpx solid rgba(21,88,255,.10); border-radius: 18rpx; color: var(--im-primary); background: rgba(255,255,255,.78); font-size: 21rpx; line-height: 44px; }
.recent-card { width:100%; margin-top:38rpx; overflow:hidden; border:1px solid rgba(255,255,255,.9); border-radius:24px; background:#fff; box-shadow:0 1px 3px rgba(15,23,42,.06); }
.recent-heading { display: flex; align-items: center; justify-content: space-between; padding: 22rpx 24rpx 14rpx; color: var(--im-ink); font-size: 24rpx; font-weight: 550; }.recent-heading text:last-child { min-height: 44px; display: flex; align-items: center; color: var(--im-primary); font-size: 21rpx; font-weight: 500; }
.recent-item { min-height: 98rpx; padding: 14rpx 22rpx; display: flex; align-items: center; border-top: 1rpx solid var(--im-line); }
.recent-icon { width: 58rpx; height: 58rpx; flex: 0 0 58rpx; display: flex; align-items: center; justify-content: center; border-radius: 18rpx; color: #fff; background: linear-gradient(145deg,#4d86ff,#1558ff); font-size: 24rpx; font-weight: 550; }
.recent-item > view:nth-child(2) { flex: 1; min-width: 0; margin-left: 16rpx; }.recent-domain,.recent-url { display: block; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }.recent-domain { color: var(--im-ink); font-size: 24rpx; font-weight: 500; }.recent-url { margin-top: 3rpx; color: var(--im-muted); font-size: 18rpx; }.recent-arrow { color: var(--im-muted-soft); font-size: 34rpx; }
.web-stage { position: relative; flex: 1; min-height: 0; overflow: hidden; border-top: 1rpx solid rgba(36,83,158,.06); background: #fff; }
.browser-webview { width: 100%; height: 100%; }
.browser-webview :deep(iframe) { width: 100% !important; height: 100% !important; border: 0 !important; }
.loading-line { position: absolute; z-index: 3; top: 0; left: 0; right: 0; height: 4rpx; overflow: hidden; background: #e5edfa; }.loading-line view { width: 45%; height: 100%; background: linear-gradient(90deg,#1558ff,#69baff); animation: browser-loading 1.15s ease-in-out infinite; }
.browser-error { position: absolute; inset: 0; z-index: 2; display: flex; align-items: center; justify-content: center; flex-direction: column; padding: 40rpx; background: linear-gradient(160deg,#f9fcff,#edf5ff); text-align: center; }
.error-symbol { width: 86rpx; height: 86rpx; display: flex; align-items: center; justify-content: center; border-radius: 28rpx; color: var(--im-primary); background: var(--im-primary-soft); font-size: 42rpx; font-weight: 550; }
.error-title { margin-top: 26rpx; color: var(--im-ink); font-size: 30rpx; font-weight: 550; }.error-desc { max-width: 520rpx; margin-top: 10rpx; color: var(--im-muted); font-size: 23rpx; line-height: 1.6; }.error-actions { display: flex; gap: 16rpx; margin-top: 30rpx; }.error-actions button { min-width: 120px; min-height: 44px; margin: 0; border: 0; border-radius: 20rpx; color: #fff; background: var(--im-primary); font-size: 24rpx; line-height: 44px; }.error-actions button:last-child { color: var(--im-primary); background: var(--im-primary-soft); }
@keyframes browser-loading { 0% { transform: translateX(-100%); } 100% { transform: translateX(300%); } }
@keyframes reference-browser-enter { from { opacity:.65; transform:translateX(12px); } to { opacity:1; transform:translateX(0); } }
@media (orientation: landscape) and (max-height: 500px) { .browser-chrome { min-height: calc(60px + max(env(safe-area-inset-top),var(--browser-status-bar-height,0px))); padding-top: max(env(safe-area-inset-top),var(--browser-status-bar-height,0px)); }.chrome-button { width: 38px; height: 38px; min-width: 38px; min-height: 38px; flex-basis: 38px; }.address-shell { height: 38px; }.address-input { height: 36px; line-height: 36px; }.address-submit { width: 32px; height: 32px; min-width: 32px; min-height: 32px; flex-basis: 32px; }.browser-start { padding-top: 24px; }.start-orbit { width: 78px; height: 78px; }.start-orbit image { width: 48px; height: 48px; }.start-title { margin-top: 16px; font-size: 22px; }.start-desc { margin-top: 6px; font-size: 13px; }.start-actions { max-width: 560px; margin-top: 14px; } }
</style>
