<template>
  <div class="pc-relations-mask" @click.self="close" @keydown="keydown">
    <section ref="panel" class="pc-relations" role="dialog" aria-modal="true" aria-labelledby="pc-relations-title" tabindex="-1">
      <header class="pc-relations-head"><div><p>{{ mode === 'applications' ? '联系人与群聊' : mode === 'single' ? '会话偏好' : state?.name || '群聊' }}</p><h2 id="pc-relations-title">{{ title }}</h2></div><button class="pc-relations-close" aria-label="关闭管理面板" :disabled="writing" @click="close">×</button></header>
      <nav v-if="mode === 'applications'" class="pc-relations-tabs" aria-label="申请分类"><button :disabled="busy" :class="{ selected: applicationKind === 'friend' }" @click="switchApplication('friend')">好友申请</button><button :disabled="busy" :class="{ selected: applicationKind === 'group' }" @click="switchApplication('group')">入群申请</button></nav>
      <nav v-else-if="mode === 'group'" class="pc-relations-tabs" aria-label="群聊管理分类"><button v-for="item in sections" :key="item.key" :disabled="busy" :class="{ selected: section === item.key }" @click="switchSection(item.key)">{{ item.label }}</button></nav>
      <div class="pc-relations-body" :aria-busy="busy">
        <p v-if="error" class="pc-relations-error" role="alert">{{ error }} <button :disabled="busy" @click="load">重新加载</button></p>
        <p v-if="notice" class="pc-relations-notice" role="status">{{ notice }}</p>
        <p v-if="loading" class="pc-relations-empty" role="status">正在获取最新资料…</p>
        <template v-else-if="mode === 'applications'">
          <div class="pc-relations-toolbar"><div><button :disabled="busy" :class="{ selected: direction === 'received' }" @click="switchDirection('received')">收到的</button><button :disabled="busy" :class="{ selected: direction === 'sent' }" @click="switchDirection('sent')">我发出的</button></div><button :disabled="busy" @click="load">刷新</button></div>
          <p v-if="!applications.length && !error" class="pc-relations-empty">暂无{{ direction === 'received' ? '收到的' : '发出的' }}申请</p>
          <article v-for="item in applications" :key="applicationKey(item, applicationKind)" class="pc-relations-request"><div class="pc-relations-avatar">{{ initial(applicationName(item)) }}</div><div class="pc-relations-grow"><h3>{{ applicationName(item) }}</h3><p v-if="applicationKind === 'group'">申请加入 {{ item.groupName || '群聊' }}</p><p class="pc-relations-reason">{{ item.reqMsg || '希望与你建立联系' }}</p><small>{{ applicationTime(item) }}</small></div><div class="pc-relations-request-actions"><template v-if="direction === 'received' && Number(item.handleResult) === 0"><button :disabled="busy" @click="prepareApplication(item, false)">拒绝</button><button class="pc-relations-primary" :disabled="busy" @click="prepareApplication(item, true)">同意</button></template><span v-else>{{ Number(item.handleResult) === 0 ? '等待处理' : Number(item.handleResult) === 1 ? '已同意' : '已拒绝' }}</span></div></article>
          <button v-if="applicationMore" class="pc-relations-wide" :disabled="busy" @click="moreApplications">加载更多申请</button>
        </template>
        <template v-else-if="mode === 'single' && conversation">
          <div class="pc-relations-person"><div class="pc-relations-avatar">{{ initial(conversation.showName || '联系人') }}</div><h3>{{ conversation.showName || '联系人' }}</h3><button :disabled="busy" @click="emit('profile', { id: conversation.userID })">查看资料</button></div>
          <div class="pc-relations-row"><div><h3>置顶聊天</h3><p>固定在消息列表上方</p></div><input aria-label="置顶聊天" type="checkbox" :checked="conversation.isPinned" :disabled="busy" @change="requestConversationSetting('pin', $event)" /></div>
          <div class="pc-relations-row"><div><h3>消息免打扰</h3><p>仍接收消息，但不发出通知提醒</p></div><input aria-label="消息免打扰" type="checkbox" :checked="Number(conversation.recvMsgOpt) === 2" :disabled="busy" @change="requestConversationSetting('mute', $event)" /></div>
          <div class="pc-relations-danger-zone"><button :disabled="busy" @click="prepare('clear')">清空聊天记录</button><button :disabled="busy" @click="prepare('removeConversation')">移除会话</button></div>
        </template>
        <template v-else-if="state">
          <template v-if="section === 'info'">
            <div class="pc-relations-summary"><div class="pc-relations-avatar"><img v-if="avatarPreview || safeImage(state.avatar)" :src="avatarPreview || safeImage(state.avatar)" alt="群头像" /><span v-else>{{ initial(state.name) }}</span></div><div><h3>{{ state.name }}</h3><p>{{ state.page.total }} 位成员 · {{ roleLabel(state.role) }}</p></div></div>
            <div v-if="state.role >= 60" class="pc-relations-avatar-editor"><label>更换群头像<input type="file" accept="image/jpeg,image/png,image/gif,image/webp" aria-label="选择群头像" :disabled="busy" @change="chooseAvatar" /></label><template v-if="avatarFile"><span>{{ avatarFile.name }}</span><button :disabled="busy" @click="uploadAvatar">保存头像</button><button :disabled="busy" @click="clearAvatar">取消</button></template><small v-else>支持 JPG、PNG、GIF、WebP，最大 5 MB</small></div>
            <form class="pc-relations-form" @submit.prevent="save('nickname', draft.nickname)"><label>我在本群的昵称<input v-model="draft.nickname" maxlength="32" :disabled="busy" placeholder="设置群内使用的昵称" /></label><button :disabled="busy || draft.nickname === state.nickname">保存昵称</button></form>
            <form v-if="state.role >= 60" class="pc-relations-form" @submit.prevent="save('name', draft.name)"><label>群名称<input v-model="draft.name" maxlength="64" :disabled="busy" /></label><button :disabled="busy || !draft.name.trim() || draft.name === state.name">保存名称</button></form>
            <form class="pc-relations-form pc-relations-vertical" @submit.prevent="save('announcement', draft.announcement)"><label>群公告<textarea v-model="draft.announcement" rows="5" maxlength="2000" :disabled="busy || state.role < 60" placeholder="暂无群公告" /></label><div v-if="state.role >= 60"><small>{{ draft.announcement.length }}/2000</small><button :disabled="busy || draft.announcement === state.announcement">保存公告</button></div></form>
            <p class="pc-relations-help">资料更改会同步给群成员。管理权限以提交时的最新群身份为准。</p>
          </template>
          <template v-else-if="section === 'members'">
            <div class="pc-relations-toolbar"><input v-model="query" placeholder="搜索已加载的群内昵称" aria-label="搜索已加载的群成员" :disabled="busy" /><span>{{ members.length }}/{{ state.page.total }}</span></div>
            <p class="pc-relations-help">当前搜索范围为已加载的 {{ members.length }} 位成员。{{ memberPage < state.page.lastPage ? '查找更多成员，请先点击下方“加载更多成员”。' : '已加载全部成员。' }}</p>
            <p v-if="state.restricted" class="pc-relations-help">群内身份保护已开启，只显示群昵称，不提供个人资料入口。</p>
            <article v-for="member in filteredMembers" :key="member.id" class="pc-relations-member"><div class="pc-relations-avatar">{{ initial(member.name) }}</div><div class="pc-relations-grow"><button class="pc-relations-name" :disabled="busy || !member.canProfile" @click="openMember(member)">{{ member.name }}{{ member.id === owner ? '（我）' : '' }}</button><p>{{ roleLabel(member.role) }}{{ member.muted ? ' · 已禁言' : '' }}</p></div><div v-if="member.id !== owner" class="pc-relations-member-actions"><template v-if="state.role >= 60 && member.role < state.role"><select v-if="!member.muted" aria-label="选择禁言时长" :disabled="busy" :value="''" @change="prepare('mute', member, Number($event.target.value)); $event.target.value = ''"><option disabled value="">禁言…</option><option value="600">10 分钟</option><option value="3600">1 小时</option><option value="86400">24 小时</option></select><button v-else :disabled="busy" @click="prepare('mute', member, 0)">解除禁言</button><button class="pc-relations-danger" :disabled="busy" @click="prepare('remove', member)">移出</button></template><template v-if="state.role === 100 && member.role < 100"><button :disabled="busy" @click="prepare('admin', member, member.role !== 60)">{{ member.role === 60 ? '取消管理' : '设为管理' }}</button><button :disabled="busy" @click="prepare('transfer', member)">转让群主</button></template></div></article>
            <p v-if="!filteredMembers.length" class="pc-relations-empty">没有匹配的群成员</p><button v-if="memberPage < state.page.lastPage" class="pc-relations-wide" :disabled="busy" @click="moreMembers">加载更多成员</button>
          </template>
          <template v-else-if="section === 'invite'">
            <div class="pc-relations-code"><div><h3>群邀请码</h3><p>好友可以在“通过邀请码加群”中输入</p><strong>{{ inviteCode || '尚未加载' }}</strong></div><button :disabled="busy" @click="copyCode">{{ inviteCode ? '复制邀请码' : '获取邀请码' }}</button></div>
            <h3 class="pc-relations-section-title">邀请好友</h3><form class="pc-relations-toolbar" @submit.prevent="findInvite"><input v-model="inviteQuery" placeholder="好友姓名，或完整账号精确查找" aria-label="查找邀请成员" maxlength="64" :disabled="busy" /><button :disabled="busy" type="submit">查找</button><button :disabled="busy" type="button" @click="loadCandidates">我的好友</button></form>
            <p class="pc-relations-help">每次最多选择 50 人。邀请失败时会保留失败项，不重复邀请已成功的成员。</p>
            <div class="pc-relations-candidates"><label v-for="person in candidates" :key="person.id"><input v-model="chosen" type="checkbox" :value="person.id" :disabled="busy || (chosen.length >= 50 && !chosen.includes(person.id))" /><span class="pc-relations-avatar">{{ initial(person.name) }}</span><span>{{ person.name }}</span></label></div><p v-if="!candidates.length" class="pc-relations-empty">暂无可邀请的人</p>
            <button class="pc-relations-primary pc-relations-wide" :disabled="busy || !chosen.length" @click="prepare('invite')">邀请 {{ chosen.length }} 人</button><p v-for="failure in inviteFailures" :key="failure.id" class="pc-relations-error">{{ failure.name }}：{{ failure.error }}</p>
          </template>
          <template v-else-if="section === 'settings'">
            <template v-if="conversation"><div class="pc-relations-row"><div><h3>置顶聊天</h3><p>固定在消息列表上方</p></div><input type="checkbox" aria-label="置顶聊天" :checked="conversation.isPinned" :disabled="busy" @change="requestConversationSetting('pin', $event)" /></div><div class="pc-relations-row"><div><h3>消息免打扰</h3><p>仍接收消息，但不发出通知提醒</p></div><input type="checkbox" aria-label="消息免打扰" :checked="Number(conversation.recvMsgOpt) === 2" :disabled="busy" @change="requestConversationSetting('mute', $event)" /></div></template>
            <template v-if="state.role >= 60"><div class="pc-relations-row"><div><h3>进群方式</h3><p>控制新的入群申请</p></div><select aria-label="进群方式" :value="state.joinMode" :disabled="busy" @change="prepareRule('join', $event)"><option :value="0">允许直接加入</option><option :value="1">需要管理员审核</option><option :value="2">禁止主动申请</option></select></div><div class="pc-relations-row"><div><h3>禁止群内直接添加好友</h3><p>隐藏群内身份及资料入口；完整账号仍可精确搜索</p></div><input type="checkbox" aria-label="禁止群内直接添加好友" :checked="state.restricted" :disabled="busy" @change="prepareRule('discovery', $event)" /></div><div class="pc-relations-row"><div><h3>全员禁言</h3><p>开启后只有群主和管理员可发言</p></div><input type="checkbox" aria-label="全员禁言" :checked="state.muted" :disabled="busy" @change="prepareRule('allMute', $event)" /></div><button :disabled="busy" @click="openApplications">查看入群申请</button></template>
            <div class="pc-relations-danger-zone"><button :disabled="busy || !conversation" @click="prepare('clear')">清空聊天记录</button><button :disabled="busy || !conversation" @click="prepare('removeConversation')">移除会话</button><button class="pc-relations-danger" :disabled="busy" @click="prepare(state.role === 100 ? 'dissolve' : 'quit')">{{ state.role === 100 ? '解散群聊' : '退出群聊' }}</button></div>
          </template>
        </template>
      </div>
      <div v-if="confirmation" class="pc-relations-confirm" role="alertdialog" aria-modal="true" aria-labelledby="pc-relations-confirm-title"><h3 id="pc-relations-confirm-title">{{ confirmation.title }}</h3><p>{{ confirmation.description }}</p><label v-if="confirmation.typed">请输入群名称确认<input ref="confirmationInput" v-model="confirmation.input" :placeholder="state.name" :disabled="writing" /></label><label v-else class="pc-relations-ack"><input ref="confirmationInput" v-model="confirmation.accepted" type="checkbox" :disabled="writing" />我已了解此操作的影响</label><p v-if="confirmation.error" class="pc-relations-error" role="alert">{{ confirmation.error }}</p><div><button :disabled="writing" @click="cancelConfirmation">取消</button><button class="pc-relations-primary" :disabled="writing || (confirmation.typed ? confirmation.input !== state.name : !confirmation.accepted)" @click="confirm">{{ writing ? '处理中…' : '确认' }}</button></div></div>
    </section>
  </div>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, ref, watch } from 'vue'
import * as sdk from '../../composables/useIMSDK.js'
import config from '../../config/index.js'
import { createDesktopBusinessClient } from '../services/desktopBusiness.js'
import { getAuthoritativeGroupMembership } from '../../api/openim.js'
import { getBusinessToken, getAuthSessionID, getIMUserID, getHiddenCustomerServiceUserIDs } from '../../utils/storage.js'
import { createContactManagement, createManagementBusiness, applicationKey, managementError } from '../services/desktopContactManagement.js'
const props = defineProps({ route: { type: Object, required: true }, active: { type: Boolean, default: true } })
const emit = defineEmits(['close', 'profile', 'changed'])
const panel = ref(null); const confirmationInput = ref(null)
const mode = ref('group'); const section = ref('info'); const state = ref(null); const conversation = ref(null)
const loading = ref(false); const writing = ref(false); const busy = computed(() => loading.value || writing.value)
const error = ref(''); const notice = ref(''); const owner = ref(''); const members = ref([]); const memberPage = ref(1); const query = ref('')
const draft = ref({ name: '', nickname: '', announcement: '' }); const confirmation = ref(null)
const inviteCode = ref(''); const inviteQuery = ref(''); const candidates = ref([]); const chosen = ref([]); const inviteFailures = ref([])
const applicationKind = ref('friend'); const direction = ref('received'); const applications = ref([]); const applicationMore = ref(false); let applicationOffset = 0
const avatarFile = ref(null); const avatarPreview = ref('')
let sequence = 0; let alive = true; let service; let business; let returnFocus; let confirmFocus; let sessionOwner = ''
const sections = [{ key: 'info', label: '资料' }, { key: 'members', label: '成员' }, { key: 'invite', label: '邀请' }, { key: 'settings', label: '设置' }]
const title = computed(() => mode.value === 'applications' ? '新的申请' : mode.value === 'single' ? '聊天设置' : sections.find((item) => item.key === section.value)?.label || '群聊管理')
const filteredMembers = computed(() => members.value.filter((item) => item.name.toLocaleLowerCase().includes(query.value.trim().toLocaleLowerCase())))
const groupID = computed(() => String(props.route?.params?.groupID || props.route?.params?.group_id || props.route?.params?.conversation?.groupID || ''))
const initial = (text) => [...String(text || 'L')][0]
const roleLabel = (role) => ({ 100: '群主', 60: '管理员', 20: '成员' })[role] || '成员'
function applicationName(item) { return String(applicationKind.value === 'friend' ? direction.value === 'sent' ? item.toNickname || 'LINKX 用户' : item.fromNickname || 'LINKX 用户' : direction.value === 'sent' ? item.groupName || '群聊' : item.nickname || '群成员') }
function applicationTime(item) { const raw = Number(item.reqTime || item.createTime || 0); if (!raw) return ''; const value = new Date(raw < 1e12 ? raw * 1000 : raw); return Number.isNaN(value.getTime()) ? '' : value.toLocaleString('zh-CN', { hour12: false }) }
function valid(version) { return alive && props.active && version === sequence && owner.value === String(getIMUserID() || '') && sessionOwner === getAuthSessionID() }
function close() { if (writing.value) return; service?.dispose(); business?.dispose(); clearAvatar(); sequence += 1; emit('close'); nextTick(() => { if (returnFocus?.isConnected) returnFocus.focus() }) }
function safeImage(value) { return /^(https?:\/\/|\/(?!\/))/i.test(String(value || '')) ? value : '' }
function clearAvatar() { if (avatarPreview.value) URL.revokeObjectURL(avatarPreview.value); avatarPreview.value = ''; avatarFile.value = null }
function chooseAvatar(event) {
  const file = event.target.files?.[0]; event.target.value = ''; if (!file || busy.value) return
  clearAvatar(); error.value = ''
  if (!['image/jpeg', 'image/png', 'image/gif', 'image/webp'].includes(file.type) || file.size <= 0 || file.size > 5 * 1024 * 1024) { error.value = '请选择不超过 5 MB 的 JPG、PNG、GIF 或 WebP 图片'; return }
  avatarFile.value = file; avatarPreview.value = URL.createObjectURL(file)
}
function uploadAvatar() { const file = avatarFile.value; if (!file) return; return run(async (current) => { const result = await service.avatar(groupID.value, file); if (!current()) return; emit('changed', result); state.value.avatar = result.avatar; clearAvatar(); notice.value = '群头像已更新' }, true) }
function keydown(event) {
  if (event.isComposing) return
  if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); if (confirmation.value) cancelConfirmation(); else close(); return }
  if (event.key !== 'Tab') return
  const root = confirmation.value ? panel.value?.querySelector('.pc-relations-confirm') : panel.value
  const items = [...(root?.querySelectorAll('button:not(:disabled),input:not(:disabled),textarea:not(:disabled),select:not(:disabled),[tabindex="0"]') || [])].filter((item) => item.getClientRects().length)
  if (!items.length) { event.preventDefault(); return }
  const first = items[0]; const last = items[items.length - 1]
  if (!items.includes(document.activeElement) || (event.shiftKey ? document.activeElement === first : document.activeElement === last)) { event.preventDefault(); (event.shiftKey ? last : first).focus() }
}
async function run(task, write = false) {
  if (busy.value || !props.active) return
  const version = sequence; (write ? writing : loading).value = true; error.value = ''; notice.value = ''
  try { await task(() => valid(version)) } catch (cause) { if (valid(version)) { if (confirmation.value) confirmation.value.error = managementError(cause); else error.value = managementError(cause) } }
  finally { if (valid(version)) (write ? writing : loading).value = false }
}
async function fetchGroup(current) {
  const result = await service.group(groupID.value); if (!current()) return
  state.value = result; members.value = result.page.items; memberPage.value = 1
  draft.value = { name: result.name, nickname: result.nickname, announcement: result.announcement }
  const target = props.route.params.conversation || { groupID: groupID.value }
  const fresh = await service.conversation(target); if (current()) conversation.value = fresh
}
async function fetchApplications(current, append = false) {
  const result = await service.applications(applicationKind.value, direction.value, append ? applicationOffset : 0)
  if (!current()) return
  const map = new Map((append ? applications.value : []).map((item) => [applicationKey(item, applicationKind.value), item]))
  result.items.forEach((item) => map.set(applicationKey(item, applicationKind.value), item))
  const time = (item) => { const value = Number(item.reqTime || item.createTime || 0); return value < 1e12 ? value * 1000 : value }
  applications.value = [...map.values()].sort((a, b) => Number(Number(b.handleResult) === 0) - Number(Number(a.handleResult) === 0) || time(b) - time(a))
  applicationMore.value = result.more; applicationOffset = result.next
}
function load() { return run(async (current) => { if (mode.value === 'applications') await fetchApplications(current); else if (mode.value === 'single') { const result = await service.conversation(props.route.params.conversation || { userID: props.route.params.userID || props.route.params.user_id }); if (current()) conversation.value = result } else { await fetchGroup(current); if (current() && section.value === 'invite') await fetchCandidates(current) } }) }
function switchApplication(value) { if (busy.value) return; applicationKind.value = value; applications.value = []; void load() }
function switchDirection(value) { if (busy.value) return; direction.value = value; applications.value = []; void load() }
function switchSection(value) { if (busy.value) return; section.value = value; if (value === 'invite' && !candidates.value.length) void loadCandidates() }
function moreApplications() { return run((current) => fetchApplications(current, true)) }
function moreMembers() { return run(async (current) => { const data = await service.members(groupID.value, memberPage.value + 1); if (!current()) return; if (data.restricted !== state.value.restricted) { await fetchGroup(current); notice.value = '群内隐私设置已变化，已重新加载成员'; return } members.value = [...new Map([...members.value, ...data.items].map((item) => [item.id, item])).values()]; memberPage.value = data.page; state.value.page.lastPage = data.lastPage; state.value.page.total = data.total }) }
async function fetchCandidates(current, queryValue = '') { const result = await service.inviteCandidates(groupID.value, queryValue); if (current()) { const existing = new Set(members.value.map((item) => item.id)); candidates.value = result.filter((item) => !existing.has(item.id)); chosen.value = []; inviteFailures.value = [] } }
function loadCandidates() { inviteQuery.value = ''; return run((current) => fetchCandidates(current)) }
function findInvite() { return run((current) => fetchCandidates(current, inviteQuery.value)) }
function copyCode() { return run(async (current) => { const code = await service.inviteCode(groupID.value); if (!current()) return; inviteCode.value = code; if (!navigator.clipboard?.writeText) { error.value = '浏览器无法自动复制，请选中邀请码手动复制'; return } await navigator.clipboard.writeText(code); if (current()) notice.value = '群邀请码已复制' }) }
function openMember(member) { return run(async (current) => { await service.profile(member.id, groupID.value); if (current()) emit('profile', { id: member.id, sourceGroupID: groupID.value, name: member.name }) }) }
function openApplications() { if (busy.value) return; mode.value = 'applications'; applicationKind.value = 'group'; applications.value = []; void load() }
function save(action, value) { return run(async (current) => { const result = await service.groupAction(groupID.value, action, value); if (!current()) return; emit('changed', result); await fetchGroup(current); if (current()) notice.value = '已保存' }, true) }
function setConversation(action, value) { return run(async (current) => { const result = await service.conversationAction(conversation.value, action, value); if (current()) { conversation.value = { ...conversation.value, ...result.patch }; emit('changed', result); notice.value = '会话设置已保存' } }, true) }
function requestConversationSetting(action, event) {
  const next = event.target.checked
  event.target.checked = action === 'pin' ? Boolean(conversation.value?.isPinned) : Number(conversation.value?.recvMsgOpt) === 2
  return setConversation(action, next)
}
function prepareRule(action, event) {
  const next = action === 'join' ? Number(event.target.value) : event.target.checked
  if (action === 'join') event.target.value = String(state.value.joinMode)
  else event.target.checked = action === 'discovery' ? state.value.restricted : state.value.muted
  prepare(action, null, next)
}
function prepareApplication(item, accept) { if (busy.value) return; prepare('application', item, accept) }
function prepare(action, member = null, value) {
  if (busy.value) return
  confirmFocus = document.activeElement
  const names = { application: value ? '同意申请' : '拒绝申请', clear: '清空聊天记录', removeConversation: '移除会话', dissolve: '解散群聊', quit: '退出群聊', transfer: '转让群主', admin: value ? '设置管理员' : '取消管理员', mute: value ? '禁言成员' : '解除禁言', remove: '移出成员', join: '修改进群方式', discovery: '修改群内身份保护', allMute: value ? '开启全员禁言' : '关闭全员禁言', invite: '邀请成员' }
  const description = { clear: '清空当前会话的聊天记录。此操作无法在此页面撤销。', removeConversation: '移除会话并删除它的聊天记录，不会解除好友关系或退出群聊。', dissolve: '解散后所有成员都将退出群聊，此操作不可撤销。', quit: '退出后不能继续在群内发消息。如需再次加入，需要重新申请。', transfer: `将群主转让给 ${member?.name || '该成员'}。转让后你将成为普通成员。`, remove: `将 ${member?.name || '该成员'} 移出群聊，对方将不能继续发消息。`, invite: `邀请所选 ${chosen.value.length} 人加入此群。请确认名单。` }[action] || `确认${names[action]}${member?.name ? `：${member.name}` : ''}？`
  confirmation.value = { action, member, value, title: names[action] || '确认操作', description, typed: ['dissolve', 'transfer'].includes(action), input: '', accepted: false, error: '' }
  nextTick(() => confirmationInput.value?.focus())
}
function cancelConfirmation() { if (writing.value) return; confirmation.value = null; nextTick(() => { if (confirmFocus?.isConnected) confirmFocus.focus() }) }
function confirm() {
  const item = confirmation.value
  if (!item || (item.typed ? item.input !== state.value.name : !item.accepted)) return
  return run(async (current) => {
    if (item.action === 'application') { const result = await service.handleApplication(applicationKind.value, item.member, item.value); if (!current()) return; item.member.handleResult = result.handleResult; notice.value = result.syncPending ? '申请已同意，成员资料正在同步，可稍后刷新' : item.value ? '已同意申请' : '已拒绝申请'; emit('changed', { kind: 'applications', applicationKind: applicationKind.value, application: { ...item.member }, handleResult: result.handleResult }) }
    else if (item.action === 'invite') { const result = await service.invite(groupID.value, candidates.value.filter((person) => chosen.value.includes(person.id))); if (!current()) return; inviteFailures.value = result.filter((entry) => !entry.ok); chosen.value = inviteFailures.value.map((entry) => entry.id); notice.value = `已邀请 ${result.filter((entry) => entry.ok).length} 人${inviteFailures.value.length ? `，${inviteFailures.value.length} 人未完成` : ''}`; emit('changed', { kind: 'group', groupID: groupID.value }); await fetchGroup(current) }
    else if (item.action === 'clear' || item.action === 'removeConversation') { const result = await service.conversationAction(conversation.value, item.action === 'clear' ? 'clear' : 'remove'); if (!current()) return; emit('changed', result); notice.value = item.action === 'clear' ? '聊天记录已清空' : '会话已移除'; if (item.action === 'removeConversation') { confirmation.value = null; writing.value = false; close(); return } }
    else { const result = await service.groupAction(groupID.value, item.action, item.value, item.member?.id); if (!current()) return; emit('changed', result); if (['left', 'dismissed'].includes(result.kind)) { confirmation.value = null; writing.value = false; close(); return } await fetchGroup(current); if (current()) notice.value = '操作已完成' }
    if (current()) { confirmation.value = null; nextTick(() => { if (confirmFocus?.isConnected) confirmFocus.focus(); else panel.value?.focus() }) }
  }, true)
}
watch(() => [props.route, props.active], async () => {
  service?.dispose(); business?.dispose(); clearAvatar(); sequence += 1; loading.value = false; writing.value = false; confirmation.value = null
  state.value = null; conversation.value = null; applications.value = []; members.value = []; candidates.value = []; chosen.value = []; inviteFailures.value = []; inviteCode.value = ''; error.value = ''; notice.value = ''; query.value = ''
  if (!props.active) return
  owner.value = String(getIMUserID() || ''); const version = sequence; const session = getAuthSessionID(); sessionOwner = session; returnFocus = document.activeElement
  business = createDesktopBusinessClient({ getIdentity: () => valid(version) && getIMUserID() ? `${getIMUserID()}|${getAuthSessionID()}|${sequence}` : '', getToken: getBusinessToken, initialize: () => config.initializeRuntimeOrigin(), getOrigin: () => config.getBusinessUrl() })
  service = createContactManagement({ sdk, api: createManagementBusiness(business), getOwner: getIMUserID, getContext: () => `${sequence}|${getAuthSessionID()}`, current: () => valid(version) && session === getAuthSessionID(), getMembership: getAuthoritativeGroupMembership, hiddenIDs: getHiddenCustomerServiceUserIDs })
  const path = props.route.path || ''; const params = props.route.params || {}
  mode.value = path.includes('applicationList') ? 'applications' : path.includes('singleSettings') ? 'single' : 'group'
  applicationKind.value = params.tab === 'group' ? 'group' : 'friend'; direction.value = 'received'
  section.value = path.includes('groupMembers') ? params.mode === 'invite' ? 'invite' : 'members' : path.includes('groupQr') ? 'invite' : path.includes('groupSettings') || path.includes('groupManage') ? 'settings' : 'info'
  void load(); await nextTick(); if (valid(version)) panel.value?.focus()
}, { immediate: true })
onBeforeUnmount(() => { alive = false; sequence += 1; service?.dispose(); business?.dispose(); clearAvatar() })
</script>

<style scoped>
.pc-relations-avatar img{width:100%;height:100%;object-fit:cover;border-radius:inherit}.pc-relations-avatar-editor{display:flex;flex-wrap:wrap;align-items:center;gap:10px;margin:16px 0 24px;font-size:12px}.pc-relations-avatar-editor label{position:relative;display:inline-flex;align-items:center;min-height:36px;padding:7px 12px;border:1px solid var(--pc-line,#e5eaf1);border-radius:8px;cursor:pointer}.pc-relations-avatar-editor input[type=file]{position:absolute;inset:0;width:100%;height:100%;opacity:0;cursor:pointer}.pc-relations-avatar-editor>span{max-width:220px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.pc-relations-mask{position:fixed;inset:0;z-index:2600;display:flex;align-items:center;justify-content:center;padding:24px;background:rgba(15,29,50,.3);font-family:var(--linkx-font-sans);color:var(--pc-ink,#14213a)}.pc-relations{position:relative;display:flex;flex-direction:column;width:820px;max-width:100%;max-height:calc(100dvh - 48px);min-height:420px;border-radius:16px;border:1px solid var(--pc-line,#e5eaf1);background:#fff;outline:none;overflow:hidden}.pc-relations *{box-sizing:border-box}.pc-relations h2,.pc-relations h3,.pc-relations p{margin:0}.pc-relations button,.pc-relations input,.pc-relations select,.pc-relations textarea{font-family:var(--linkx-font-sans);font-size:13px}.pc-relations button{width:auto;min-height:36px;margin:0;padding:7px 12px;border:1px solid var(--pc-line,#e5eaf1);border-radius:8px;color:var(--pc-ink,#14213a);background:#fff;line-height:1.4;cursor:pointer}.pc-relations button::after{border:0}.pc-relations button:disabled,.pc-relations input:disabled,.pc-relations select:disabled{opacity:.48;cursor:not-allowed}.pc-relations button:hover:not(:disabled){background:#f0f5ff}.pc-relations :focus-visible{outline:2px solid var(--pc-blue,#165dff);outline-offset:3px}.pc-relations input:not([type=checkbox]),.pc-relations textarea,.pc-relations select{width:100%;min-width:0;border:1px solid var(--pc-line,#e5eaf1);border-radius:8px;padding:10px 12px;background:#fff;color:inherit}.pc-relations input[type=checkbox]{width:17px;height:17px;min-height:17px;flex:none;accent-color:var(--pc-blue,#165dff)}.pc-relations-head{display:flex;justify-content:space-between;align-items:center;padding:23px 28px;border-bottom:1px solid var(--pc-line,#e5eaf1)}.pc-relations-head p{max-width:620px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:var(--pc-muted,#65758b);font-size:12px;margin-bottom:5px}.pc-relations-head h2{font-size:21px;font-weight:600}.pc-relations .pc-relations-close{width:34px;height:34px;min-height:34px;border:0;padding:0;font-size:26px;color:var(--pc-muted,#65758b)}.pc-relations-tabs{display:flex;gap:20px;padding:12px 28px 0;border-bottom:1px solid var(--pc-line,#e5eaf1)}.pc-relations-tabs button{border:0;border-bottom:2px solid transparent;border-radius:0;padding:9px 3px;color:var(--pc-muted,#65758b)}.pc-relations-tabs button.selected{color:var(--pc-blue,#165dff);border-bottom-color:var(--pc-blue,#165dff)}.pc-relations-body{min-height:0;overflow:auto;padding:24px 28px 30px;overscroll-behavior:contain}.pc-relations-error,.pc-relations-notice{padding:10px 13px!important;margin:0 0 16px!important;border-radius:8px;font-size:13px;overflow-wrap:anywhere;line-height:1.6}.pc-relations-error{color:#a52a3e;background:#fff0f3}.pc-relations-notice{color:#287653;background:#eff8f3}.pc-relations-empty{text-align:center;padding:40px 14px!important;color:var(--pc-muted,#65758b);font-size:13px}.pc-relations-toolbar{display:flex;gap:8px;align-items:center;justify-content:space-between;margin-bottom:20px}.pc-relations-toolbar>input{flex:1;max-width:480px}.pc-relations-toolbar>span{font-size:12px;color:var(--pc-muted,#65758b)}.pc-relations-toolbar>div{display:flex;gap:6px}.pc-relations-toolbar button.selected{background:#edf3ff;color:var(--pc-blue,#165dff);border-color:#c8d9ff}.pc-relations-avatar{width:42px;height:42px;flex:none;display:grid;place-items:center;border-radius:13px;background:#eaf1fb;color:#3260a1;font-size:17px}.pc-relations-request,.pc-relations-member{display:flex;align-items:center;gap:12px;padding:17px 0;border-bottom:1px solid var(--pc-line,#e5eaf1)}.pc-relations-grow{flex:1;min-width:0}.pc-relations h3{font-size:14px;font-weight:500;overflow-wrap:anywhere}.pc-relations-grow p,.pc-relations-row p,.pc-relations-summary p,.pc-relations-code p{color:var(--pc-muted,#65758b);font-size:12px;margin-top:4px;line-height:1.6}.pc-relations-reason{white-space:pre-wrap;overflow-wrap:anywhere}.pc-relations small{color:var(--pc-muted,#65758b);font-size:11px}.pc-relations-request-actions{display:flex;gap:8px;flex-wrap:wrap;font-size:12px;color:var(--pc-muted,#65758b)}.pc-relations .pc-relations-primary{background:var(--pc-blue,#165dff);border-color:var(--pc-blue,#165dff);color:#fff}.pc-relations .pc-relations-primary:hover:not(:disabled){background:#104edb}.pc-relations .pc-relations-wide{width:100%;margin-top:18px}.pc-relations-summary{display:flex;align-items:center;gap:14px;margin:0 0 24px}.pc-relations-summary .pc-relations-avatar{width:56px;height:56px;font-size:24px}.pc-relations-summary h3{font-size:21px}.pc-relations-form{display:flex;align-items:flex-end;gap:12px;margin:20px 0}.pc-relations-form label{display:flex;flex-direction:column;gap:8px;flex:1;font-size:13px;color:var(--pc-muted,#65758b)}.pc-relations-form button{flex:none;min-height:40px}.pc-relations-vertical{flex-direction:column;align-items:stretch}.pc-relations-vertical>div{display:flex;justify-content:space-between;align-items:center}.pc-relations-help{color:var(--pc-muted,#65758b);font-size:12px;line-height:1.7;margin:12px 0!important}.pc-relations .pc-relations-name{border:0;padding:0;min-height:24px;text-align:left;font-size:14px;overflow-wrap:anywhere}.pc-relations-name:disabled{opacity:1!important;color:var(--pc-ink,#14213a);cursor:default!important}.pc-relations-member-actions{display:flex;flex-wrap:wrap;gap:5px;justify-content:flex-end;max-width:300px}.pc-relations-member-actions button,.pc-relations-member-actions select{font-size:11px;min-height:30px;padding:5px 7px;width:auto}.pc-relations .pc-relations-danger{color:#bb3548}.pc-relations-code{display:flex;justify-content:space-between;align-items:center;padding:18px;border:1px solid var(--pc-line,#e5eaf1);border-radius:12px;background:#f8faff}.pc-relations-code strong{display:block;font-size:28px;letter-spacing:3px;font-weight:600;margin-top:12px;user-select:text}.pc-relations-section-title{margin:24px 0 14px!important}.pc-relations-candidates{max-height:280px;overflow:auto;display:grid;grid-template-columns:1fr 1fr;gap:2px 12px}.pc-relations-candidates label{display:flex;align-items:center;gap:10px;min-width:0;padding:10px 4px;font-size:13px}.pc-relations-candidates label>span:last-child{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.pc-relations-row{display:flex;align-items:center;justify-content:space-between;gap:22px;padding:18px 0;border-bottom:1px solid var(--pc-line,#e5eaf1)}.pc-relations-row>select{width:180px;flex:none}.pc-relations-danger-zone{display:flex;flex-wrap:wrap;gap:10px;padding-top:28px}.pc-relations-person{display:flex;align-items:center;gap:12px;padding-bottom:20px}.pc-relations-person h3{flex:1}.pc-relations-confirm{position:absolute;inset:0;z-index:2;background:#fff;display:flex;flex-direction:column;justify-content:center;padding:40px 48px;overflow:auto}.pc-relations-confirm h3{font-size:22px;margin-bottom:16px}.pc-relations-confirm p{font-size:14px;line-height:1.8;color:var(--pc-muted,#65758b)}.pc-relations-confirm label{display:flex;flex-direction:column;gap:12px;margin-top:24px;font-size:13px}.pc-relations-confirm .pc-relations-ack{flex-direction:row;align-items:center}.pc-relations-confirm>div{display:flex;justify-content:flex-end;gap:12px;margin-top:28px}@media(max-width:1100px){.pc-relations{width:760px}.pc-relations-member-actions{max-width:230px}}@media(max-width:700px){.pc-relations-mask{padding:12px}.pc-relations{max-height:calc(100dvh - 24px)}.pc-relations-body{padding:18px}.pc-relations-member{flex-wrap:wrap}.pc-relations-member-actions{max-width:none;width:100%}.pc-relations-candidates{grid-template-columns:1fr}.pc-relations-confirm{padding:24px}.pc-relations-head{padding:18px}}
</style>
