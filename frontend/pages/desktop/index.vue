<template>
  <!-- #ifdef H5 -->
  <main v-if="sessionConflict || (storedSession && !owner && !authInProgress)" class="pc-login pc-session-state"><section><img src="/static/images/linkx-logo.png" alt="Halo" /><h1>{{ sessionConflict ? '登录账号已在其他标签页改变' : '消息连接尚未就绪' }}</h1><p>{{ sessionConflict ? '为了保护账号信息，请重新加载后继续。' : '请检查网络，然后重新连接。你的登录信息不会被清除。' }}</p><button class="pc-primary" @click="reloadClient">重新连接</button></section></main>
  <DesktopLogin v-else-if="!owner || authInProgress" :restoring="authInProgress" @authenticated="syncOwner" @navigate="navigate" />
  <main v-else :key="`${owner}:${ownerSession}`" class="pc-workspace">
    <aside class="pc-sidebar" aria-label="主导航">
      <img class="pc-logo" src="/static/images/linkx-logo.png" alt="Halo" />
      <nav>
        <button v-for="item in navSections" :key="item.id" :class="['pc-nav-item', { selected: section === item.id }]" :aria-current="section === item.id ? 'page' : undefined" :title="`${item.label} · Alt + ${item.shortcut}`" @click="select(item.id)">
          <img :src="`/static/icons/${item.icon}`" alt="" /><span>{{ item.label }}</span>
          <span v-if="item.id === 'messages' && unread > 0" class="pc-unread">{{ unread > 99 ? '99+' : unread }}</span>
        </button>
      </nav>
      <div class="pc-sidebar-bottom">
        <button class="pc-user" title="个人资料与设置" @click="select('account')"><span class="pc-user-avatar">{{ (profile.nickname || '我').slice(0, 1) }}</span><span>{{ profile.nickname || '我的账号' }}</span></button>
      </div>
    </aside>
    <section class="pc-main" :aria-label="selectedLabel">
      <div v-if="offline" class="pc-network" role="status">网络已断开，已加载的内容仍可查看。连接恢复后可继续操作。</div>
      <div v-if="workspaceError" class="pc-network" role="alert">{{ workspaceError }}</div>
      <div v-if="mediaRoute && !mediaVisible" class="pc-session-banner"><span>实时会话正在进行</span><button @click="mediaVisible = true">返回会话</button></div>
      <div v-if="mediaVisible" class="pc-session-banner"><span>离开此视图不会结束会话</span><button @click="mediaVisible = false">收起</button></div>
      <div class="pc-view">
        <DesktopMessages v-if="visited.has('messages')" v-show="!mediaVisible && !recordsVisible && section === 'messages'" ref="messages" :active="active('messages')" @navigate="navigate" />
        <DesktopContacts v-if="visited.has('contacts')" v-show="!mediaVisible && !recordsVisible && section === 'contacts'" ref="contacts" :active="active('contacts')" @navigate="navigate" @conversation="openConversation" @changed="conversationChanged" />
        <DesktopMeetings v-if="visited.has('meetings')" v-show="!mediaVisible && !recordsVisible && section === 'meetings'" ref="meetings" :active="active('meetings')" @navigate="navigate" />
        <DesktopLive v-if="visited.has('live')" v-show="!mediaVisible && !recordsVisible && section === 'live'" ref="live" :active="active('live')" @navigate="navigate" />
        <DesktopDiscover v-if="visited.has('discover')" v-show="!mediaVisible && !recordsVisible && section === 'discover'" ref="discover" :active="active('discover')" @navigate="navigate" />
        <DesktopFavorites v-if="visited.has('favorites')" v-show="!mediaVisible && !recordsVisible && section === 'favorites'" :active="active('favorites')" @conversation="openConversation" />
        <DesktopAccount v-if="visited.has('account')" v-show="!mediaVisible && !recordsVisible && section === 'account'" ref="account" :active="active('account')" @navigate="navigate" @section="select" @signed-out="syncOwner" />
        <DesktopCallRecords v-if="recordsMounted" v-show="recordsVisible && !mediaVisible" :active="recordsVisible && !mediaVisible && pageVisible" @navigate="navigate" />
        <DesktopMediaWorkspace v-if="mediaRoute" v-show="mediaVisible" ref="media" :active="mediaVisible && pageVisible" :route="mediaRoute" :params="mediaParams" @close="closeMedia" @navigate="navigate" />
      </div>
    </section>
  </main>
  <!-- #endif -->
</template>

<script setup>
// #ifdef H5
import { computed, defineAsyncComponent, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import { onShow, onHide, onLoad } from '@dcloudio/uni-app'
import { storeToRefs } from 'pinia'
import { useConversationStore } from '@/store/conversation.js'
import { useUserStore } from '@/store/user.js'
import { getIMUserID, getAuthSessionID, isLoggedIn } from '@/utils/storage.js'
import { authInProgress } from '@/composables/useAuthFlow.js'
import { getLoginUserIDSync, isIMSessionReady, IMSDK, IMEvents } from '@/composables/useIMSDK.js'
import { extractIMArray } from '@/utils/imResponse.js'
import { createDesktopNotifications } from '@/desktop/services/desktopNotifications.js'
import { accountRoute } from '@/desktop/services/desktopAccount.js'
import { DESKTOP_SECTIONS, desktopSection, desktopShortcut, visibleDesktopSections, safeDesktopRoute, rememberDesktopClient, desktopIdentity, usesMobileLayout, MOBILE_LOGIN_ENTRY, MOBILE_MESSAGES_ENTRY } from '@/desktop/navigation.js'
import { projectFeatures } from '@/utils/projectFeatures.js'
import DesktopLogin from '@/desktop/components/DesktopLogin.vue'
import DesktopMessages from '@/desktop/components/DesktopMessages.vue'
import DesktopContacts from '@/desktop/components/DesktopContacts.vue'
import '@/desktop/desktop.css'

const DesktopMeetings = defineAsyncComponent(() => import('@/desktop/components/DesktopMeetings.vue'))
const DesktopLive = defineAsyncComponent(() => import('@/desktop/components/DesktopLive.vue'))
const DesktopDiscover = defineAsyncComponent(() => import('@/desktop/components/DesktopDiscover.vue'))
const DesktopFavorites = defineAsyncComponent(() => import('@/desktop/components/DesktopFavorites.vue'))
const DesktopAccount = defineAsyncComponent(() => import('@/desktop/components/DesktopAccount.vue'))
const DesktopMediaWorkspace = defineAsyncComponent(() => import('@/desktop/components/DesktopMediaWorkspace.vue'))
const DesktopCallRecords = defineAsyncComponent(() => import('@/desktop/components/DesktopCallRecords.vue'))
const { unReadCount: unread } = storeToRefs(useConversationStore())
const { selfInfo: profile } = storeToRefs(useUserStore())
const section = ref('messages'), owner = ref(''), visited = ref(new Set(['messages']))
const pageVisible = ref(true), messages = ref(null), workspaceError = ref('')
const contacts = ref(null), meetings = ref(null), storedSession = ref(false), sessionConflict = ref(false)
const live = ref(null), discover = ref(null), account = ref(null), media = ref(null), ownerSession = ref('')
const mediaRoute = ref(''), mediaParams = ref({}), mediaVisible = ref(false), recordsVisible = ref(false), recordsMounted = ref(false)
let pendingRoute = null, notifications = null, mediaTransition = false
const offline = ref(typeof navigator !== 'undefined' && !navigator.onLine)
const features = computed(() => projectFeatures(profile.value))
const navSections = computed(() => visibleDesktopSections(features.value))
const selectedLabel = computed(() => DESKTOP_SECTIONS.find(item => item.id === section.value)?.label || '消息')
watch(navSections, (sections) => {
  if (!sections.some(item => item.id === section.value)) select('messages')
})
const active = id => !mediaVisible.value && !recordsVisible.value && section.value === id && pageVisible.value && !document.hidden
const identityKey = () => getIMUserID() ? `${getIMUserID()}:${getAuthSessionID()}` : ''
function syncOwner() {
  const next = isLoggedIn() ? getIMUserID() : ''
  storedSession.value = Boolean(next)
  const identity = desktopIdentity({ storedOwner: next, sdkOwner: getLoginUserIDSync(), ready: isIMSessionReady(), previousOwner: owner.value })
  if (identity === 'conflict' || (owner.value === next && owner.value && ownerSession.value !== getAuthSessionID())) { sessionConflict.value = true; owner.value = ''; notifications?.dispose(); notifications = null; return }
  if (sessionConflict.value) return
  if (identity === 'connecting' && owner.value === next && getLoginUserIDSync() === next) return
  if (identity !== 'ready') { owner.value = ''; ownerSession.value = ''; notifications?.dispose(); notifications = null; pendingRoute = null; closeMedia(); recordsVisible.value = false; recordsMounted.value = false; return }
  if (next !== owner.value) { owner.value = next; ownerSession.value = getAuthSessionID(); visited.value = new Set([section.value]); workspaceError.value = ''; attachNotifications() }
}
function reloadClient() { window.location.reload() }
function select(value) {
  const next = desktopSection(value, features.value)
  mediaVisible.value = false; recordsVisible.value = false
  pendingRoute = null
  if (section.value === next) return
  section.value = next
  visited.value = new Set([...visited.value, next])
  workspaceError.value = ''
  // No page reload or replacement of the SDK session when changing workspaces.
}
async function openConversation(value) {
  const identity = identityKey(), conversation = value?.conversation || value
  select('messages')
  await nextTick()
  if (identity !== identityKey()) return
  await messages.value?.openConversation(conversation, { messageID: value?.messageID || '' })
}
function conversationChanged(event) { messages.value?.conversationChanged?.(event) }
async function navigate(request) {
  const url = safeDesktopRoute(request)
  if (!url) { workspaceError.value = '这个页面暂时无法打开'; return }
  const [path, query = ''] = url.split('?'), params = { ...(request?.params || {}), ...Object.fromEntries(new URLSearchParams(query)) }
  const flags = features.value
  if (path.startsWith('/pages/meeting/') && !flags.meeting) { workspaceError.value = '当前项目未开通会议功能'; return }
  if (path.startsWith('/pages/live/') && !flags.live) { workspaceError.value = '当前项目未开通直播功能'; return }
  if ((path === '/pages/call/index' || path === '/pages/call/records') && !flags.video_call) { workspaceError.value = '当前项目未开通通话功能'; return }
  if (['/pages/meeting/room','/pages/live/index','/pages/live/watch','/pages/call/index'].includes(path)) {
    await openMedia(path, params); return
  }
  if (path === '/pages/call/records') { select('account'); recordsMounted.value = true; recordsVisible.value = true; return }
  if (path === '/pages/profile/favorites/index') { select('favorites'); return }
  if (path === '/pages/desktop/index') { select(params.section); if (params.tab && params.section === 'contacts') { await nextTick(); contacts.value?.openTab(params.tab) }; return }
  let destination = ''
  if (path.startsWith('/pages/contact/') || path.startsWith('/pages/common/userCard/') || /^\/pages\/conversation\/(group|singleSettings)/.test(path)) destination = 'contacts'
  else if (path.startsWith('/pages/meeting/')) destination = 'meetings'
  else if (path.startsWith('/pages/discover/')) destination = 'discover'
  else if (accountRoute(path)) destination = 'account'
  if (destination) {
    select(destination); pendingRoute = { destination, path, params, identity: identityKey() }; await nextTick(); deliverRoute(); return
  }
  workspaceError.value = '这个入口暂时不可用，请从左侧导航重新打开'
}
function deliverRoute() {
  const pending = pendingRoute
  if (!pending || pending.identity !== identityKey() || section.value !== pending.destination) return
  const target = { contacts, meetings, live, discover, account }[pending.destination]?.value
  if (!target) return
  pendingRoute = null
  if (pending.path === '/pages/contact/index/index') { if (pending.params.tab) target.openTab?.(pending.params.tab); return }
  if (target.openRoute?.(pending.path, pending.params) === false) workspaceError.value = '这个页面暂时无法打开'
}
watch([contacts, meetings, live, discover, account], deliverRoute)
async function openMedia(path, params) {
  if (mediaTransition) return
  const startingIdentity = identityKey()
  const existingKey = `${mediaRoute.value}:${mediaParams.value.meeting_code || mediaParams.value.stream_id || ''}`
  const incomingKey = `${path}:${params.meeting_code || params.stream_id || ''}`
  if (existingKey === incomingKey) { mediaVisible.value = true; return }
  if (mediaRoute.value) {
    mediaTransition = true
    try { await media.value?.requestClose() } finally { mediaTransition = false }
    if (mediaRoute.value) { workspaceError.value = '请先结束当前会话，再进入新的会话'; mediaVisible.value = true; return }
  }
  if (!owner.value || sessionConflict.value || identityKey() !== startingIdentity) return
  mediaParams.value = params; mediaRoute.value = path; mediaVisible.value = true; workspaceError.value = ''
}
function closeMedia() { mediaVisible.value = false; mediaRoute.value = ''; mediaParams.value = {} }
function desktopNavigation(event) { if (owner.value && !sessionConflict.value) void navigate(event.detail) }
function attachNotifications() {
  notifications?.dispose()
  notifications = createDesktopNotifications({ getIdentity: identityKey, getOwner: getIMUserID, getConversations: () => useConversationStore().conversationList,
    isSyncing: () => useUserStore().isSyncing || !isIMSessionReady(), isForeground: () => !document.hidden && document.hasFocus(), onOpen: openConversation })
}
function notificationMessages(result) { notifications?.receive(extractIMArray(result, ['messageList', 'messages']) || []) }
function notificationFocus() { notifications?.clear() }
function keydown(event) {
  const destination = desktopShortcut(event, features.value)
  if (!destination || !owner.value || !pageVisible.value) return
  event.preventDefault(); select(destination)
}
function visibility() { pageVisible.value = !document.hidden }
function networkChanged() { offline.value = !navigator.onLine }
function storageChanged(event) { if (event.key === null || /IMUserID|BusinessToken|AuthSessionId/.test(event.key || '')) syncOwner(); if (/LinkxDesktopNotificationsV1/.test(event.key || '')) notifications?.clear() }
onLoad(options => {
  if (usesMobileLayout()) {
    if (isLoggedIn()) uni.switchTab({ url: MOBILE_MESSAGES_ENTRY })
    else uni.reLaunch({ url: MOBILE_LOGIN_ENTRY })
    return
  }
  rememberDesktopClient()
  section.value = desktopSection(options?.section, features.value)
  visited.value = new Set([section.value])
  syncOwner()
})
onShow(() => { pageVisible.value = true; syncOwner() })
onHide(() => { pageVisible.value = false })
watch(authInProgress, value => { if (!value) syncOwner() })
watch(() => useUserStore().isSyncing, syncOwner)
watch([unread, owner], () => { document.title = owner.value && unread.value > 0 ? `(${Math.min(999, unread.value)}) Halo` : 'Halo' })
onMounted(() => {
  window.addEventListener('keydown', keydown)
  window.addEventListener('online', networkChanged); window.addEventListener('offline', networkChanged)
  window.addEventListener('storage', storageChanged); document.addEventListener('visibilitychange', visibility)
  window.addEventListener('linkx:desktop-navigate', desktopNavigation); window.addEventListener('focus', notificationFocus)
  window.addEventListener('linkx:desktop-notifications-changed', notificationFocus)
  IMSDK.on(IMEvents.OnRecvNewMessages, notificationMessages)
})
onUnmounted(() => {
  window.removeEventListener('keydown', keydown)
  window.removeEventListener('online', networkChanged); window.removeEventListener('offline', networkChanged)
  window.removeEventListener('storage', storageChanged); document.removeEventListener('visibilitychange', visibility)
  window.removeEventListener('linkx:desktop-navigate', desktopNavigation); window.removeEventListener('focus', notificationFocus)
  window.removeEventListener('linkx:desktop-notifications-changed', notificationFocus)
  IMSDK.off(IMEvents.OnRecvNewMessages, notificationMessages); notifications?.dispose(); document.title = 'Halo'
})
// #endif
</script>

<style scoped>
.pc-workspace { height: 100vh; height: 100dvh; display: grid; grid-template-columns: 160px minmax(0, 1fr); overflow: hidden; }
.pc-sidebar { background: #f7f9fc; border-right: 1px solid var(--pc-line); display: flex; flex-direction: column; padding: 26px 12px 14px; gap: 30px; min-height: 0; }
.pc-logo { width: 112px; height: 40px; object-fit: contain; align-self: center; }
nav { display: flex; flex-direction: column; gap: 7px; overflow-y: auto; }
.pc-workspace .pc-nav-item { width: 100%; min-height: 46px; padding: 10px 13px; justify-content: flex-start; gap: 13px; background: transparent; border-color: transparent; }
.pc-nav-item img { width: 22px; height: 22px; object-fit: contain; }
.pc-workspace .pc-nav-item.selected { color: var(--pc-blue); background: #e8efff; font-weight: 600; }
.pc-unread { margin-left: auto; background: #e54656; color: #fff; font-size: 11px; line-height: 18px; min-width: 18px; padding: 0 4px; border-radius: 9px; }
.pc-sidebar-bottom { margin-top: auto; border-top: 1px solid var(--pc-line); padding-top: 14px; }
.pc-workspace .pc-user { width: 100%; justify-content: flex-start; border: 0; background: transparent; padding: 8px 4px; }
.pc-user > span:last-child { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.pc-user-avatar { width: 32px; height: 32px; border-radius: 10px; flex-shrink: 0; color: var(--pc-blue); background: #e6edfa; display: grid; place-items: center; }
.pc-main { min-width: 0; min-height: 0; display: flex; flex-direction: column; }
.pc-view { min-height: 0; flex: 1; overflow: hidden; position: relative; }
.pc-view > * { height: 100%; }
.pc-network { padding: 9px 20px; background: #fff5e7; color: #87451b; border-bottom: 1px solid #eedac0; font-size: 13px; }
.pc-session-banner{padding:8px 20px;display:flex;align-items:center;justify-content:space-between;gap:16px;background:#eff5ff;border-bottom:1px solid #dce8ff;font-size:13px;color:#2456a0}.pc-session-banner button{padding:5px 12px;font-size:12px}
.pc-session-state { min-height: 100vh; display: grid; place-items: center; padding: 36px; }.pc-session-state section { max-width: 520px; }.pc-session-state img { width: 150px; margin-bottom: 30px; }.pc-session-state h1 { font-size: 24px; }.pc-session-state p { margin: 16px 0 24px; color: var(--pc-muted); }
@media (max-width: 1180px) { .pc-workspace { grid-template-columns: 82px minmax(0, 1fr); } .pc-sidebar { padding: 20px 7px 12px; gap: 22px; } .pc-logo { width: 66px; height: 30px; } .pc-workspace .pc-nav-item { position: relative; flex-direction: column; justify-content: center; gap: 5px; padding: 10px 3px; font-size: 12px; } .pc-unread { position: absolute; top: 5px; right: 4px; } .pc-user > span:last-child { display: none; } .pc-workspace .pc-user { justify-content: center; } }
@media (max-height: 580px) { .pc-sidebar { gap: 10px; padding-top: 12px; } nav { gap: 2px; } .pc-sidebar-bottom { padding-top: 5px; } }
</style>
