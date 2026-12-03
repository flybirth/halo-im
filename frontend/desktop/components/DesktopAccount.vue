<template>
  <section class="pc-page pc-account">
    <header class="pc-page-heading"><div><h1>我的</h1><p>管理个人资料与使用偏好。</p></div><button :disabled="busy || loading" @click="loadPanel">刷新</button></header>
    <div class="pc-account-layout">
      <nav class="pc-account-nav" aria-label="账号设置">
        <div class="pc-account-person"><img v-if="avatar" :src="avatar" alt="我的头像" /><span v-else class="pc-account-avatar">{{ (profile.nickname || '我').slice(0, 1) }}</span><strong>{{ profile.nickname || '我的账号' }}</strong></div>
        <button v-for="item in ACCOUNT_PANELS" :key="item.id" :aria-current="panel === item.id ? 'page' : undefined" :class="{ selected: panel === item.id }" :disabled="busy" @click="changePanel(item.id)">{{ item.label }}</button>
        <button :disabled="busy" @click="$emit('navigate', {url:'/pages/desktop/index?section=contacts&tab=black'})">黑名单</button>
        <button :disabled="busy" @click="$emit('navigate', {url:'/pages/call/records'})">通话记录</button>
        <button :disabled="busy" @click="$emit('section','favorites')">我的收藏</button>
        <button :disabled="busy" @click="goMineWallet">我的积分</button>
      </nav>
      <div class="pc-account-content">
        <p v-if="error" class="pc-error" role="alert">{{ error }}</p><p v-if="notice" class="pc-account-notice" role="status">{{ notice }}</p>
        <div v-if="loading" class="pc-state" role="status">正在加载…</div>
        <template v-else>
          <form v-if="panel === 'profile'" class="pc-panel pc-account-form" @submit.prevent="saveProfile">
            <h2>个人资料</h2><div class="pc-avatar-edit"><img v-if="avatarPreview || avatar" :src="avatarPreview || avatar" alt="头像预览" /><span v-else class="pc-account-avatar">{{ (profile.nickname || '我').slice(0, 1) }}</span><label class="pc-file-label">更换头像<input ref="avatarInput" type="file" accept="image/jpeg,image/png,image/webp" :disabled="busy" @change="chooseAvatar" /></label><span class="pc-status">JPG、PNG 或 WebP，最大 5 MB</span></div>
            <p class="pc-status">LINKX 号：{{ profile.registration_no || '—' }}</p>
            <label>昵称<input v-model="draft.nickname" autocomplete="nickname" maxlength="40" required :disabled="busy || !profileReady" /></label>
            <div class="pc-form-columns"><label>性别<select v-model.number="draft.gender" :disabled="busy || !profileReady"><option :value="0">保密</option><option :value="1">男</option><option :value="2">女</option></select></label><label>生日<input v-model="draft.birthday" type="date" min="1900-01-01" :max="today" :disabled="busy || !profileReady" /></label></div>
            <label>个性签名<textarea v-model="draft.signature" rows="3" maxlength="255" placeholder="介绍一下自己" :disabled="busy || !profileReady"></textarea></label>
            <div class="pc-actions"><button class="pc-primary" :disabled="busy || !profileReady || !profileDirty">{{ busy ? '正在保存…' : '保存修改' }}</button><button type="button" :disabled="busy || !profileDirty" @click="resetDraft">撤销修改</button></div>
          </form>
          <form v-else-if="panel === 'privacy'" class="pc-panel pc-account-form" @submit.prevent="savePrivacy"><h2>隐私</h2><label>谁可以查看我的在线状态<select v-model.number="privacy.online_visibility" :disabled="busy || !privacyReady"><option :value="0">所有人</option><option :value="1">仅好友</option><option :value="2">不允许</option></select></label><label>谁可以邀请我加入群聊<select v-model.number="privacy.group_invite_permission" :disabled="busy || !privacyReady"><option :value="0">所有人</option><option :value="1">仅好友</option><option :value="2">不允许</option></select></label><label class="pc-check-row"><input v-model="privacy.allow_group_friend_add" type="checkbox" :disabled="busy || !privacyReady" /><span>允许群成员通过群聊添加我为好友</span></label><button class="pc-primary" :disabled="busy || !privacyReady">{{ busy ? '正在保存…' : '保存隐私设置' }}</button></form>
          <section v-else-if="panel === 'security'" class="pc-account-stack">
            <form class="pc-panel pc-account-form" @submit.prevent="savePassword"><h2>修改密码</h2><label>当前密码<input v-model="password.old" type="password" autocomplete="current-password" maxlength="128" required :disabled="busy" /></label><label>新密码<input v-model="password.next" type="password" autocomplete="new-password" minlength="6" maxlength="128" required :disabled="busy" /></label><label>再次输入新密码<input v-model="password.confirm" type="password" autocomplete="new-password" minlength="6" maxlength="128" required :disabled="busy" /></label><button class="pc-primary" :disabled="busy">{{ busy ? '处理中…' : '保存新密码' }}</button></form>
            <section class="pc-panel pc-account-form"><h2>本机与登录</h2><p class="pc-status">退出后，此网页不再接收新消息通知。清除本机设置不会删除服务器上的聊天记录。</p><div class="pc-actions"><button :disabled="busy" @click="confirmExit(false)">退出登录</button><button :disabled="busy" @click="confirmExit(true)">清除本机设置并退出</button></div></section>
          </section>
          <section v-else-if="panel === 'invite'" class="pc-account-stack">
            <section class="pc-panel"><h2>邀请好友</h2><p class="pc-status">分享你的邀请码或专属注册链接。</p><p class="pc-invite-code">{{ invite.invite_code || '—' }}</p><div class="pc-actions"><button class="pc-primary" :disabled="!invite.invite_code" @click="copy(invite.invite_code, '邀请码')">复制邀请码</button><button :disabled="!safeContentUrl(invite.invite_link)" @click="copy(invite.invite_link, '邀请链接')">复制邀请链接</button></div></section>
            <div class="pc-invite-metrics"><div v-for="metric in metrics" :key="metric.label"><strong>{{ metric.value }}</strong><span>{{ metric.label }}</span></div></div>
            <section v-if="invite.trend?.length" class="pc-panel"><h2>近 7 日邀请趋势</h2><div class="pc-invite-trend" aria-label="每日成功注册人数"><div v-for="day in invite.trend" :key="day.date"><strong>{{ day.count }}</strong><div class="pc-trend-track"><span :style="{height: `${Math.max(0, Number(day.count)||0)/trendMax*100}%`}"></span></div><small>{{ day.label || String(day.date).slice(5) }}</small></div></div></section>
            <section class="pc-panel"><h2>邀请记录</h2><p v-if="!invite.records?.length" class="pc-status">好友成功注册后会显示在这里。</p><div v-for="record in invite.records || []" :key="record.id" class="pc-invite-record"><div><strong>{{ record.nickname || 'LINKX 用户' }}</strong><p class="pc-status">{{ record.registration_no_masked || '—' }} · {{ record.status_label || '有效' }}</p></div><time>{{ String(record.created_at || '').replace('T',' ').slice(0,16) }}</time></div></section>
          </section>
          <section v-else-if="panel === 'notifications'" class="pc-panel pc-account-form"><h2>消息通知</h2><p>在使用其他网页或窗口时提醒新消息。</p><p class="pc-status">需要保持 LINKX 网页打开并联网。关闭网页后的离线推送不受浏览器版支持；锁屏是否显示由浏览器和系统决定。</p><p>浏览器权限：{{ permissionText }}</p><button v-if="permission === 'default'" class="pc-primary" :disabled="busy" @click="enableNotifications">开启通知</button><label v-else-if="permission === 'granted'" class="pc-check-row"><input type="checkbox" :checked="notifyEnabled" @change="toggleNotifications($event.target.checked)" /><span>接收新消息提醒</span></label><p v-else-if="permission === 'denied'" class="pc-status">请点击地址栏左侧的网站设置，将通知改为允许，再返回此页。</p><p v-else class="pc-status">当前浏览器或连接方式不支持系统通知。你仍可在消息列表查看未读消息。</p><p class="pc-status">为保护隐私，系统通知不显示聊天正文。</p></section>
          <section v-else-if="panel === 'help'" class="pc-account-stack"><section class="pc-panel"><h2>常见问题</h2><details v-for="item in faqs" :key="item.q"><summary>{{ item.q }}</summary><p>{{ item.a }}</p></details></section><form class="pc-panel pc-account-form" @submit.prevent="sendFeedback"><h2>意见反馈</h2><label>问题或建议<textarea v-model="feedback" rows="5" maxlength="500" placeholder="请描述出现时间、操作步骤和遇到的问题，不要填写密码或验证码。" :disabled="busy"></textarea></label><span class="pc-status">{{ feedback.length }} / 500</span><button class="pc-primary" :disabled="busy || !feedback.trim()">{{ busy ? '提交中…' : '提交反馈' }}</button></form></section>
          <section v-else class="pc-panel pc-account-form"><img class="pc-about-logo" src="/static/images/linkx-logo.png" alt="LINKX" /><h2>linkx</h2><p>连接彼此，畅快沟通。</p><button class="pc-version" aria-label="版本信息" @click="tapVersion">版本 {{ appVersion }}</button><p v-if="lineVisible" class="pc-status">当前线路：{{ line || '暂未连接' }}</p><p class="pc-status">浏览器版 · Alt + 1–7 可快速切换主导航</p></section>
        </template>
      </div>
    </div>
  </section>
</template>
<script setup>
import { computed, onUnmounted, reactive, ref, watch } from 'vue'
import config from '@/config/index.js'
import { getIMUserID, getAuthSessionID, getBusinessToken, clearAuth } from '@/utils/storage.js'
import { setSelfInfo, logoutSDK, getLoginUserIDSync, isIMSessionReady } from '@/composables/useIMSDK.js'
import { useUserStore } from '@/store/user.js'
import { useConversationStore } from '@/store/conversation.js'
import { useMessageStore } from '@/store/message.js'
import { useContactStore } from '@/store/contact.js'
import { getBundledAppVersionName } from '@/utils/appVersion.js'
import { copyDesktopText, safeContentUrl, DESKTOP_ENTRY, rememberDesktopClient } from '../navigation.js'
import { createDesktopBusinessClient, desktopBusinessError } from '../services/desktopBusiness.js'
import { ACCOUNT_PANELS, accountRoute, profileDraft, profilePayload, validateAvatar, passwordPayload, privacyPayload, inviteMetrics, createVersionReveal, completeDesktopSignOut } from '../services/desktopAccount.js'
import { notificationPermission, notificationsEnabled, setNotificationsEnabled, requestDesktopNotifications } from '../services/desktopNotifications.js'
const props = defineProps({ active: { type: Boolean, default: true } })
const emit = defineEmits(['navigate', 'section', 'signed-out'])
const identity = () => getIMUserID() ? `${getIMUserID()}:${getAuthSessionID()}` : ''
const initialIdentity = identity(), owner = getIMUserID()
const api = createDesktopBusinessClient({ getIdentity: identity, getToken: getBusinessToken, initialize: () => config.initializeRuntimeOrigin(), getOrigin: () => config.getBusinessUrl() })
let disposed = false, revision = 0, activation = 0
const current = () => !disposed && Boolean(owner) && identity() === initialIdentity
const panel = ref('profile'), profile = ref({}), draft = reactive(profileDraft()), invite = ref({})
const loading = ref(false), busy = ref(false), error = ref(''), notice = ref(''), profileReady = ref(false), privacyReady = ref(false)
const privacy = reactive({ online_visibility: 0, group_invite_permission: 1, allow_group_friend_add: true })
const password = reactive({ old: '', next: '', confirm: '' }), feedback = ref(''), avatarFile = ref(null), avatarPreview = ref(''), avatarInput = ref(null)
const permission = ref(notificationPermission()), notifyEnabled = ref(notificationsEnabled(owner))
const appVersion = getBundledAppVersionName(), today = new Date().toISOString().slice(0, 10), reveal = createVersionReveal(), lineVisible = ref(false), line = ref('')
const avatar = computed(() => safeContentUrl(profile.value.avatar || profile.value.faceURL)), metrics = computed(() => inviteMetrics(invite.value)), trendMax = computed(() => Math.max(1, ...(invite.value.trend || []).map(day => Number(day.count)||0)))
const profileDirty = computed(() => Boolean(avatarFile.value) || JSON.stringify(draft) !== JSON.stringify(profileDraft(profile.value)))
const permissionText = computed(() => ({ granted: '已允许', denied: '未允许', default: '尚未开启', unsupported: '不支持' })[permission.value])
const faqs = [ { q: '收不到消息怎么办？', a: '请先检查网络。浏览器通知需要保持网页打开，并允许网站通知；系统勿扰模式也会影响提醒。' }, { q: '无法通话或共享屏幕怎么办？', a: '请在地址栏的网站设置中检查麦克风和摄像头权限。共享屏幕必须由你点击按钮后选择窗口或标签页。' }, { q: '如何保护账号？', a: '不要向任何人透露密码或验证码。使用公共电脑后请退出登录。' } ]
watch(() => props.active, value => { activation++; clearPasswords(); if (value) { permission.value = notificationPermission(); notifyEnabled.value = notificationsEnabled(owner); if (!profileReady.value) void loadPanel() } }, { immediate: true })
onUnmounted(() => { disposed = true; revision++; api.dispose(); releaseAvatar(); clearPasswords() })
function releaseAvatar() { if (avatarPreview.value) URL.revokeObjectURL(avatarPreview.value); avatarPreview.value = ''; avatarFile.value = null; if (avatarInput.value) avatarInput.value.value = '' }
function clearPasswords() { password.old = ''; password.next = ''; password.confirm = '' }
function resetDraft() { Object.assign(draft, profileDraft(profile.value)); releaseAvatar() }
async function changePanel(next) { if (busy.value || !current()) return; panel.value = next; clearPasswords(); error.value = ''; notice.value = ''; lineVisible.value = false; await loadPanel() }
function openRoute(path) { const next = accountRoute(path); if (!next) return false; void changePanel(next); return true }
function goMineWallet() {
  if (current() && props.active) uni.navigateTo({ url: '/pages/profile/wallet/index' })
}
defineExpose({ openRoute })
async function loadPanel() {
  if (!current() || busy.value) return
  const ticket = ++revision, selected = panel.value; loading.value = true; error.value = ''
  try {
    if (selected === 'profile') {
      const result = await api.get('/front/api/user/profile')
      if (!current() || ticket !== revision) return
      const wasDirty = profileReady.value && profileDirty.value
      profile.value = result.data || {}; profileReady.value = true
      if (!wasDirty) resetDraft()
    } else if (selected === 'invite') { const result = await api.get('/front/api/user/invite_info'); if (current() && ticket === revision) invite.value = result.data || {} }
    else if (selected === 'privacy') { const result = await api.get('/front/api/user/privacy'); if (current() && ticket === revision) { Object.assign(privacy, result.data || {}, { allow_group_friend_add: Number(result.data?.allow_group_friend_add) === 1 }); privacyReady.value = true } }
    else if (selected === 'notifications') { permission.value = notificationPermission(); notifyEnabled.value = notificationsEnabled(owner) }
  } catch (failure) { if (current() && ticket === revision) error.value = desktopBusinessError(failure, '信息加载失败，请刷新后重试') }
  finally { if (current() && ticket === revision) loading.value = false }
}
function chooseAvatar(event) { error.value = ''; try { const file = validateAvatar(event.target.files?.[0]); releaseAvatar(); avatarFile.value = file; avatarPreview.value = URL.createObjectURL(file) } catch (failure) { error.value = desktopBusinessError(failure); event.target.value = '' } }
async function mutate(action) { if (busy.value || loading.value || !props.active || !current()) return; const activeTicket = activation, selected = panel.value; const continueAction = () => current() && props.active && activeTicket === activation && selected === panel.value; busy.value = true; error.value = ''; notice.value = ''; try { await action(continueAction) } catch (failure) { if (current()) error.value = desktopBusinessError(failure) } finally { if (current()) busy.value = false } }
async function saveProfile() {
  if (!profileReady.value) return
  await mutate(async continueAction => {
    const payload = profilePayload(draft)
    let avatarUpdated = false
    if (avatarFile.value) {
      const uploaded = await api.upload('/front/api/user/upload_avatar', validateAvatar(avatarFile.value))
      if (!current()) return
      const url = safeContentUrl(uploaded.data?.avatar)
      if (!url) throw Object.assign(new Error('avatar'), { userMessage: '头像已提交，但返回地址异常，请刷新资料确认' })
      profile.value = { ...profile.value, avatar: url }; avatarUpdated = true; releaseAvatar()
      useUserStore().selfInfo = { ...useUserStore().selfInfo, avatar: url, faceURL: url }
    }
    if (!continueAction()) { if (current() && avatarUpdated) notice.value = '头像已更新，其他资料未提交保存'; return }
    try { await api.post('/front/api/user/update_profile', payload) }
    catch (failure) { if (avatarUpdated && current()) notice.value = '头像已更新，其他资料尚未确认保存。请刷新核对后再操作。'; throw failure }
    if (!current()) return
    profile.value = { ...profile.value, ...payload }; resetDraft()
    useUserStore().selfInfo = { ...useUserStore().selfInfo, ...payload, faceURL: avatar.value || useUserStore().selfInfo?.faceURL }
    notice.value = '个人资料已保存'
    if (continueAction() && String(getLoginUserIDSync()) === String(owner) && isIMSessionReady()) {
      try { await setSelfInfo({ nickname: payload.nickname, ...(avatar.value ? { faceURL: avatar.value } : {}) }) } catch { if (current()) notice.value = '个人资料已保存，聊天资料将在连接恢复后同步' }
    }
  })
}
async function savePrivacy() { if (!privacyReady.value) return; await mutate(async () => { const data = privacyPayload(privacy); await api.post('/front/api/user/privacy', data); if (current()) notice.value = '隐私设置已保存' }) }
async function savePassword() { await mutate(async () => { const data = passwordPayload(password.old, password.next, password.confirm); await api.post('/front/api/user/change_password', data); if (current()) { clearPasswords(); notice.value = '密码已修改，请妥善保管新密码' } }) }
async function sendFeedback() { await mutate(async () => { const content = feedback.value.trim(); if (!content || content.length > 500) return; await api.post('/front/api/user/feedback', { content, app_version: appVersion, device_info: String(navigator.userAgent || '').slice(0, 300) }); if (current()) { feedback.value = ''; notice.value = '反馈已提交，感谢你的建议' } }) }
async function copy(value, label) { const ticket = revision; try { await copyDesktopText(value); if (current() && ticket === revision) notice.value = `${label}已复制` } catch (failure) { if (current() && ticket === revision) error.value = failure.message } }
async function enableNotifications() { const ticket = revision, activeTicket = activation; try { const result = await requestDesktopNotifications(); if (current() && props.active && activeTicket === activation && ticket === revision) { permission.value = result; if (result === 'granted') toggleNotifications(true) } } catch { if (current()) error.value = '浏览器未能开启通知，请检查网站权限' } }
function toggleNotifications(value) { if (!current() || !props.active) return; if (setNotificationsEnabled(owner, value)) { notifyEnabled.value = value; notice.value = value ? '新消息提醒已开启' : '新消息提醒已关闭'; window.dispatchEvent(new Event('linkx:desktop-notifications-changed')) } else error.value = '浏览器无法保存设置，请检查隐私模式或存储权限' }
async function tapVersion() { if (reveal()) { await config.initializeRuntimeOrigin().catch(() => {}); if (!current() || panel.value !== 'about') return; try { line.value = new URL(config.getBusinessUrl()).origin } catch { line.value = '' }; lineVisible.value = true } }
async function confirmExit(clearSettings) {
  if (busy.value || !current()) return
  const activeTicket = activation
  const confirmed = await uni.showModal({ title: clearSettings ? '清除本机设置并退出' : '退出登录', content: clearSettings ? '将清除当前账号在此浏览器的草稿、最近访问和通知偏好，并退出登录。服务器上的聊天记录不会删除。' : '确定退出当前账号吗？', confirmText: '退出' })
  if (!confirmed.confirm || !current() || !props.active || activeTicket !== activation) return
  await mutate(async () => {
    await completeDesktopSignOut({
      current,
      revoke: () => api.post('/front/api/logout', {}),
      disconnect: logoutSDK,
      clearLocal: () => {
        if (clearSettings) {
          try { localStorage.removeItem(`LinkxDesktopNotificationsV1:${encodeURIComponent(owner)}`); localStorage.removeItem(`linkx.desktop.drafts.v1:${encodeURIComponent(owner)}`); localStorage.removeItem(`linkx.desktop.browser-recents.v1:${encodeURIComponent(owner)}`) } catch {}
          uni.$emit('linkx:desktop-clear-drafts', { owner })
        }
        clearAuth(); useUserStore().resetUserState(); useConversationStore().resetConversationState(); useMessageStore().resetMessageState(); useContactStore().resetContactState()
        emit('signed-out')
      },
      finish: ({ serverConfirmed }) => {
        try { sessionStorage.setItem('linkx.desktop.signed-out', serverConfirmed ? 'confirmed' : 'local-only') } catch {}
        rememberDesktopClient()
        // Even when SDK logout times out, it cannot later clear a new login.
        const next = new URL(window.location.href); next.hash = DESKTOP_ENTRY
        window.location.replace(next.href)
        window.location.reload()
      },
    })
  })
}
</script>
<style scoped>
.pc-account-layout{display:grid;grid-template-columns:190px minmax(0,780px);gap:32px;align-items:start}.pc-account-nav{display:flex;flex-direction:column;gap:4px}.pc-account-person{display:flex;align-items:center;gap:10px;margin-bottom:18px;min-width:0}.pc-account-person strong{overflow-wrap:anywhere}.pc-account-person img,.pc-account-person .pc-account-avatar{width:38px;height:38px;border-radius:12px;flex-shrink:0}.pc-account-avatar{display:grid;place-items:center;background:#eaf0ff;color:var(--pc-blue);font-size:22px}.pc-workspace .pc-account-nav button{border:0;background:transparent;justify-content:flex-start;min-height:42px}.pc-workspace .pc-account-nav button.selected{background:#eaf0ff;color:var(--pc-blue);font-weight:600}.pc-account-content{min-width:0}.pc-account-form{display:flex;flex-direction:column;align-items:flex-start;gap:20px}.pc-account-form>label,.pc-form-columns label{display:flex;flex-direction:column;gap:8px;width:100%;font-weight:500}.pc-account-form input:not([type=checkbox]),.pc-account-form textarea,.pc-account-form select{width:100%;max-width:100%;font-weight:400}.pc-account-form textarea{padding:12px;resize:vertical}.pc-account-form select{min-height:42px;padding:8px 12px}.pc-form-columns{display:grid;grid-template-columns:1fr 1fr;gap:16px;width:100%}.pc-account-form .pc-check-row{flex-direction:row;align-items:center;gap:10px}.pc-check-row input{width:18px;height:18px;accent-color:var(--pc-blue)}.pc-avatar-edit{display:flex;flex-wrap:wrap;align-items:center;gap:14px}.pc-avatar-edit img,.pc-avatar-edit .pc-account-avatar{width:64px;height:64px;border-radius:18px}.pc-file-label{display:flex;flex-direction:column;gap:8px;color:var(--pc-blue);font-size:13px}.pc-file-label input{font-size:12px;max-width:220px}.pc-account-stack{display:flex;flex-direction:column;gap:20px}.pc-account-notice{color:#176a48;padding:12px 16px;background:#edf8f1;border-radius:8px;margin-bottom:16px!important}.pc-invite-code{font-size:28px;font-weight:600;letter-spacing:2px;padding:20px 0}.pc-invite-metrics{display:grid;grid-template-columns:repeat(4,1fr);gap:12px}.pc-invite-metrics>div{padding:18px;border:1px solid var(--pc-line);border-radius:10px;display:flex;flex-direction:column;gap:6px}.pc-invite-metrics strong{font-size:24px}.pc-invite-metrics span{color:var(--pc-muted);font-size:12px}.pc-invite-record{display:flex;align-items:center;justify-content:space-between;gap:14px;padding:16px 0;border-bottom:1px solid var(--pc-line)}.pc-invite-record:last-child{border-bottom:0}.pc-invite-record time{font-size:12px;color:var(--pc-muted);flex-shrink:0}.pc-invite-trend{display:flex;gap:16px;height:160px;margin-top:22px}.pc-invite-trend>div{flex:1;text-align:center;display:flex;flex-direction:column;align-items:center;gap:8px}.pc-trend-track{flex:1;min-height:0;width:100%;max-width:34px;background:#f1f4f9;display:flex;align-items:flex-end;border-radius:5px;overflow:hidden}.pc-trend-track span{width:100%;background:var(--pc-blue)}details{border-bottom:1px solid var(--pc-line);padding:16px 0}summary{cursor:pointer;font-weight:500}details p{color:var(--pc-muted);line-height:1.8;padding-top:8px}.pc-about-logo{width:150px;object-fit:contain!important}.pc-version{border:0!important;color:var(--pc-muted)!important;padding:0!important;min-height:40px}.pc-account-content .pc-status{overflow-wrap:anywhere}@media(max-width:1000px){.pc-account-layout{grid-template-columns:155px minmax(0,1fr);gap:20px}.pc-invite-metrics{grid-template-columns:1fr 1fr}}@media(max-width:700px){.pc-account-layout{grid-template-columns:1fr}.pc-account-nav{display:grid;grid-template-columns:repeat(3,1fr)}.pc-account-person{grid-column:1/-1}.pc-form-columns{grid-template-columns:1fr}.pc-panel{padding:18px}.pc-invite-record{flex-wrap:wrap}}
</style>
