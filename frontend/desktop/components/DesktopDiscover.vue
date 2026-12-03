<template>
  <section class="pc-page">
    <header class="pc-page-heading"><div><h1>发现</h1><p>资讯与服务，随时发现。</p></div><button :disabled="loading" @click="load">{{ loading ? '刷新中…' : '刷新' }}</button></header>
    <section v-if="detail && detailAllowed" class="pc-discover-detail pc-panel"><button @click="detail = null">← 返回发现</button><template v-if="detail.article"><p class="pc-status">{{ detail.article.category }} · {{ detail.article.date }} · {{ detail.article.readTime }}</p><h2>{{ detail.article.title }}</h2><p class="pc-discover-summary">{{ detail.article.summary }}</p><p v-for="(paragraph, index) in detail.article.paragraphs" :key="index">{{ paragraph }}</p></template><template v-else><h2>即将打开外部网页</h2><p>你将离开 LINKX，前往以下网站。请注意核对地址，勿向陌生网站提供密码或验证码。</p><p class="pc-discover-url">{{ detail.url }}</p><a :href="detail.url" target="_blank" rel="noopener noreferrer" class="pc-external-link" @click="rememberExternal">在新标签页打开 ↗</a></template></section>
    <div v-else-if="!enabled('discover_enabled')" class="pc-state">发现暂未开放</div>
    <template v-else>
      <form v-if="enabled('discover_browser_enabled')" class="pc-actions discover-search" @submit.prevent="openAddress(query)"><label for="pc-browser" class="pc-visually-hidden">网址或搜索内容</label><input id="pc-browser" v-model="query" placeholder="输入网址或关键词" maxlength="2000" /><button :disabled="!query.trim()">前往</button></form>
      <nav v-if="enabled('discover_browser_enabled') && recent.length" class="pc-browser-recents" aria-label="最近访问"><span>最近访问</span><button v-for="url in recent" :key="url" :title="url" @click="openUrl(url)">{{ browserLabel(url) }}</button><button @click="clearRecents">清除记录</button></nav>
      <p v-if="error || linkError" class="pc-error" role="alert">{{ error || linkError }}</p>
      <div v-if="loading && !apps.length && !news.length" class="pc-state" role="status">正在加载内容…</div>
      <section v-if="enabled('discover_apps_enabled')" class="content-section"><h2>应用与服务</h2><div class="app-grid"><button v-for="app in apps" :key="app.id" class="app-tile" @click="openUrl(app.target_url || app.url, 'apps')"><span class="app-mark">{{ (app.name || '应').slice(0, 1) }}</span><span><strong>{{ app.name }}</strong><small>{{ app.description }}</small></span><span aria-hidden="true">↗</span></button></div><p v-if="!loading && !apps.length" class="pc-status">暂时没有可用应用</p></section>
      <section v-if="enabled('discover_ads_enabled') && ads.length" class="content-section"><h2>推荐</h2><div class="news-grid"><button v-for="ad in ads" :key="ad.id" class="news-tile" @click="openUrl(ad.target_url, 'ads')"><span>{{ ad.badge || '推荐' }}</span><strong>{{ ad.title }}</strong><small>{{ ad.subtitle }}</small></button></div></section>
      <section v-if="enabled('discover_news_enabled')" class="content-section"><h2>最新资讯</h2><div class="news-grid"><button v-for="item in news" :key="item.id" class="news-tile" @click="openUrl(item.target_url || item.url, 'news')"><span>{{ item.source || '资讯' }}</span><strong>{{ item.title }}</strong><small>{{ item.published_at }}</small></button><button v-for="article in fallback" :key="article.id" class="news-tile" @click="openArticle(article.id)"><span>{{ article.category }}</span><strong>{{ article.title }}</strong><small>{{ article.summary }}</small></button></div><p v-if="!loading && !news.length && !fallback.length" class="pc-status">暂时没有新资讯</p></section>
    </template>
  </section>
</template>
<script setup>
import { computed, onUnmounted, ref, watch } from 'vue'
import { discoverArticles } from '@/config/discover.js'
import config from '@/config/index.js'
import { getAppConfig, getIMUserID, getAuthSessionID, getBusinessToken } from '@/utils/storage.js'
import { safeContentUrl } from '../navigation.js'
import { createOwnedRequest } from '../services/ownedRequest.js'
import { createDesktopBusinessClient } from '../services/desktopBusiness.js'
import { desktopBrowserTarget, createDesktopBrowserRecents } from '../services/desktopBrowser.js'
const props = defineProps({ active: { type: Boolean, default: true } })
const emit = defineEmits(['navigate'])
const apps = ref([]), ads = ref([]), news = ref([]), settings = ref(getAppConfig()), loading = ref(false), loaded = ref(false), error = ref(''), linkError = ref(''), query = ref('')
const identity = () => getIMUserID() ? `${getIMUserID()}:${getAuthSessionID()}` : ''
const initialIdentity = identity(), browserHistory = createDesktopBrowserRecents(getIMUserID()), recent = ref(browserHistory.read())
const request = createOwnedRequest(identity), detail = ref(null)
const api = createDesktopBusinessClient({ getIdentity: identity, getToken: getBusinessToken, initialize: () => config.initializeRuntimeOrigin(), getOrigin: () => config.getBusinessUrl() })
const enabled = key => String(settings.value?.[key] ?? '1') === '1'
const available = source => enabled('discover_enabled') && enabled(`discover_${source}_enabled`)
const detailAllowed = computed(() => detail.value && available(detail.value.source) && (!detail.value.article || enabled('discover_fallback_enabled')))
watch(detailAllowed, value => { if (!value) detail.value = null })
const fallback = computed(() => !news.value.length && enabled('discover_fallback_enabled') ? discoverArticles : [])
watch(() => props.active, value => { if (value && !loaded.value) void load() }, { immediate: true })
onUnmounted(() => { request.dispose(); api.dispose() })
async function load() {
  if (loading.value) return
  const current = request.begin(); loading.value = true; error.value = ''
  try {
    try { const response = await api.get('/front/api/app_config'); if (current()) settings.value = response.data || settings.value } catch { /* Preserve cached flags if config refresh fails. */ }
    if (!current() || !enabled('discover_enabled')) return
    const sections = [['apps', apps], ['ads', ads], ['news', news]]
    await Promise.all(sections.map(async ([name, target]) => {
      if (!enabled(`discover_${name}_enabled`)) { target.value = []; return }
      try { const values = await api.get(`/front/api/discover/${name}`); if (current()) { if (!Array.isArray(values.data)) throw new Error('Invalid content'); target.value = name === 'ads' ? values.data.slice(0,3) : values.data } }
      catch { if (current()) error.value = '部分内容未能加载，已保留可用内容，请稍后刷新' }
    }))
    if (current()) loaded.value = true
  } finally { if (current()) loading.value = false }
}
function openArticle(id) { detail.value = null; if (!available('news') || !enabled('discover_fallback_enabled')) { linkError.value = '这篇资讯暂时不可用'; return }; const article = discoverArticles.find(item => item.id === id); if (!article) { linkError.value = '这篇资讯暂时不可用'; return }; linkError.value = ''; detail.value = { article, source: 'news' } }
function openUrl(value, source = 'browser') {
  detail.value = null
  if (!available(source)) { detail.value = null; linkError.value = '这项服务暂未开放'; return }
  const article = /^linkx:\/\/article\/([A-Za-z0-9_-]{1,100})$/.exec(String(value || ''))
  if (article) { openArticle(article[1]); return }
  const url = safeContentUrl(value)
  if (!url) { linkError.value = '请输入有效的 http 或 https 网页地址'; return }
  linkError.value = ''
  detail.value = { url, source }
}
function openAddress(value) { try { openUrl(desktopBrowserTarget(value)) } catch (failure) { detail.value = null; linkError.value = failure.message } }
function rememberExternal() { if (identity() === initialIdentity && detailAllowed.value && detail.value?.url) recent.value = browserHistory.add(detail.value.url) }
function clearRecents() { if (identity() === initialIdentity) recent.value = browserHistory.clear() }
function browserLabel(url) { try { return new URL(url).hostname } catch { return '网页' } }
function openRoute(path, params = {}) { if (path === '/pages/discover/article/index') { openArticle(params.id || ''); return true }; if (path === '/pages/discover/browser/index') { openUrl(params.url || ''); return true }; return false }
defineExpose({ openRoute })
</script>
<style scoped>
.discover-search { max-width: 800px; margin-bottom: 28px; }.discover-search input { flex: 1; min-width: 200px; }
.content-section { margin: 28px 0; }.content-section h2 { margin-bottom: 16px; }
.app-grid,.news-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 270px), 1fr)); gap: 14px; }
.pc-workspace .app-tile { justify-content: flex-start; text-align: left; gap: 14px; min-height: 90px; padding: 18px; }
.app-mark { display: grid; place-items: center; width: 42px; height: 42px; background: #edf2ff; color: var(--pc-blue); border-radius: 12px; flex-shrink: 0; font-size: 20px; }
.app-tile > span:nth-child(2) { flex: 1; }.app-tile strong,.app-tile small { display: block; }.app-tile small { color: var(--pc-muted); margin-top: 4px; }
.pc-workspace .news-tile { flex-direction: column; align-items: flex-start; justify-content: flex-start; padding: 22px; text-align: left; min-height: 160px; gap: 12px; }
.news-tile > span { color: var(--pc-blue); font-size: 12px; }.news-tile strong { font-size: 16px; line-height: 1.6; }.news-tile small { color: var(--pc-muted); }
.pc-discover-detail{max-width:780px;margin:0 auto;display:flex;flex-direction:column;gap:20px;line-height:1.9}.pc-discover-detail>button{align-self:flex-start}.pc-discover-detail h2{font-size:26px;line-height:1.5}.pc-discover-summary{background:#f5f7fb;padding:18px;border-left:3px solid var(--pc-blue)}.pc-discover-url{overflow-wrap:anywhere;background:#f5f7fb;padding:14px;border-radius:8px}.pc-external-link{align-self:flex-start;background:var(--pc-blue);padding:10px 18px;border-radius:8px;color:#fff;text-decoration:none}
</style>
<style scoped>
.pc-browser-recents{display:flex;align-items:center;gap:8px;flex-wrap:wrap;max-width:800px;margin-bottom:24px}.pc-browser-recents>span{color:var(--pc-muted);font-size:12px}.pc-browser-recents button{max-width:180px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;display:block;min-height:36px;font-size:12px}
</style>
