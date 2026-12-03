<template>
  <view class="discover-page">
    <NavBar title="发现" :showBack="false" variant="primary" align="start" />

    <scroll-view v-if="discoverEnabled" class="discover-scroll" scroll-y>
      <view class="discover-content">
        <view v-if="browserEnabled" class="discover-browser-search">
          <view class="browser-entry is-header">
            <image class="browser-search-icon" src="/static/icons/reference-globe.png" mode="aspectFit" aria-hidden="true" />
            <input
              v-model="browserQuery"
              class="browser-input"
              placeholder="输入网址或搜索 DApp"
              confirm-type="search"
              @confirm="openBrowser"
            />
            <button class="browser-go" :disabled="!browserQuery.trim()" aria-label="开始浏览" @click="openBrowser">前往</button>
          </view>
        </view>
        <view v-if="appsEnabled" class="reference-app-hint">
          <text>由 LINKX 运营配置，点击后在内置浏览器打开</text>
          <text v-if="!appsLoading">{{ discoverApps.length }} 个 ↗</text>
        </view>

        <view v-if="appsEnabled" class="reference-app-section">
          <view v-if="appsLoading" class="reference-app-list app-skeleton-grid" aria-label="应用加载中">
            <view v-for="index in 2" :key="index" class="reference-app-item app-skeleton-item">
              <view class="quick-icon skeleton-block" />
              <view class="skeleton-line" />
            </view>
          </view>
          <view v-else-if="appsError" class="app-state-card">
            <view class="app-state-symbol">!</view>
            <view class="app-state-copy"><text>应用暂时未能加载</text><text>{{ appsError }}</text></view>
            <button class="app-retry-button" @click="loadApps">重试</button>
          </view>
          <view v-else-if="!discoverApps.length" class="app-state-card is-empty">
            <view class="app-state-symbol">＋</view>
            <view class="app-state-copy"><text>暂无应用</text><text>运营后台启用应用后会显示在这里</text></view>
          </view>
          <view v-else class="reference-app-list">
            <view v-for="app in discoverApps" :key="app.id" class="reference-app-item" role="button" :aria-label="`打开${app.name}`" @click="openApp(app)">
              <view class="quick-icon app-image-shell">
                <text class="quick-icon-fallback">{{ app.name.slice(0, 1) }}</text>
                <image
                  v-if="appImageUrl(app) && !failedIcons[appImageFailureKey(app)]"
                  class="quick-icon-image"
                  :class="{ 'uses-promotion-image': appUsesPromotionImage(app) }"
                  :src="appImageUrl(app)"
                  :mode="appUsesPromotionImage(app) ? 'aspectFill' : 'aspectFit'"
                  :alt="`${app.name}图标`"
                  @error="markIconFailed(app)"
                />
              </view>
              <view class="quick-copy">
                <text class="quick-name">{{ app.name }}</text>
                <text class="quick-desc">{{ app.description }}</text>
              </view>
              <image class="quick-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" aria-hidden="true" />
            </view>
          </view>
        </view>

        <view v-if="adsEnabled || newsEnabled" class="reference-section news-section">
          <view class="reference-section-heading">
            <view><text class="section-title">最新资讯</text><text class="section-subtitle">区块链动态、运营推荐与产品进展</text></view>
            <text v-if="!contentLoading" class="news-count">{{ displayedNewsCount }} 项</text>
          </view>
          <view class="news-list" :aria-busy="contentLoading">
            <view v-if="contentLoading" class="news-item news-skeleton-item" aria-label="资讯加载中">
              <view class="news-thumbnail skeleton-block" />
              <view class="news-copy"><view class="skeleton-line" /><view class="skeleton-line is-short" /></view>
            </view>
            <view v-for="ad in discoverAds" v-show="adsEnabled" :key="`ad-${ad.id}`" class="news-item" role="button" :aria-label="`${ad.title}${ad.target_url ? '，点击查看' : ''}`" @click="openAd(ad)">
              <view class="news-thumbnail promotion-thumbnail">
                <text>{{ String(ad.badge || ad.title || '荐').slice(0, 2) }}</text>
                <image v-if="ad.image_url && !failedAdImages[ad.id]" :src="ad.image_url" mode="aspectFill" @error="markAdImageFailed(ad.id)" />
              </view>
              <view class="news-copy">
                <text class="news-category">{{ ad.badge || '运营推荐' }}</text>
                <text class="news-title">{{ ad.title }}</text>
                <view v-if="ad.subtitle" class="news-meta"><text>{{ ad.subtitle }}</text></view>
              </view>
            </view>
            <view v-for="news in discoverNews" v-show="newsEnabled" :key="`news-${news.id}`" class="news-item" role="button" :aria-label="`${news.title}，来自${news.source}`" @click="openNews(news)">
              <view class="news-thumbnail blockchain-thumbnail">
                <text>{{ String(news.source || '链讯').slice(0, 2) }}</text>
                <image v-if="news.image_url && !failedNewsImages[newsImageFailureKey(news)]" :src="news.image_url" mode="aspectFill" @error="markNewsImageFailed(news)" />
              </view>
              <view class="news-copy">
                <text class="news-category">{{ news.source || '区块链资讯' }}</text>
                <text class="news-title">{{ news.title }}</text>
                <view class="news-meta"><text>{{ formatNewsTime(news.published_at) }}</text><text>·</text><text>查看原文</text></view>
              </view>
            </view>
            <view v-for="article in fallbackArticles" v-show="newsEnabled && fallbackEnabled" :key="article.id" class="news-item" @click="openArticle(article.id)">
              <view class="news-thumbnail" :class="`tone-${article.tone}`">
                <text>{{ article.category.slice(0, 2) }}</text>
              </view>
              <view class="news-copy">
                <text class="news-category">{{ article.category }}</text>
                <text class="news-title">{{ article.title }}</text>
                <view class="news-meta"><text>{{ article.date }}</text><text>·</text><text>{{ article.readTime }}</text></view>
              </view>
            </view>
          </view>
        </view>

        <view class="safety-note">
          <view class="safety-icon">!</view>
          <view><text class="safety-title">安全提示</text><text class="safety-text">请勿向任何人提供验证码、登录密码或其他账户验证信息。</text></view>
        </view>
      </view>
    </scroll-view>
    <view v-else class="discover-disabled">
      <view class="disabled-mark">LX</view>
      <text class="disabled-title">发现页暂未开放</text>
      <text class="disabled-copy">运营内容调整中，请稍后再来看看。</text>
    </view>
  </view>
</template>

<script setup>
import { computed, ref } from 'vue'
import { onShow } from '@dcloudio/uni-app'
import { getDiscoverAds, getDiscoverApps, getDiscoverNews } from '../../../api/discover.js'
import { discoverArticles } from '../../../config/discover.js'
import { loadAppConfig } from '../../../api/config.js'
import { getAppConfig } from '../../../utils/storage.js'
import NavBar from '../../../components/NavBar/index.vue'

const browserQuery = ref('')
const discoverApps = ref([])
const discoverAds = ref([])
const discoverNews = ref([])
const appsLoading = ref(false)
const adsLoading = ref(false)
const newsLoading = ref(false)
const appsError = ref('')
const failedIcons = ref({})
const failedAdImages = ref({})
const failedNewsImages = ref({})
const contentLoading = computed(() => adsLoading.value || newsLoading.value)
const runtimeSettings = ref(getAppConfig())
const flag = (key, fallback = true) => computed(() => String(runtimeSettings.value?.[key] ?? (fallback ? '1' : '0')) === '1')
const discoverEnabled = flag('discover_enabled')
const browserEnabled = flag('discover_browser_enabled')
const appsEnabled = flag('discover_apps_enabled')
const adsEnabled = flag('discover_ads_enabled')
const newsEnabled = flag('discover_news_enabled')
const fallbackEnabled = flag('discover_fallback_enabled')
const fallbackArticles = computed(() => discoverNews.value.length ? [] : discoverArticles)
const displayedNewsCount = computed(() => (
  (adsEnabled.value ? discoverAds.value.length : 0)
  + (newsEnabled.value ? discoverNews.value.length + (fallbackEnabled.value ? fallbackArticles.value.length : 0) : 0)
))

onShow(async () => {
  try { runtimeSettings.value = await loadAppConfig() } catch { runtimeSettings.value = getAppConfig() }
  if (!discoverEnabled.value) return
  if (adsEnabled.value) loadAds(); else discoverAds.value = []
  if (newsEnabled.value) loadNews(); else discoverNews.value = []
  if (appsEnabled.value) loadApps(); else discoverApps.value = []
})

async function loadNews() {
  if (newsLoading.value) return
  newsLoading.value = true
  try {
    discoverNews.value = await getDiscoverNews({ silent: true })
    failedNewsImages.value = {}
  } catch {
    // 首次采集尚未完成或接口暂时不可用时，继续展示内置资讯。
    discoverNews.value = []
  } finally {
    newsLoading.value = false
  }
}

async function loadAds() {
  if (adsLoading.value) return
  adsLoading.value = true
  try {
    discoverAds.value = await getDiscoverAds({ silent: true })
    failedAdImages.value = {}
  } catch {
    // 广告是可选运营内容，失败或全部停用时不占用发现页空间。
    discoverAds.value = []
  } finally {
    adsLoading.value = false
  }
}

async function loadApps() {
  if (appsLoading.value) return
  appsLoading.value = true
  appsError.value = ''
  try {
    discoverApps.value = await getDiscoverApps({ silent: true })
    failedIcons.value = {}
  } catch (error) {
    appsError.value = '请检查网络后重试'
  } finally {
    appsLoading.value = false
  }
}

function openBrowser() {
  const query = browserQuery.value.trim()
  if (!query) return
  uni.navigateTo({ url: `/pages/discover/browser/index?query=${encodeURIComponent(query)}` })
}

function openArticle(id) {
  uni.navigateTo({ url: `/pages/discover/article/index?id=${encodeURIComponent(id)}` })
}

function openAd(ad) {
  const target = String(ad?.target_url || '').trim()
  if (!target) return
  const article = target.match(/^linkx:\/\/article\/([A-Za-z0-9_-]{1,100})$/)
  if (article) {
    openArticle(article[1])
    return
  }
  if (!/^https?:\/\//i.test(target)) {
    uni.showToast({ title: '广告地址无效', icon: 'none' })
    return
  }
  uni.navigateTo({ url: `/pages/discover/browser/index?url=${encodeURIComponent(target)}` })
}

function openNews(news) {
  const target = String(news?.target_url || '').trim()
  if (!/^https:\/\//i.test(target)) {
    uni.showToast({ title: '资讯地址无效', icon: 'none' })
    return
  }
  uni.navigateTo({ url: `/pages/discover/browser/index?url=${encodeURIComponent(target)}` })
}

function formatNewsTime(value) {
  const raw = String(value || '').trim()
  if (!raw) return '最新'
  const parsed = new Date(raw.replace(' ', 'T'))
  if (Number.isNaN(parsed.getTime())) return raw.slice(0, 10)
  const now = new Date()
  if (parsed.toDateString() === now.toDateString()) {
    return `${String(parsed.getHours()).padStart(2, '0')}:${String(parsed.getMinutes()).padStart(2, '0')}`
  }
  return `${parsed.getMonth() + 1}月${parsed.getDate()}日`
}

function openApp(app) {
  const target = String(app?.target_url || '').trim()
  if (!/^https?:\/\//i.test(target)) {
    uni.showToast({ title: '应用地址无效', icon: 'none' })
    return
  }
  uni.navigateTo({ url: `/pages/discover/browser/index?url=${encodeURIComponent(target)}` })
}

function normalizedTarget(value) {
  return String(value || '').trim().replace(/\/+$/, '')
}

function promotionForApp(app) {
  if (String(app?.name || '').trim() !== '药草小院') return null
  const target = normalizedTarget(app?.target_url)
  return discoverAds.value.find((ad) => (
    ad?.image_url
    && target
    && normalizedTarget(ad.target_url) === target
  )) || discoverAds.value.find((ad) => (
    ad?.image_url
    && `${ad.badge || ''} ${ad.title || ''} ${ad.subtitle || ''}`.includes('药草小院')
  )) || null
}

function appUsesPromotionImage(app) {
  return Boolean(promotionForApp(app))
}

function appImageUrl(app) {
  return String(promotionForApp(app)?.image_url || app?.icon_url || '').trim()
}

function appImageFailureKey(app) {
  return `${app?.id || ''}:${appImageUrl(app)}`
}

function markIconFailed(app) {
  const key = appImageFailureKey(app)
  failedIcons.value = { ...failedIcons.value, [key]: true }
}

function markAdImageFailed(id) {
  failedAdImages.value = { ...failedAdImages.value, [id]: true }
}

function newsImageFailureKey(news) {
  return `${news?.id || ''}:${news?.image_url || ''}`
}

function markNewsImageFailed(news) {
  const key = newsImageFailureKey(news)
  failedNewsImages.value = { ...failedNewsImages.value, [key]: true }
}
</script>

<style scoped>
.discover-disabled { flex: 1; display: flex; flex-direction: column; align-items: center; justify-content: center; padding: 80rpx; text-align: center; background: #f5f8fc; }
.disabled-mark { width: 112rpx; height: 112rpx; border-radius: 34rpx; display: flex; align-items: center; justify-content: center; color: #fff; font-family: var(--linkx-font-display); font-weight: 500; background: linear-gradient(145deg, #173e75, #2879d9); box-shadow: 0 24rpx 50rpx rgba(31, 100, 182, .2); }
.disabled-title { margin-top: 34rpx; color: #15263d; font-size: 34rpx; font-weight: 600; }
.disabled-copy { margin-top: 14rpx; color: #738198; font-size: 26rpx; line-height: 1.7; }
.discover-page { display: flex; flex-direction: column; height: 100vh; height: 100dvh; overflow: hidden; background: var(--im-bg); }
.discover-scroll { flex: 1; min-height: 0; }
.discover-content { padding: 26rpx 24rpx calc(104px + env(safe-area-inset-bottom)); }
.discover-heading { display: flex; align-items: flex-end; justify-content: space-between; margin-bottom: 24rpx; }
.heading-kicker, .heading-title, .heading-description, .section-title, .section-subtitle { display: block; }
.heading-kicker { color: var(--im-primary); font-size: 18rpx; font-weight: 600; letter-spacing: .18em; }
.heading-title { margin-top: 7rpx; color: var(--im-ink); font-size: 48rpx; font-weight: 550; letter-spacing: -.03em; }
.heading-description { margin-top: 7rpx; color: var(--im-muted); font-size: 23rpx; }
.heading-status { display: flex; align-items: center; gap: 8rpx; padding: 8rpx 13rpx; border: 1rpx solid rgba(27,122,90,.1); border-radius: 999rpx; color: var(--im-primary); background: var(--im-primary-soft); font-size: 20rpx; }
.status-dot { width: 10rpx; height: 10rpx; border-radius: 50%; background: #2ba574; box-shadow: 0 0 0 5rpx rgba(43,165,116,.12); }
.feature-card { position: relative; min-height: 330rpx; padding: 34rpx; overflow: hidden; border-radius: 42rpx; color: #fff; background: linear-gradient(145deg,#102f24 0%,#176b50 58%,#238664 100%); box-shadow: 0 24rpx 64rpx rgba(18,77,57,.2); }
.feature-copy { position: relative; z-index: 3; width: 72%; }
.feature-tag { display: inline-flex; padding: 7rpx 14rpx; border: 1rpx solid rgba(255,255,255,.18); border-radius: 999rpx; color: #c8f4e4; background: rgba(255,255,255,.09); font-size: 20rpx; font-weight: 500; }
.feature-title { display: block; margin-top: 22rpx; font-size: 38rpx; font-weight: 550; line-height: 1.25; }
.feature-summary { display: block; margin-top: 12rpx; color: rgba(255,255,255,.68); font-size: 23rpx; line-height: 1.55; }
.feature-action { display: flex; align-items: center; gap: 12rpx; margin-top: 24rpx; color: #fff; font-size: 24rpx; font-weight: 500; }
.feature-arrow { font-size: 31rpx; }
.feature-mark { position: absolute; right: -10rpx; bottom: -16rpx; width: 210rpx; height: 210rpx; display: flex; align-items: center; justify-content: center; }
.mark-core { width: 80rpx; height: 80rpx; border-radius: 28rpx; background: linear-gradient(145deg,#84d5b7,#d4f6e9); transform: rotate(45deg); box-shadow: 0 18rpx 50rpx rgba(0,0,0,.14); }
.mark-ring { position: absolute; width: 160rpx; height: 160rpx; border: 1rpx solid rgba(255,255,255,.22); border-radius: 50%; box-shadow: 0 0 0 28rpx rgba(255,255,255,.035); }
.feature-orbit { position: absolute; border: 1rpx solid rgba(255,255,255,.08); border-radius: 50%; }
.orbit-one { right: -120rpx; top: -140rpx; width: 410rpx; height: 410rpx; }
.orbit-two { right: -15rpx; bottom: -190rpx; width: 360rpx; height: 360rpx; }
.section-block { margin-top: 36rpx; }
.section-heading { margin: 0 4rpx 17rpx; }
.row-heading { display: flex; align-items: flex-end; justify-content: space-between; }
.section-title { color: var(--im-ink); font-size: 31rpx; font-weight: 550; }
.section-subtitle { margin-top: 5rpx; color: var(--im-muted); font-size: 22rpx; }
.quick-grid { display: grid; grid-template-columns: repeat(auto-fit,minmax(280rpx,1fr)); gap: 14rpx; padding: 0; border: 0; border-radius: 0; background: transparent; box-shadow: none; }
.quick-item { min-width: 0; min-height: 116rpx; display: flex; align-items: center; padding: 16rpx 18rpx; border: 1rpx solid rgba(36,83,158,.10); border-radius: 26rpx; background: rgba(255,255,255,.90); box-shadow: 0 12rpx 34rpx rgba(30,71,139,.065); box-sizing: border-box; transition: transform .14s ease, border-color .14s ease, background .14s ease; }
.quick-item:active { transform: scale(.985); border-color: rgba(21,88,255,.22); background: #f3f7ff; }
.quick-icon, .service-icon { display: flex; align-items: center; justify-content: center; color: var(--im-primary); background: var(--im-primary-soft); }
.quick-icon { width: 78rpx; height: 78rpx; border-radius: 26rpx; }
.quick-copy { flex: 1; min-width: 0; margin-left: 16rpx; }
.quick-name { display: block; max-width: 100%; overflow: hidden; color: var(--im-ink); font-size: 25rpx; font-weight: 550; text-overflow: ellipsis; white-space: nowrap; }
.quick-desc { display: block; max-width: 100%; margin-top: 5rpx; overflow: hidden; color: var(--im-muted); font-size: 19rpx; text-overflow: ellipsis; white-space: nowrap; }
.quick-arrow { width: 32rpx; height: 32rpx; flex: 0 0 32rpx; margin-left: 10rpx; opacity: .38; }
.app-count { color: var(--im-primary); font-size: 21rpx; }
.app-image-shell { position: relative; overflow: hidden; }
.quick-icon-fallback { color: var(--im-primary); font-size: 29rpx; font-weight: 600; }
.quick-icon-image { position: absolute; inset: 0; width: 100%; height: 100%; border-radius: inherit; background: transparent; }
.app-state-card { min-height: 116rpx; display: flex; align-items: center; gap: 18rpx; padding: 20rpx; border: 1rpx solid rgba(16,35,27,.055); border-radius: 30rpx; background: rgba(255,255,255,.96); box-shadow: var(--im-shadow-soft); }
.app-state-symbol { flex: 0 0 auto; width: 58rpx; height: 58rpx; display: flex; align-items: center; justify-content: center; border-radius: 20rpx; color: var(--im-primary); background: var(--im-primary-soft); font-size: 27rpx; font-weight: 600; }
.app-state-copy { flex: 1; min-width: 0; }
.app-state-copy text { display: block; color: var(--im-ink); font-size: 24rpx; font-weight: 550; }
.app-state-copy text + text { margin-top: 5rpx; color: var(--im-muted); font-size: 20rpx; font-weight: 400; }
.app-retry-button { flex: 0 0 auto; min-width: 96rpx; min-height: 44px; margin: 0; padding: 0 20rpx; border: 0; border-radius: 18rpx; color: #fff; background: var(--im-primary); font-size: 22rpx; line-height: 44px; }
.app-retry-button::after { border: 0; }
.app-skeleton-item { pointer-events: none; }
.skeleton-block,.skeleton-line { overflow: hidden; background: linear-gradient(90deg,#edf2f8 25%,#f8fbff 50%,#edf2f8 75%); background-size: 200% 100%; animation: app-skeleton 1.3s ease-in-out infinite; }
.skeleton-line { width: 70%; height: 18rpx; margin-top: 14rpx; border-radius: 999rpx; }
@keyframes app-skeleton { from { background-position: 200% 0; } to { background-position: -200% 0; } }
.service-list { overflow: hidden; border: 1rpx solid rgba(16,35,27,.055); border-radius: 34rpx; background: rgba(255,255,255,.96); box-shadow: var(--im-shadow-soft); }
.service-item { display: flex; align-items: center; min-height: 112rpx; padding: 16rpx 20rpx; border-bottom: 1rpx solid var(--im-line); }
.service-item:last-child { border-bottom: 0; }
.service-item:active { background: #eef6f2; }
.service-icon { flex: 0 0 auto; width: 70rpx; height: 70rpx; border-radius: 24rpx; }
.service-copy { flex: 1; min-width: 0; margin-left: 18rpx; }
.service-name-row { display: flex; align-items: center; gap: 10rpx; }
.service-name { color: var(--im-ink); font-size: 27rpx; font-weight: 550; }
.service-desc { display: block; margin-top: 5rpx; overflow: hidden; color: var(--im-muted); font-size: 21rpx; text-overflow: ellipsis; white-space: nowrap; }
.soon-tag { padding: 3rpx 9rpx; border-radius: 999rpx; color: #9a681c; background: #fff3db; font-size: 17rpx; }
.service-arrow { margin-left: 12rpx; color: var(--im-muted-2); font-size: 38rpx; }
.news-count { color: var(--im-primary); font-size: 21rpx; }
.news-list { overflow: hidden; border: 1rpx solid rgba(16,35,27,.055); border-radius: 34rpx; background: rgba(255,255,255,.96); box-shadow: var(--im-shadow-soft); }
.news-item { display: flex; min-height: 148rpx; padding: 18rpx; border-bottom: 1rpx solid var(--im-line); }
.news-item:last-child { border-bottom: 0; }
.news-item:active { background: #f3f7f4; }
.news-thumbnail { flex: 0 0 auto; width: 106rpx; height: 106rpx; display: flex; align-items: center; justify-content: center; border-radius: 26rpx; color: rgba(255,255,255,.92); font-size: 22rpx; font-weight: 600; letter-spacing: .08em; }
.tone-forest { background: linear-gradient(145deg,#1b7a5a,#0f3b2c); }
.tone-amber { background: linear-gradient(145deg,#d39a3d,#8d5e17); }
.tone-blue { background: linear-gradient(145deg,#4e7f91,#28505e); }
.news-copy { flex: 1; min-width: 0; margin-left: 18rpx; }
.news-category { color: var(--im-primary); font-size: 19rpx; font-weight: 550; }
.news-title { display: -webkit-box; margin-top: 5rpx; overflow: hidden; color: var(--im-ink); font-size: 27rpx; font-weight: 550; line-height: 1.35; -webkit-box-orient: vertical; -webkit-line-clamp: 2; }
.news-meta { display: flex; gap: 8rpx; margin-top: 9rpx; color: var(--im-muted); font-size: 19rpx; }
.safety-note { display: flex; align-items: center; gap: 16rpx; margin-top: 26rpx; padding: 20rpx; border: 1rpx solid #f1dfbd; border-radius: 26rpx; background: #fff8e9; }
.safety-icon { flex: 0 0 auto; width: 42rpx; height: 42rpx; display: flex; align-items: center; justify-content: center; border-radius: 50%; color: #fff; background: #b77a20; font-size: 24rpx; font-weight: 600; }
.safety-title,.safety-text { display: block; }
.safety-title { color: #76501a; font-size: 23rpx; font-weight: 550; }
.safety-text { margin-top: 3rpx; color: #987444; font-size: 20rpx; }
@media (max-width: 340px) {
  .discover-content { padding-right: 18rpx; padding-left: 18rpx; }
  .feature-copy { width: 78%; }
  .quick-desc { display: none; }
  .quick-grid { padding-right: 4rpx; padding-left: 4rpx; }
}
@media (orientation: landscape) and (max-height: 500px) {
  .discover-content { padding: 8px 18px calc(64px + env(safe-area-inset-bottom)); }
  .discover-heading { align-items: center; margin-bottom: 8px; }
  .heading-kicker { font-size: 10px; }
  .heading-title { margin-top: 1px; font-size: 23px; }
  .heading-status { padding: 3px 8px; font-size: 10px; }
  .status-dot { width: 5px; height: 5px; box-shadow: 0 0 0 3px rgba(43,165,116,.12); }
  .feature-card { min-height: 150px; padding: 16px 20px; border-radius: 24px; }
  .feature-copy { width: 78%; }
  .feature-tag { padding: 3px 8px; font-size: 10px; }
  .feature-title { margin-top: 8px; font-size: 25px; line-height: 1.16; }
  .feature-summary { max-width: 92%; margin-top: 5px; overflow: hidden; font-size: 11px; line-height: 1.35; text-overflow: ellipsis; white-space: nowrap; }
  .feature-action { margin-top: 8px; font-size: 11px; }
  .feature-arrow { font-size: 15px; }
  .feature-mark { right: 8px; bottom: -4px; width: 116px; height: 116px; }
  .mark-core { width: 42px; height: 42px; border-radius: 14px; }
  .mark-ring { width: 92px; height: 92px; box-shadow: 0 0 0 15px rgba(255,255,255,.035); }
  .section-block { margin-top: 18px; }
}

</style>

<style scoped>
/* LINKX blue/white discovery surface. */
.discover-page {
  background:
    radial-gradient(circle at -10% 8%, rgba(80, 114, 255, .17), transparent 30%),
    radial-gradient(circle at 108% 34%, rgba(82, 165, 255, .13), transparent 28%),
    linear-gradient(160deg, #f9fcff 0%, #eef6ff 50%, #e7f1ff 100%) !important;
}

.discover-heading {
  border-bottom: 0;
  padding-bottom: 4rpx;
}

.browser-entry {
  display: flex;
  align-items: center;
  min-height: 52px;
  padding: 0 8rpx 0 24rpx;
  border: 1rpx solid rgba(36, 83, 158, .10);
  border-radius: 999rpx;
  background: rgba(255, 255, 255, .86);
  box-shadow: 0 16rpx 42rpx rgba(30, 71, 139, .09);
  backdrop-filter: blur(20rpx);
}
.browser-search-icon {
  width: 32rpx;
  height: 32rpx;
  flex: 0 0 32rpx;
  display: block;
  opacity: .72;
}
.browser-input {
  flex: 1;
  min-width: 0;
  height: 50px;
  margin-left: 20rpx;
  border: 0 !important;
  background: transparent !important;
  box-shadow: none !important;
  color: var(--linkx-ink);
  font-size: 27rpx;
}
.browser-go {
  min-width: 64px;
  min-height: 44px;
  margin: 0;
  padding: 0 22rpx;
  border: 0;
  border-radius: 999rpx;
  color: #fff;
  background: linear-gradient(135deg, #0b2dd1, #1558ff 62%, #3973ff);
  box-shadow: 0 10rpx 24rpx rgba(21, 88, 255, .20);
  font-size: 24rpx;
  line-height: 44px;
}
.browser-go[disabled] { color: #94a3b8; background: #edf3fc; box-shadow: none; opacity: 1; }
.browser-hints { display: flex; gap: 18rpx; padding: 12rpx 18rpx 0; color: var(--linkx-muted); font-size: 19rpx; }
.browser-hints text:first-child { color: var(--linkx-blue); font-weight: 500; }

.heading-kicker { color: var(--linkx-blue); font-weight: 500; }
.heading-title { color: var(--linkx-ink); font-weight: 550; letter-spacing: -.03em; }
.heading-status {
  gap: 9rpx;
  padding: 8rpx 14rpx;
  border: 1rpx solid rgba(32, 98, 255, .11);
  border-radius: 999rpx;
  clip-path: none;
  color: #315b9d;
  background: rgba(255, 255, 255, .72);
  box-shadow: 0 8rpx 24rpx rgba(30, 74, 150, .06);
  letter-spacing: .02em;
}
.status-dot {
  border-radius: 50%;
  background: #2f7bff;
  box-shadow: 0 0 0 6rpx rgba(47, 123, 255, .10);
}

.feature-card {
  min-height: 330rpx;
  padding: 34rpx;
  border: 1rpx solid rgba(255, 255, 255, .52);
  border-radius: 42rpx;
  clip-path: none;
  color: #fff;
  background:
    radial-gradient(circle at 88% 12%, rgba(125, 205, 255, .48), transparent 32%),
    linear-gradient(145deg, #0b2dd1 0%, #1558ff 58%, #3973ff 100%);
  background-size: auto;
  box-shadow: 0 28rpx 70rpx rgba(17, 57, 207, .25);
}
.feature-card::after {
  right: -80rpx;
  bottom: -130rpx;
  width: 360rpx;
  height: 260rpx;
  border: 1rpx solid rgba(255, 255, 255, .20);
  border-radius: 50%;
  background: transparent;
  box-shadow: 0 0 0 32rpx rgba(255, 255, 255, .045), 0 0 0 68rpx rgba(255, 255, 255, .022);
  transform: rotate(-16deg);
}
.feature-copy { width: 74%; }
.feature-tag {
  border: 1rpx solid rgba(255, 255, 255, .24);
  border-radius: 999rpx;
  clip-path: none;
  color: rgba(255, 255, 255, .92);
  background: rgba(255, 255, 255, .12);
  font-weight: 500;
  letter-spacing: .04em;
}
.feature-title { font-weight: 550; letter-spacing: -.02em; }
.feature-summary { color: rgba(255, 255, 255, .72); font-weight: 400; }
.feature-action { color: #fff; font-weight: 500; letter-spacing: 0; }
.feature-orbit { display: block; border-color: rgba(255, 255, 255, .08); }
.feature-mark { right: -4rpx; bottom: -6rpx; }
.mark-ring {
  border-color: rgba(255, 255, 255, .24);
  border-radius: 50%;
  box-shadow: 0 0 0 26rpx rgba(255, 255, 255, .035);
  transform: none;
}
.mark-core {
  border: 1rpx solid rgba(255, 255, 255, .36);
  border-radius: 28rpx;
  clip-path: none;
  background: linear-gradient(145deg, #eaf6ff, #76b9ff);
  box-shadow: 0 18rpx 50rpx rgba(3, 24, 100, .20);
}

.section-title { color: var(--linkx-ink); font-weight: 550; letter-spacing: -.01em; }
.section-subtitle { color: var(--linkx-muted); font-weight: 400; }
.service-list,
.news-list {
  border: 1rpx solid rgba(36, 83, 158, .08);
  border-radius: 34rpx;
  background: rgba(255, 255, 255, .82);
  box-shadow: 0 20rpx 54rpx rgba(30, 71, 139, .075);
  backdrop-filter: blur(20rpx);
}
.service-item:active,
.news-item:active { background: rgba(225, 237, 255, .72); }
.quick-icon,
.service-icon {
  border: 1rpx solid rgba(21, 88, 255, .08);
  border-radius: 24rpx;
  clip-path: none;
  color: var(--linkx-blue);
  background: linear-gradient(145deg, #fff, #e7efff);
  box-shadow: 0 8rpx 22rpx rgba(23, 71, 255, .08);
}
.quick-name, .service-name, .news-title { color: var(--linkx-ink); font-weight: 500; }
.quick-desc, .service-desc, .news-meta { color: var(--linkx-muted); font-weight: 400; }
.soon-tag {
  border-radius: 999rpx;
  clip-path: none;
  color: #8c651f;
  background: #fff3dc;
}
.service-arrow { color: var(--linkx-muted-soft); }
.news-count, .news-category { color: var(--linkx-blue); font-weight: 500; }
.news-thumbnail {
  border: 0;
  border-radius: 26rpx;
  clip-path: none;
  color: #fff;
  background: linear-gradient(145deg, #4f8aff, #1747ff) !important;
  box-shadow: 0 10rpx 28rpx rgba(23, 71, 255, .16);
}
.news-item:nth-child(2) .news-thumbnail { background: linear-gradient(145deg, #6cb8ff, #376ddb) !important; }
.news-item:nth-child(3) .news-thumbnail { background: linear-gradient(145deg, #879fff, #5a56d9) !important; }
.safety-note {
  border: 1rpx solid rgba(198, 135, 43, .18);
  border-radius: 26rpx;
  clip-path: none;
  background: rgba(255, 247, 232, .86);
}
.safety-icon { border-radius: 50%; clip-path: none; }

@media (orientation: landscape) and (max-height: 500px) {
  .discover-content { padding-top: 4px; }
  .discover-heading { margin-bottom: 6px; padding-bottom: 4px; }
  .browser-entry { min-height: 44px; }
  .browser-input { height: 44px; font-size: 14px; }
  .browser-go { min-height: 40px; line-height: 40px; }
  .browser-hints { display: none; }
  .feature-card {
    min-height: 116px;
    padding: 10px 18px;
    border-radius: 24px;
    background-size: auto;
  }
  .feature-tag { padding: 2px 7px; font-size: 9px; }
  .feature-title { margin-top: 6px; font-size: 20px; }
  .feature-summary { display: none; }
  .feature-action { margin-top: 7px; font-size: 10px; }
  .feature-mark { width: 84px; height: 84px; }
  .mark-ring { width: 68px; height: 68px; }
  .mark-core { border-radius: 14px; }
}
</style>

<style scoped>
/* LINKX Wintermute visual contract */
@media (max-width: 0px) {
.discover-page {
  background: var(--wm-paper) !important;
}

.discover-content {
  padding-top: 24rpx;
}

.discover-heading {
  margin-bottom: 20rpx;
  padding: 0 4rpx 18rpx;
  border-bottom: 1rpx solid var(--wm-line);
}

.heading-kicker {
  color: var(--wm-green-text);
  font-size: 18rpx;
  font-weight: 400;
  letter-spacing: .18em;
}

.heading-title {
  color: var(--wm-ink);
  font-size: 40rpx;
  font-weight: 300;
  letter-spacing: .04em;
}

.heading-status {
  padding: 7rpx 12rpx;
  border: 0;
  border-radius: 0;
  clip-path: var(--wm-cut-sm);
  color: var(--wm-black);
  background: var(--wm-green);
  font-size: 18rpx;
  font-weight: 500;
  letter-spacing: .08em;
}

.status-dot {
  width: 8rpx;
  height: 8rpx;
  border-radius: 0;
  background: var(--wm-black);
  box-shadow: none;
}

.feature-card {
  min-height: 320rpx;
  padding: 32rpx;
  border: 1rpx solid #29302c;
  border-radius: 0;
  clip-path: var(--wm-cut-lg);
  color: var(--wm-white);
  background:
    linear-gradient(rgba(255,255,255,.035) 1px, transparent 1px),
    linear-gradient(90deg, rgba(255,255,255,.035) 1px, transparent 1px),
    var(--wm-black);
  background-size: 32px 32px;
  box-shadow: none;
}

.feature-card::after {
  position: absolute;
  right: 0;
  bottom: 0;
  width: 180rpx;
  height: 6rpx;
  background: var(--wm-green);
  content: '';
}

.feature-copy { width: 76%; }
.feature-tag {
  padding: 7rpx 13rpx;
  border: 1rpx solid var(--wm-green);
  border-radius: 0;
  clip-path: var(--wm-cut-sm);
  color: var(--wm-green);
  background: transparent;
  font-weight: 400;
  letter-spacing: .1em;
}
.feature-title { font-weight: 300; letter-spacing: .05em; }
.feature-summary { color: #aab1ac; font-weight: 300; }
.feature-action { color: var(--wm-green); font-weight: 450; letter-spacing: .06em; }
.feature-orbit { display: none; }
.feature-mark { right: 10rpx; bottom: 10rpx; }
.mark-ring { border-color: rgba(0,245,84,.38); border-radius: 0; box-shadow: none; transform: rotate(45deg); }
.mark-core { border: 1rpx solid var(--wm-black); border-radius: 0; background: var(--wm-green); box-shadow: none; }

.section-block { margin-top: 30rpx; }
.section-heading { margin: 0 4rpx 14rpx; }
.section-title { color: var(--wm-ink); font-size: 29rpx; font-weight: 350; letter-spacing: .06em; }
.section-subtitle { color: var(--wm-muted); font-weight: 300; }

.quick-grid,
.service-list,
.news-list {
  border: 1rpx solid var(--wm-line);
  border-radius: 0;
  background: var(--wm-white);
  box-shadow: none;
}

.quick-grid { padding: 20rpx 8rpx; }
.quick-item:active { transform: translateY(2rpx); background: var(--wm-green-soft); }
.quick-icon,
.service-icon {
  border: 1rpx solid var(--wm-black);
  border-radius: 0;
  clip-path: var(--wm-cut-sm);
  color: var(--wm-black);
  background: var(--wm-green);
}
.quick-name { font-weight: 450; }
.quick-desc { font-weight: 300; }

.service-item { border-bottom-color: var(--wm-line); }
.service-item:active,
.news-item:active { background: var(--wm-green-soft); }
.service-name { font-weight: 450; }
.service-desc { font-weight: 300; }
.soon-tag {
  border-radius: 0;
  clip-path: var(--wm-cut-sm);
  color: var(--wm-black);
  background: var(--wm-green);
}
.service-arrow { color: var(--wm-muted); }
.news-count { color: var(--wm-green-text); letter-spacing: .08em; }
.news-thumbnail {
  border: 1rpx solid var(--wm-black);
  border-radius: 0;
  clip-path: var(--wm-cut-sm);
  color: var(--wm-black);
  background: var(--wm-green) !important;
  font-weight: 500;
}
.news-category { color: var(--wm-green-text); font-weight: 450; }
.news-title { font-weight: 400; }
.news-meta { font-weight: 300; }

.safety-note {
  border: 1rpx solid var(--wm-warning);
  border-radius: 0;
  clip-path: var(--wm-cut);
  background: var(--wm-warning-soft);
}
.safety-icon {
  border-radius: 0;
  clip-path: var(--wm-cut-sm);
  color: var(--wm-white);
  background: var(--wm-warning);
}
.safety-title { font-weight: 450; }
.safety-text { font-weight: 300; }

@media (orientation: landscape) and (max-height: 500px) {
  .discover-content { padding-top: 4px; }
  .discover-heading { margin-bottom: 6px; padding-bottom: 6px; }
  .heading-kicker { font-size: 9px; }
  .heading-title { margin-top: 0; font-size: 20px; }
  .heading-status { padding: 3px 7px; font-size: 9px; }
  .feature-card {
    min-height: 116px;
    padding: 10px 18px;
    border-radius: 0;
    background-size: 24px 24px;
  }
  .feature-tag { padding: 2px 7px; font-size: 9px; }
  .feature-title { margin-top: 6px; font-size: 20px; }
  .feature-summary { display: none; }
  .feature-action { margin-top: 7px; font-size: 10px; }
  .feature-mark { width: 84px; height: 84px; }
  .mark-ring { width: 68px; height: 68px; }
  .mark-core { width: 32px; height: 32px; }
  .mark-core { border-radius: 0; }
}
}
</style>

<style scoped>
/* Source-equivalent top browser bar from MobileDiscoverView.tsx. */
.discover-browser-search {
  position: relative;
  z-index: 20;
  flex: 0 0 auto;
  padding: 0 0 8px;
}
.discover-browser-search .browser-entry {
  display: flex;
  min-height: 38px;
  margin: 0;
  padding: 8px 14px;
  align-items: center;
  gap: 8px;
  border: 1px solid rgba(219, 234, 254, .8);
  border-radius: 16px;
  background: #fff;
  box-shadow: 0 1px 2px rgba(15, 23, 42, .05);
  box-sizing: border-box;
  transition: border-color .15s ease, box-shadow .15s ease;
}
.discover-browser-search .browser-entry:focus-within {
  border-color: #60a5fa;
  box-shadow: 0 0 0 2px rgba(37, 99, 235, .16);
}
.discover-browser-search .browser-search-icon { width: 16px; height: 16px; flex: 0 0 16px; margin: 0; opacity: 1; }
.discover-browser-search .browser-input { min-width: 0; height: 20px!important; min-height: 20px!important; margin: 0; padding: 0; border: 0!important; background: transparent!important; box-shadow: none!important; font-size: 12px; line-height: 20px; }
.discover-browser-search .browser-go { min-width: 52px; min-height: 28px; height: 28px; margin: 0; padding: 0 12px; border-radius: 12px; color: #fff; background: #2563eb; box-shadow: 0 1px 2px rgba(15, 23, 42, .05); font-size: 11px; font-weight: 600; line-height: 28px; transition: background-color .15s ease, transform .15s ease; }
.discover-browser-search .browser-go:active { transform: scale(.95); background: #1d4ed8; }
.discover-browser-search .browser-go[disabled] { color: #fff; background: #93c5fd; opacity: 1; }
.discover-content { padding-top: 8px; }
</style>

<style scoped>
/* Direct MobileDiscoverView structure; real LINKX feeds remain data sources. */
.discover-page { background:linear-gradient(180deg,#ebf3ff 0,#f4f8fd 42%,#f7fafc 100%)!important; }
.discover-content { padding:8px 16px calc(88px + env(safe-area-inset-bottom)); }
.reference-app-hint { display:flex; min-height:30px; padding:4px 4px 6px; align-items:center; justify-content:space-between; color:#64748b; font-size:12px; font-weight:500; line-height:18px; box-sizing:border-box; }
.reference-app-hint text:last-child { margin-left:8px; color:#2563eb; font-weight:600; white-space:nowrap; }
.reference-app-section { margin-top:0; }
.reference-app-list { overflow:hidden; border:1px solid rgba(255,255,255,.9); border-radius:24px; background:#fff; box-shadow:0 1px 3px rgba(15,23,42,.06); }
.reference-app-item { display:flex; min-height:84px; padding:16px; align-items:center; border-bottom:1px solid #f1f5f9; box-sizing:border-box; transition:background-color .15s ease,transform .15s ease; }
.reference-app-item:last-child { border-bottom:0; }
.reference-app-item:active { transform:scale(.99); background:#f8fafc; }
.reference-app-item .quick-icon { width:52px; height:52px; flex:0 0 52px; border:0; border-radius:16px; background:#eff6ff; box-shadow:0 4px 8px rgba(37,99,235,.12); }
.reference-app-item .quick-copy { margin-left:14px; }
.reference-app-item .quick-name { color:#0f172a; font-size:16px; font-weight:600; line-height:22px; }
.reference-app-item .quick-desc { margin-top:3px; color:#94a3b8; font-size:13px; line-height:18px; }
.reference-app-item .quick-arrow { width:18px; height:18px; flex:0 0 18px; margin-left:10px; opacity:1; }
.reference-app-item.app-skeleton-item { gap:14px; }
.reference-app-item.app-skeleton-item .skeleton-line { flex:1; width:auto; margin:0; }
.reference-section { margin-top:22px; }
.reference-section-heading { display:flex; margin:0 2px 10px; align-items:flex-end; justify-content:space-between; }
.reference-section-heading .section-title { color:#0f172a; font-size:18px; font-weight:600; line-height:25px; }
.reference-section-heading .section-subtitle { margin-top:2px; color:#94a3b8; font-size:12px; line-height:17px; }
.reference-section-heading .news-count { color:#2563eb; font-size:12px; font-weight:600; line-height:18px; }
.news-list { overflow:hidden; border:1px solid rgba(255,255,255,.9); border-radius:24px; background:#fff; box-shadow:0 1px 3px rgba(15,23,42,.06); }
.promotion-thumbnail,.blockchain-thumbnail { position:relative; overflow:hidden; color:#fff; background:linear-gradient(135deg,#2563eb,#4f46e5); }
.promotion-thumbnail image,.blockchain-thumbnail image { position:absolute; inset:0; width:100%; height:100%; }
.news-skeleton-item .news-copy { display:flex; flex-direction:column; gap:8px; }
.news-skeleton-item .skeleton-line { width:72%; margin:0; }
.news-skeleton-item .skeleton-line.is-short { width:46%; }
.news-list { border-radius:24px; }
.news-item { min-height:84px; padding:12px; align-items:center; border-bottom-color:#f1f5f9; }
.news-item:active { background:#f8fafc; }
.news-thumbnail { width:56px; height:56px; flex:0 0 56px; border-radius:16px; font-size:12px; }
.news-copy { margin-left:12px; }
.news-category { font-size:11px; font-weight:600; line-height:16px; }
.news-title { margin-top:1px; color:#0f172a; font-size:14px; font-weight:600; line-height:20px; -webkit-line-clamp:1; }
.news-meta { margin-top:3px; color:#94a3b8; font-size:11px; line-height:16px; }
.safety-note { margin-top:16px; padding:14px; gap:12px; border:1px solid #fde5c5; border-radius:20px; background:#fff8ed; box-shadow:0 1px 2px rgba(15,23,42,.03); }
.safety-icon { width:24px; height:24px; flex:0 0 24px; font-size:12px; }
.safety-title { color:#8c4a00; font-size:13px; font-weight:600; line-height:18px; }
.safety-text { margin-top:2px; color:#9e5d0e; font-size:11px; line-height:16px; }
@media (orientation:landscape) and (max-height:500px) { .discover-content { padding:8px 20px calc(64px + env(safe-area-inset-bottom)); }.reference-app-list { display:grid; grid-template-columns:repeat(2,minmax(0,1fr)); }.reference-app-item { min-height:68px; padding:8px 12px; border-right:1px solid #f1f5f9; }.reference-section { margin-top:12px; }.news-list { display:grid; grid-template-columns:repeat(2,minmax(0,1fr)); } }
</style>
