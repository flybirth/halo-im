<template>
  <section class="pc-contacts" aria-label="通讯录">
    <aside class="contacts-sidebar">
      <header class="contacts-heading"><h1>通讯录</h1><button class="icon-button" title="添加朋友" aria-label="添加朋友" @click="openDialog('add')">＋</button></header>
      <nav class="contacts-tabs" aria-label="联系人分类">
        <button v-for="item in tabs" :key="item.key" :class="{ selected: tab === item.key }" :aria-pressed="tab === item.key" @click="changeTab(item.key)">{{ item.label }}</button>
      </nav>
      <label class="contact-search"><img src="/static/icons/reference-search.png" alt="" /><input v-model="keyword" :placeholder="tab === 'group' ? '搜索群名称' : '搜索姓名或备注'" aria-label="搜索通讯录" /><button v-if="keyword" class="clear-button" aria-label="清除搜索" @click="keyword = ''">×</button></label>
      <div class="contact-list-heading"><span>{{ tabLabel }} · {{ entries.length }}</span><button class="text-button" :disabled="loading" @click="loadList">{{ loading ? '同步中' : '刷新' }}</button></div>
      <div v-if="loadError" class="list-error" role="alert"><p>{{ loadError }}</p><button @click="loadList">重新加载</button></div>
      <div v-else-if="loading && !entries.length" class="list-placeholder" role="status">正在加载通讯录…</div>
      <div v-else-if="!filtered.length" class="list-placeholder"><strong>{{ keyword ? '没有匹配结果' : tab === 'group' ? '还没有加入群聊' : tab === 'black' ? '黑名单为空' : '还没有好友' }}</strong><p>{{ keyword ? '试试其他姓名或备注' : tab === 'black' ? '加入黑名单的联系人会显示在这里' : '添加朋友，与熟悉的人保持联系' }}</p></div>
      <div v-else class="contact-list" role="list" :aria-busy="loading">
        <button v-for="contact in filtered" :key="contact.id" class="contact-row" :class="{ selected: selected?.id === contact.id }" :aria-pressed="selected?.id === contact.id" @click="selectContact(contact)">
          <span class="contact-avatar"><img v-if="safeAvatar(contact.avatar)" :src="safeAvatar(contact.avatar)" alt="" loading="lazy" @error="hideBrokenImage" /><span v-else>{{ initials(contact.name) }}</span></span>
          <span class="contact-row-copy"><strong>{{ contact.name }}</strong><span>{{ contact.subtitle }}</span></span><span v-if="selected?.id === contact.id" class="selection-dot" aria-hidden="true" />
        </button>
      </div>
      <footer class="contacts-shortcuts"><button @click="navigate('/pages/contact/applicationList/index')"><img src="/static/icons/reference-user-plus-blue.png" alt="" />新的申请<span v-if="pendingCount" class="request-count">{{ pendingCount > 99 ? '99+' : pendingCount }}</span></button><button @click="openDialog('join')">通过邀请码加群</button><button @click="openDialog('create')">创建群聊</button></footer>
    </aside>

    <main class="contact-detail" :aria-busy="detailLoading">
      <div v-if="!selected" class="detail-placeholder"><span class="empty-icon"><img src="/static/icons/reference-users-indigo.png" alt="" /></span><h2>与你重要的人保持连接</h2><p>选择左侧联系人，查看资料或开始聊天。</p><button class="primary-button" @click="openDialog('add')">添加朋友</button></div>
      <template v-else>
        <header class="detail-heading"><span>{{ selected.kind === 'group' ? '群聊资料' : '联系人资料' }}</span><button class="text-button" :disabled="detailLoading || !!busy" @click="selectContact(selected)">刷新资料</button></header>
        <div v-if="detailError" class="detail-state" role="alert"><h2>资料暂时无法加载</h2><p>{{ detailError }}</p><button class="secondary-button" @click="selectContact(selected)">重试</button></div>
        <div v-else-if="detailLoading" class="detail-state" role="status">正在获取最新资料…</div>
        <article v-else-if="detail" class="pc-contact-profile">
          <div class="profile-hero"><span class="contact-avatar hero-avatar"><img v-if="safeAvatar(detail.profile?.avatar || detail.avatar)" :src="safeAvatar(detail.profile?.avatar || detail.avatar)" alt="" @error="hideBrokenImage" /><span v-else>{{ initials(detail.name) }}</span></span><h2>{{ detail.name }}</h2><p>{{ detail.kind === 'group' ? detail.subtitle : detail.profile?.nickname || detail.raw?.nickname || 'LINKX 联系人' }}</p><span v-if="detail.isBlocked" class="profile-badge">已加入黑名单</span><span v-else-if="detail.kind !== 'group' && detail.isFriend" class="profile-badge">我的好友</span></div>
          <div class="profile-actions"><button class="primary-button" :disabled="!!busy || !canChat" @click="openConversation">{{ busy === 'conversation' ? '正在打开…' : detail.kind === 'group' ? '进入群聊' : '发消息' }}</button><button v-if="detail.kind === 'group'" class="secondary-button" :disabled="!!busy" @click="navigate(`/pages/conversation/groupMembers/index?groupID=${encodeURIComponent(detail.id)}`)">群成员</button><button v-if="detail.kind === 'group'" class="secondary-button" :disabled="!!busy" @click="navigate(`/pages/conversation/groupQr/index?group_id=${encodeURIComponent(detail.id)}`)">邀请入群</button></div>
          <div v-if="detail.kind !== 'group' && !detail.isFriend && !detail.isBlocked && !detail.isSelf && !detail.isProtected && detail.canAdd" class="profile-actions"><button class="secondary-button" :disabled="!!busy" @click="addFromProfile">添加好友</button></div>
          <section v-if="detail.kind === 'group'" class="profile-section"><h3>群公告</h3><p class="profile-text">{{ detail.raw.notification || '暂无群公告' }}</p><button class="text-button" :disabled="!!busy" @click="openGroupSettings">群聊设置</button></section>
          <section v-else class="profile-section"><h3>个人资料</h3><dl><template v-if="detail.profile?.registration_no_masked"><dt>LINKX 号</dt><dd>{{ detail.profile.registration_no_masked }}</dd></template><template v-if="presenceText"><dt>在线状态</dt><dd>{{ presenceText }}</dd></template><dt>个性签名</dt><dd>{{ detail.profile?.signature || '暂未填写' }}</dd></dl></section>
          <form v-if="canEdit" class="profile-section" @submit.prevent="saveRemark"><label class="section-label" for="pc-friend-remark">好友备注</label><div class="remark-row"><input id="pc-friend-remark" v-model="remarkDraft" maxlength="32" placeholder="给朋友设置一个熟悉的名字" :disabled="!!busy" /><button class="secondary-button" type="submit" :disabled="!!busy || remarkDraft.trim() === String(detail.raw.remark || '')">{{ busy === 'remark' ? '保存中…' : '保存' }}</button></div></form>
          <section v-if="detail.kind !== 'group' && !detail.isSelf && !detail.isProtected" class="profile-section security-actions"><h3>关系设置</h3><div><span>{{ detail.isBlocked ? '移出黑名单' : '加入黑名单' }}</span><button class="text-button" :disabled="!!busy" @click="confirmAction(detail.isBlocked ? 'unblock' : 'block')">{{ detail.isBlocked ? '移出' : '加入' }}</button></div><div v-if="canEdit"><span>删除好友</span><button class="text-button danger-text" :disabled="!!busy" @click="confirmAction('remove')">删除</button></div></section>
          <p v-if="actionError" class="action-error" role="alert">{{ actionError }}</p><p v-if="notice" class="action-notice" role="status">{{ notice }}</p>
        </article>
      </template>
    </main>

    <div v-if="dialog" class="dialog-backdrop" @click.self="closeDialog" @keydown="onDialogKeydown">
      <section ref="dialogElement" class="contacts-dialog" role="dialog" aria-modal="true" aria-labelledby="pc-contact-dialog-title" tabindex="-1">
        <header><h2 id="pc-contact-dialog-title">{{ dialogTitle }}</h2><button class="icon-button" aria-label="关闭" :disabled="!!busy" @click="closeDialog">×</button></header>
        <template v-if="dialog.type === 'add'">
          <p class="dialog-description">使用完整 LINKX 号或账号查找朋友。</p><form class="dialog-search-row" @submit.prevent="searchPeople"><input v-model="dialog.query" maxlength="64" placeholder="输入完整 LINKX 号或账号" aria-label="查找朋友" :disabled="!!busy" /><button class="primary-button" :disabled="!!busy || !dialog.query.trim()">{{ busy === 'search' ? '查找中…' : '查找' }}</button></form>
          <p v-if="dialog.searched && !dialog.results.length && !busy && !dialog.error" class="dialog-description">未找到用户，请核对账号后重试。</p>
          <label v-if="dialog.results.length" class="dialog-label">申请理由<input v-model="dialog.reason" maxlength="128" placeholder="介绍一下自己，方便朋友确认" :disabled="!!busy" /></label>
          <div class="search-results"><div v-for="person in dialog.results" :key="person.id" class="search-person"><span class="contact-avatar">{{ initials(person.name) }}</span><div><strong>{{ person.name }}</strong><p>{{ person.raw.registration_no_masked ? `LINKX 号：${person.raw.registration_no_masked}` : 'LINKX 用户' }}</p></div><button class="secondary-button" :disabled="!!busy || !!dialog.sent[person.id]" @click="addPerson(person)">{{ dialog.sent[person.id] === 'friend' ? '已是好友' : dialog.sent[person.id] ? '等待验证' : '添加' }}</button></div></div>
        </template>
        <template v-else-if="dialog.type === 'join'">
          <p class="dialog-description">输入朋友分享的 6 位群邀请码，核对群名称后加入。</p><form class="dialog-search-row" @submit.prevent="resolveInvite"><input v-model="dialog.query" maxlength="6" placeholder="6 位群邀请码" aria-label="群邀请码" :disabled="!!busy" /><button class="primary-button" :disabled="!!busy || dialog.query.trim().length !== 6">查找</button></form><div v-if="dialog.group" class="join-preview"><h3>{{ dialog.group.group_name || '群聊' }}</h3><p>{{ Number(dialog.group.join_approval) === 2 ? '这个群聊已关闭主动申请' : Number(dialog.group.join_approval) === 1 ? '加入需要管理员同意' : '可以直接加入' }}</p><button class="primary-button" :disabled="!!busy || !!dialog.joined || Number(dialog.group.join_approval) === 2" @click="joinInvitation">{{ dialog.joined === 'pending' ? '申请已提交' : dialog.joined ? '已加入' : Number(dialog.group.join_approval) === 1 ? '申请加入' : '加入群聊' }}</button></div>
        </template>
        <template v-else-if="dialog.type === 'create'">
          <label class="dialog-label">群聊名称<input v-model="dialog.name" maxlength="30" placeholder="为群聊起个名字" :disabled="!!busy" /></label><div class="member-picker-heading"><span>选择好友</span><span>已选 {{ dialog.members.length }} 人</span></div><input v-model="dialog.query" placeholder="搜索姓名或备注" aria-label="筛选可选成员" :disabled="!!busy" /><p v-if="busy === 'members'" role="status">正在加载好友…</p><div class="member-picker"><label v-for="person in selectableFriends" :key="person.id"><input v-model="dialog.members" type="checkbox" :value="person.id" :disabled="!!busy" /><span class="contact-avatar small-avatar">{{ initials(person.name) }}</span><span>{{ person.name }}</span></label><p v-if="!selectableFriends.length && !busy">暂无可选择的好友</p></div><button class="primary-button create-button" :disabled="!!busy || !dialog.name.trim() || !dialog.members.length || dialog.created" @click="createGroup">{{ dialog.created ? '已创建' : busy === 'create' ? '正在创建…' : `创建群聊${dialog.members.length ? `（${dialog.members.length + 1} 人）` : ''}` }}</button>
        </template>
        <template v-else><p class="confirm-description">{{ confirmationDescription }}</p><div class="confirm-actions"><button class="secondary-button" :disabled="!!busy" @click="closeDialog">取消</button><button class="primary-button" :class="{ 'danger-button': dialog.type === 'remove' }" :disabled="!!busy" @click="runConfirmedAction">{{ busy ? '处理中…' : dialog.type === 'remove' ? '删除好友' : '确认' }}</button></div></template>
        <p v-if="dialog.error" class="action-error" role="alert">{{ dialog.error }}</p><p v-if="dialog.notice" class="action-notice" role="status">{{ dialog.notice }}</p>
      </section>
    </div>
    <DesktopContactManager v-if="managerRoute" :route="managerRoute" :active="active" @close="managerRoute = null" @profile="openProfile" @changed="managementChanged" />
  </section>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, ref, watch } from 'vue'
import * as sdk from '../../composables/useIMSDK.js'
import config from '../../config/index.js'
import { createDesktopBusinessClient } from '../services/desktopBusiness.js'
import { getAuthoritativeGroupMembership } from '../../api/openim.js'
import { useContactStore } from '../../store/contact.js'
import { useConversationStore } from '../../store/conversation.js'
import { useUserStore } from '../../store/user.js'
import { getBusinessToken, getAuthSessionID, getIMUserID, getHiddenCustomerServiceUserIDs, isOfficialCustomerService } from '../../utils/storage.js'
import DesktopContactManager from './DesktopContactManager.vue'
import { createContactBusinessAdapters, createContactRequestScope, createDesktopContactsService, contactErrorMessage, filterContacts } from '../services/desktopContacts.js'

const props = defineProps({ active: { type: Boolean, default: true } })
const emit = defineEmits(['conversation', 'navigate', 'changed'])
const contacts = useContactStore()
const conversations = useConversationStore()
const user = useUserStore()
let alive = true
let activation = 0
const managerRoute = ref(null)
const business = createDesktopBusinessClient({ getIdentity: () => alive && props.active && getIMUserID() ? `${getIMUserID()}|${getAuthSessionID()}|${activation}` : '', getToken: getBusinessToken, initialize: () => config.initializeRuntimeOrigin(), getOrigin: () => config.getBusinessUrl() })
const { userApi, groupApi } = createContactBusinessAdapters(business)
const service = createDesktopContactsService({ sdk, userApi, groupApi, getOwner: getIMUserID, getMembership: getAuthoritativeGroupMembership, hiddenIDs: getHiddenCustomerServiceUserIDs, isProtected: isOfficialCustomerService, isReady: () => alive && props.active && sdk.isIMSessionReady(), getContext: () => `${activation}|${getAuthSessionID()}` })
const scope = createContactRequestScope(getIMUserID)
const publishedLists = new Map()
const tabs = [{ key: 'friend', label: '好友' }, { key: 'group', label: '群聊' }, { key: 'black', label: '黑名单' }]
const tab = ref('friend')
const keyword = ref('')
const entries = ref([])
const selected = ref(null)
const detail = ref(null)
const loading = ref(false)
const loadError = ref('')
const detailLoading = ref(false)
const detailError = ref('')
const busy = ref('')
const actionError = ref('')
const notice = ref('')
const remarkDraft = ref('')
const dialog = ref(null)
const dialogElement = ref(null)
let returnFocus = null
let listVersion = 0
let detailVersion = 0
let owner = String(getIMUserID() || '')
const filtered = computed(() => filterContacts(entries.value, keyword.value))
const tabLabel = computed(() => tabs.find((item) => item.key === tab.value)?.label || '通讯录')
const canChat = computed(() => detail.value?.kind === 'group' ? detail.value.isMember : detail.value?.isFriend && !detail.value.isBlocked)
const canEdit = computed(() => detail.value && detail.value.kind !== 'group' && detail.value.isFriend && !detail.value.isBlocked && !detail.value.isProtected && !detail.value.isSelf)
const pendingCount = computed(() => [...contacts.recvFriendApplications, ...contacts.recvGroupApplications].filter((item) => Number(item.handleResult) === 0).length)
const presenceText = computed(() => {
  const presence = detail.value?.profile?.presence
  if (!presence?.visible) return ''
  return presence.is_online ? '在线' : '离线'
})
const dialogTitle = computed(() => ({ add: '添加朋友', join: '加入群聊', create: '创建群聊', block: '加入黑名单？', unblock: '移出黑名单？', remove: '删除好友？' })[dialog.value?.type] || '')
const confirmationDescription = computed(() => {
  const name = dialog.value?.contact?.name || '这个联系人'
  if (dialog.value?.type === 'remove') return `删除与 ${name} 的好友关系。之后需要重新添加才能聊天。`
  return dialog.value?.type === 'block' ? `将 ${name} 加入黑名单后，将无法正常互发消息。` : `将 ${name} 移出黑名单。原有好友关系仍以最新状态为准。`
})
const selectableFriends = computed(() => filterContacts(dialog.value?.friends || [], dialog.value?.query || ''))

function safeAvatar(url) { return /^(https?:\/\/|\/(?!\/))/i.test(String(url || '')) ? url : '' }
function hideBrokenImage(event) { event.target.style.visibility = 'hidden' }
function initials(name) { return [...String(name || 'L').trim()].slice(0, 1).join('').toUpperCase() || 'L' }
function navigate(url) { if (props.active && !busy.value && !openRoute(url)) emit('navigate', { url }) }
function resetSelection() { detailVersion += 1; selected.value = null; detail.value = null; detailLoading.value = false; detailError.value = ''; actionError.value = ''; notice.value = '' }
function changeTab(value) { if (value === tab.value || busy.value) return; tab.value = value; keyword.value = ''; entries.value = []; resetSelection(); void loadList() }
function openTab(value) {
  if (!tabs.some((item) => item.key === value) || busy.value) return false
  changeTab(value)
  return true
}
function openRoute(value, params = {}) {
  if (!props.active || busy.value) return false
  const [path, queryString = ''] = String(value || '').split('?')
  const options = { ...Object.fromEntries(new URLSearchParams(queryString)), ...params }
  if (path === '/pages/common/userCard/index') { void openProfile({ id: options.user_id || options.userID, sourceGroupID: options.source === 'group' ? options.group_id || options.groupID : '' }); return true }
  if (!['/pages/contact/applicationList/index', '/pages/conversation/groupMembers/index', '/pages/conversation/groupQr/index', '/pages/conversation/groupSettings/index', '/pages/conversation/groupManage/index', '/pages/conversation/singleSettings/index'].includes(path)) return false
  if (!options.groupID && !options.group_id && !options.conversation && path.includes('/conversation/')) {
    const current = conversations.currentConversation
    if (current?.conversationID) options.conversation = { ...current }
    else if (detail.value?.kind === 'group') options.groupID = detail.value.id
  }
  managerRoute.value = { path, params: options }
  return true
}
async function openProfile(value) {
  if (!value?.id || busy.value) return
  managerRoute.value = null
  const known = entries.value.find((entry) => entry.kind !== 'group' && entry.id === value.id)
  await selectContact({ ...(known || { id: value.id, kind: 'friend', name: 'LINKX 用户', avatar: '', raw: {} }), sourceGroupID: value.sourceGroupID || '' })
}
async function addFromProfile() { const target = detail.value; if (!target || busy.value) return; await openDialog('add'); if (dialog.value) { dialog.value.results = [target]; dialog.value.searched = true } }
function managementChanged(result) {
  if (!props.active) return
  if (result.kind === 'conversation') {
    const existing = conversations.conversationList.find((item) => item.conversationID === result.conversationID)
    if (existing) conversations.updateConversations({ conversationID: result.conversationID, ...result.patch })
  }
  if (result.kind === 'remove' && result.conversationID) {
    conversations.markConversationReadLocally(result.conversationID)
    conversations.removeConversation(result.conversationID)
  }
  // Clear metadata comes from the SDK's cutoff-aware conversation event.
  // Do not zero a new message/unread that arrived while the request ran.
  if (['left', 'dismissed'].includes(result.kind)) { conversations.setGroupAccessState(result.groupID, result.kind); contacts.removeGroup(result.groupID); if (detail.value?.id === result.groupID) resetSelection() }
  if (result.kind === 'applications' && result.application) {
    if (result.applicationKind === 'group') contacts.resolveGroupApplication(result.application, result.handleResult)
    else contacts.recvFriendApplications = contacts.recvFriendApplications.map((item) => item.fromUserID === result.application.fromUserID && item.toUserID === result.application.toUserID && item.createTime === result.application.createTime ? { ...item, handleResult: result.handleResult } : item)
  }
  emit('changed', result)
  if (['group', 'left', 'dismissed', 'applications'].includes(result.kind)) void loadList()
}
defineExpose({ openTab, openRoute })

async function loadList() {
  if (!props.active) return
  if (!getIMUserID()) { entries.value = []; loading.value = false; loadError.value = '请先登录后查看通讯录'; return }
  const current = scope.capture()
  const version = ++listVersion
  const kind = tab.value
  loading.value = true; loadError.value = ''
  try {
    const list = await service.list(kind)
    if (!current() || version !== listVersion || kind !== tab.value) return
    entries.value = list
    const field = { friend: 'friendList', group: 'groupList', black: 'blackList' }[kind]
    contacts[field] = list.map((item) => item.raw)
    publishedLists.set(kind, contacts[field])
    if (selected.value && !list.some((item) => item.id === selected.value.id)) resetSelection()
  } catch (error) {
    if (current() && version === listVersion) loadError.value = contactErrorMessage(error, '通讯录加载失败，请重新加载')
  } finally { if (current() && version === listVersion) loading.value = false }
}

async function selectContact(contact) {
  if (busy.value || !props.active) return
  const current = scope.capture()
  const version = ++detailVersion
  selected.value = contact; detail.value = null; detailError.value = ''; actionError.value = ''; notice.value = ''; detailLoading.value = true
  try {
    const result = await service.detail(contact)
    if (!current() || version !== detailVersion) return
    detail.value = result; remarkDraft.value = String(result.raw?.remark || '')
  } catch (error) { if (current() && version === detailVersion) detailError.value = contactErrorMessage(error, '资料加载失败，请稍后重试') }
  finally { if (current() && version === detailVersion) detailLoading.value = false }
}

async function openConversation() {
  if (!detail.value || busy.value || !canChat.value) return
  const current = scope.capture()
  const target = detail.value
  busy.value = 'conversation'; actionError.value = ''; notice.value = ''
  try { const result = await service.conversation(target); if (current()) emit('conversation', result) }
  catch (error) { if (current()) actionError.value = contactErrorMessage(error, '聊天暂时无法打开，请稍后重试') }
  finally { if (current()) busy.value = '' }
}

async function saveRemark() {
  if (!canEdit.value || busy.value) return
  const current = scope.capture()
  const target = detail.value
  busy.value = 'remark'; actionError.value = ''; notice.value = ''
  try {
    const value = await service.remark(target, remarkDraft.value)
    if (!current()) return
    contacts.updateFriendInfo({ userID: target.id, friendUserID: target.id, remark: value })
    const conversation = conversations.conversationList.find((item) => item.userID === target.id)
    if (conversation) conversations.updateConversations({ ...conversation, showName: value || target.profile?.nickname || target.raw.nickname || 'LINKX 用户' })
    const updated = { ...target, name: value || target.profile?.nickname || target.raw.nickname || 'LINKX 用户', raw: { ...target.raw, remark: value } }
    detail.value = updated; selected.value = updated; entries.value = entries.value.map((item) => item.id === target.id ? updated : item); remarkDraft.value = value; notice.value = '备注已保存'
  } catch (error) { if (current()) actionError.value = contactErrorMessage(error, '备注保存失败，请稍后重试') }
  finally { if (current()) busy.value = '' }
}

async function openGroupSettings() {
  if (!detail.value || detail.value.kind !== 'group' || busy.value) return
  openRoute('/pages/conversation/groupSettings/index', { groupID: detail.value.id })
}

async function openDialog(type) {
  if (busy.value || !props.active) return
  returnFocus = typeof document === 'undefined' ? null : document.activeElement
  dialog.value = { type, query: '', reason: '', results: [], searched: false, sent: {}, friends: [], members: [], name: '', error: '', notice: '' }
  await nextTick(); dialogElement.value?.focus()
  if (type !== 'create') return
  const current = scope.capture(); const target = dialog.value
  busy.value = 'members'
  try {
    const [friends, blocked] = await Promise.all([service.list('friend'), service.list('black')])
    if (current() && dialog.value === target) target.friends = friends.filter((item) => item.id !== getIMUserID() && !blocked.some((entry) => entry.id === item.id))
  } catch (error) { if (current() && dialog.value === target) target.error = contactErrorMessage(error, '好友加载失败，请关闭后重试') }
  finally { if (current()) busy.value = '' }
}

function closeDialog() { if (busy.value) return; dialog.value = null; nextTick(() => { if (returnFocus?.isConnected) returnFocus.focus() }) }
function onDialogKeydown(event) {
  if (event.key === 'Escape') { event.preventDefault(); closeDialog(); return }
  if (event.key !== 'Tab') return
  const nodes = [...(dialogElement.value?.querySelectorAll('button:not([disabled]),input:not([disabled]),[tabindex="0"]') || [])].filter((item) => item.getClientRects().length)
  if (!nodes.length) { event.preventDefault(); return }
  const first = nodes[0]; const last = nodes[nodes.length - 1]
  if (event.shiftKey && (document.activeElement === first || document.activeElement === dialogElement.value)) { event.preventDefault(); last.focus() }
  else if (!event.shiftKey && (document.activeElement === last || document.activeElement === dialogElement.value)) { event.preventDefault(); first.focus() }
}

function confirmAction(type) { if (!detail.value || busy.value) return; void openDialog(type); dialog.value.contact = detail.value }
async function dialogOperation(key, callback, fallback) {
  if (busy.value || !dialog.value || !props.active) return
  const current = scope.capture(); const target = dialog.value
  busy.value = key; target.error = ''; target.notice = ''
  try { await callback(target, () => current() && dialog.value === target) }
  catch (error) { if (current() && dialog.value === target) target.error = contactErrorMessage(error, fallback) }
  finally { if (current()) busy.value = '' }
}
function searchPeople() { return dialogOperation('search', async (target, current) => { const result = await service.search(target.query); if (current()) { target.results = result; target.searched = true } }, '查找失败，请稍后重试') }
function addPerson(person) { return dialogOperation('add', async (target, current) => { const status = await service.add(person, target.reason); if (current()) { target.sent[person.id] = status; target.notice = status === 'friend' ? '你们已经是好友' : status === 'pending' ? '好友申请正在等待处理' : '好友申请已发送' } }, '好友申请未完成，请稍后重试') }
function resolveInvite() { return dialogOperation('invite', async (target, current) => { const group = await service.resolveInvite(target.query); if (current()) { target.group = group; target.joined = '' } }, '无法查到群聊，请核对邀请码') }
function joinInvitation() { return dialogOperation('join', async (target, current) => { const status = await service.join(target.group); if (current()) { target.joined = status; target.notice = status === 'pending' ? '申请已提交，等待管理员同意' : '已加入群聊'; if (tab.value === 'group') void loadList() } }, '加入群聊未完成，请稍后重试') }
function createGroup() { return dialogOperation('create', async (target, current) => { await service.create(target.name, target.members); if (current()) { target.created = true; target.notice = '群聊已创建，可在群聊列表中打开'; if (tab.value === 'group') void loadList() } }, '未能确认创建结果，请先刷新群聊列表，避免重复创建') }
function runConfirmedAction() {
  return dialogOperation('relationship', async (target, current) => {
    const contact = target.contact
    if (target.type === 'remove') await service.remove(contact)
    else await service.block(contact, target.type === 'block')
    if (!current()) return
    if (target.type === 'remove') contacts.removeFriend(contact.id)
    else if (target.type === 'block') contacts.pushBlack({ ...contact.raw, userID: contact.id })
    else contacts.removeBlack(contact.id)
    dialog.value = null; busy.value = ''
    resetSelection(); await loadList()
  }, '关系设置未完成，请刷新资料后重试')
}

watch(() => props.active, (active) => {
  activation += 1; managerRoute.value = null
  scope.invalidate(); listVersion += 1; detailVersion += 1; loading.value = false; detailLoading.value = false; busy.value = ''; dialog.value = null
  if (active) { resetSelection(); void loadList() }
}, { immediate: true })
watch(() => user.selfInfo.userID, () => {
  const nextOwner = String(getIMUserID() || '')
  if (owner === nextOwner) return
  owner = nextOwner; scope.invalidate(); listVersion += 1; entries.value = []; busy.value = ''; dialog.value = null; resetSelection()
  activation += 1; managerRoute.value = null
  if (props.active && owner) void loadList()
})
watch(() => user.isSyncing, (syncing) => { if (!syncing && props.active && !loading.value && loadError.value) void loadList() })
watch([() => contacts.friendList, () => contacts.groupList, () => contacts.blackList], () => {
  if (!props.active || owner !== String(getIMUserID() || '') || loading.value || loadError.value) return
  const source = contacts[{ friend: 'friendList', group: 'groupList', black: 'blackList' }[tab.value]]
  // Shared/mobile bootstrap may publish only its first 999 entries. A store
  // event is a refresh signal, not proof of a complete desktop snapshot.
  if (source !== publishedLists.get(tab.value)) void loadList()
})
watch(() => contacts.blackList, () => {
  if (!props.active || !detail.value || detail.value.kind === 'group' || owner !== String(getIMUserID() || '')) return
  // Recheck all blacklist pages; absence from a short shared snapshot is not
  // evidence that this contact was unblocked.
  void selectContact(detail.value)
})
onBeforeUnmount(() => { alive = false; business.dispose(); scope.dispose(); listVersion += 1; detailVersion += 1; dialog.value = null })
</script>

<style scoped>
.pc-contacts{height:100%;min-height:0;display:grid;grid-template-columns:310px minmax(0,1fr);color:var(--pc-ink,#14213a);background:#fff;font-family:var(--linkx-font-sans);font-size:14px;line-height:1.55;overflow:hidden}.pc-contacts *{box-sizing:border-box}.pc-contacts button,.pc-contacts input{font-family:var(--linkx-font-sans);font-size:14px}.pc-contacts button{width:auto;min-height:0;margin:0;padding:0;border:0;border-radius:0;color:inherit;background:none;line-height:1.5;cursor:pointer;transition:background-color .14s,color .14s}.pc-contacts button::after{border:0}.pc-contacts button:disabled{opacity:.5;cursor:not-allowed}.pc-contacts button:focus-visible,.pc-contacts input:focus-visible{outline:2px solid var(--pc-blue,#165dff);outline-offset:3px}.pc-contacts h1,.pc-contacts h2,.pc-contacts h3,.pc-contacts p{margin:0}.contacts-sidebar{display:flex;flex-direction:column;min-height:0;border-right:1px solid var(--pc-line,#e5eaf1);background:#fcfdff}.contacts-heading{height:84px;display:flex;align-items:center;justify-content:space-between;padding:0 24px}.contacts-heading h1{font-size:22px;font-weight:600;letter-spacing:-.03em}.pc-contacts .icon-button{display:grid;place-items:center;width:34px;height:34px;border-radius:9px;font-size:25px;color:var(--pc-muted,#65758b)}.pc-contacts .icon-button:hover{background:#edf2fa;color:var(--pc-blue,#165dff)}.contacts-tabs{display:flex;gap:4px;margin:0 20px 20px;padding:4px;border-radius:9px;background:#edf1f7}.contacts-tabs button{flex:1;padding:7px 3px;border-radius:6px;font-size:13px;color:var(--pc-muted,#65758b)}.contacts-tabs button.selected{background:#fff;color:var(--pc-ink,#14213a);font-weight:600}.contact-search{display:flex;align-items:center;gap:8px;height:40px;margin:0 20px;padding:0 11px;border:1px solid var(--pc-line,#e5eaf1);border-radius:8px;background:#fff}.contact-search>img{width:15px;height:15px;opacity:.65}.pc-contacts input:not([type=checkbox]){min-width:0;width:100%;height:40px;padding:0 12px;border:1px solid var(--pc-line,#e5eaf1);border-radius:8px;background:#fff;color:var(--pc-ink,#14213a);outline:none}.pc-contacts input::placeholder{color:#8290a3;font-weight:400}.contact-search input:not([type=checkbox]){height:34px;padding:0;border:0;background:transparent;font-size:13px;flex:1}.pc-contacts .clear-button{width:20px;font-size:20px;color:var(--pc-muted,#65758b)}.contact-list-heading{display:flex;align-items:center;justify-content:space-between;padding:20px 22px 8px;font-size:12px;color:var(--pc-muted,#65758b)}.pc-contacts .text-button{padding:5px;color:var(--pc-blue,#165dff);font-size:13px}.pc-contacts .text-button:hover{text-decoration:underline}.contact-list{flex:1;min-height:0;overflow:auto;padding:0 10px 16px;overscroll-behavior:contain}.pc-contacts .contact-row{display:flex;align-items:center;gap:12px;width:100%;padding:12px;border-radius:8px;text-align:left}.contact-row:hover{background:#f1f5fb}.pc-contacts .contact-row.selected{background:#eaf1ff}.contact-avatar{flex:none;display:grid;place-items:center;width:42px;height:42px;border-radius:12px;background:#eaf0fb;color:#3260a1;overflow:hidden;font-size:18px;font-weight:500}.contact-avatar img{width:100%;height:100%;object-fit:cover}.contact-row-copy{display:flex;flex:1;min-width:0;flex-direction:column;gap:2px}.contact-row-copy strong{font-size:14px;font-weight:500;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}.contact-row-copy>span{color:var(--pc-muted,#65758b);font-size:12px;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}.selection-dot{width:5px;height:5px;border-radius:50%;background:var(--pc-blue,#165dff)}.contacts-shortcuts{display:flex;flex-direction:column;gap:2px;padding:12px 18px;border-top:1px solid var(--pc-line,#e5eaf1);margin-top:auto}.contacts-shortcuts button{display:flex;align-items:center;gap:8px;padding:8px 5px;text-align:left;font-size:13px;color:var(--pc-muted,#65758b)}.contacts-shortcuts button:hover{color:var(--pc-blue,#165dff)}.contacts-shortcuts img{width:17px;height:17px}.request-count{margin-left:auto;min-width:20px;padding:1px 5px;border-radius:10px;background:#eaf1ff;color:var(--pc-blue,#165dff);text-align:center;font-size:11px}.contact-detail{min-width:0;min-height:0;overflow:auto;background:#fff;position:relative}.detail-heading{height:70px;padding:0 36px;display:flex;align-items:center;justify-content:space-between;border-bottom:1px solid var(--pc-line,#e5eaf1);color:var(--pc-muted,#65758b);font-size:13px}.detail-placeholder{display:flex;height:100%;min-height:400px;flex-direction:column;align-items:center;justify-content:center;padding:36px;text-align:center}.empty-icon{display:grid;place-items:center;width:76px;height:76px;margin-bottom:24px;border-radius:24px;background:#f0f4fa}.empty-icon img{width:32px;height:32px}.detail-placeholder h2{font-size:22px;font-weight:500;letter-spacing:-.02em}.detail-placeholder p{margin:8px 0 26px;color:var(--pc-muted,#65758b)}.pc-contacts .primary-button,.pc-contacts .secondary-button{min-height:40px;display:inline-flex;align-items:center;justify-content:center;padding:9px 18px;border-radius:8px;font-size:13px;font-weight:500;white-space:nowrap}.pc-contacts .primary-button{background:var(--pc-blue,#165dff);color:#fff;border:1px solid transparent}.pc-contacts .primary-button:hover:not(:disabled){background:#0e4be0}.pc-contacts .secondary-button{border:1px solid var(--pc-line,#e5eaf1);background:#fff;color:var(--pc-ink,#14213a)}.pc-contacts .secondary-button:hover:not(:disabled){background:#f4f7fb}.pc-contact-profile{max-width:620px;margin:0 auto;padding:40px 42px 64px}.profile-hero{display:flex;flex-direction:column;align-items:center;text-align:center}.hero-avatar{width:80px;height:80px;border-radius:22px;font-size:32px}.profile-hero h2{margin-top:20px;font-size:24px;line-height:1.4;font-weight:600;overflow-wrap:anywhere;max-width:100%}.profile-hero p{margin-top:5px;color:var(--pc-muted,#65758b);overflow-wrap:anywhere}.profile-badge{margin-top:12px;padding:3px 10px;border-radius:20px;font-size:12px;color:var(--pc-muted,#65758b);background:#f3f5f9}.profile-actions{display:flex;justify-content:center;flex-wrap:wrap;gap:10px;margin-top:26px}.profile-actions>.primary-button{min-width:136px}.profile-section{margin-top:28px;padding-top:24px;border-top:1px solid var(--pc-line,#e5eaf1)}.profile-section h3,.section-label{display:block;margin-bottom:14px;font-size:13px;font-weight:500;color:var(--pc-muted,#65758b)}.profile-section dl{display:grid;grid-template-columns:86px minmax(0,1fr);gap:16px;margin:0}.profile-section dt{color:var(--pc-muted,#65758b);font-size:13px}.profile-section dd{margin:0;overflow-wrap:anywhere;font-size:14px}.profile-text{white-space:pre-wrap;overflow-wrap:anywhere;font-size:14px}.remark-row{display:flex;gap:10px}.remark-row input{flex:1}.security-actions>div{display:flex;align-items:center;justify-content:space-between;min-height:42px;font-size:13px}.pc-contacts .danger-text{color:#bf3b45}.profile-note{margin:16px 0 0!important;color:var(--pc-muted,#65758b);font-size:12px;text-align:center}.list-placeholder{padding:40px 24px;text-align:center;font-size:13px;color:var(--pc-muted,#65758b)}.list-placeholder strong{font-weight:500;color:var(--pc-ink,#14213a)}.list-placeholder p{margin-top:8px;font-size:12px}.list-error{padding:24px;font-size:13px;color:#b1444b}.list-error button{margin-top:12px;padding:7px 12px;border:1px solid var(--pc-line,#e5eaf1);border-radius:8px;color:var(--pc-blue,#165dff)}.detail-state{display:flex;flex-direction:column;align-items:center;justify-content:center;gap:16px;min-height:360px;padding:36px;text-align:center;color:var(--pc-muted,#65758b)}.detail-state h2{font-size:20px;color:var(--pc-ink,#14213a)}.action-error,.action-notice{margin-top:18px!important;padding:10px 12px;border-radius:8px;font-size:13px;line-height:1.6;overflow-wrap:anywhere}.action-error{background:#fff2f3;color:#b1444b}.action-notice{background:#edf8f3;color:#287653}.dialog-backdrop{position:fixed;inset:0;z-index:2500;display:flex;align-items:center;justify-content:center;padding:32px;background:rgba(15,29,50,.28)}.contacts-dialog{width:520px;max-width:100%;max-height:calc(100dvh - 64px);overflow:auto;padding:26px;border:1px solid var(--pc-line,#e5eaf1);border-radius:16px;background:#fff;outline:none}.contacts-dialog>header{display:flex;align-items:center;justify-content:space-between;gap:20px;margin-bottom:18px}.contacts-dialog h2{font-size:20px;font-weight:600}.dialog-description{color:var(--pc-muted,#65758b);font-size:13px;margin-bottom:18px!important}.dialog-search-row{display:flex;gap:10px}.dialog-search-row input{flex:1}.search-results{margin-top:20px}.search-person{display:flex;align-items:center;gap:12px;padding:14px 0;border-top:1px solid var(--pc-line,#e5eaf1)}.search-person>div{flex:1;min-width:0}.search-person strong{display:block;font-size:14px;font-weight:500;overflow-wrap:anywhere}.search-person p{margin-top:3px;color:var(--pc-muted,#65758b);font-size:12px}.join-preview{margin-top:22px;padding-top:20px;border-top:1px solid var(--pc-line,#e5eaf1)}.join-preview h3{font-size:17px;font-weight:500}.join-preview p{margin:10px 0 18px;color:var(--pc-muted,#65758b);font-size:13px}.dialog-label{display:flex;flex-direction:column;gap:8px;color:var(--pc-muted,#65758b);font-size:13px}.member-picker-heading{display:flex;align-items:center;justify-content:space-between;margin:22px 0 10px;color:var(--pc-muted,#65758b);font-size:13px}.member-picker{max-height:240px;min-height:100px;overflow:auto;margin:12px 0 20px}.member-picker label{display:flex;align-items:center;gap:12px;padding:8px 4px;cursor:pointer}.member-picker input{width:16px;height:16px;accent-color:var(--pc-blue,#165dff)}.small-avatar{width:32px;height:32px;font-size:14px;border-radius:9px}.member-picker label>span:last-child{overflow:hidden;white-space:nowrap;text-overflow:ellipsis}.member-picker>p{padding:20px;color:var(--pc-muted,#65758b);text-align:center;font-size:13px}.pc-contacts .create-button{width:100%}.confirm-description{line-height:1.8;color:var(--pc-muted,#65758b);font-size:14px}.confirm-actions{display:flex;justify-content:flex-end;gap:12px;margin-top:26px}.pc-contacts .danger-button{background:#c63b4b}.pc-contacts .danger-button:hover:not(:disabled){background:#ac2e3d}@media(max-width:1100px){.pc-contacts{grid-template-columns:270px minmax(0,1fr)}.pc-contact-profile{padding-right:28px;padding-left:28px}.contacts-heading{padding-right:20px;padding-left:20px}.detail-heading{padding-right:28px;padding-left:28px}}@media(prefers-reduced-motion:reduce){.pc-contacts button{transition:none}}
</style>
