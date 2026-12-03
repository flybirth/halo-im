<template>
  <section class="pc-meetings" aria-label="会议中心">
    <header class="meeting-heading">
      <div><h1>会议</h1><p>安排会面，与团队保持同步</p></div>
      <button class="text-button" @click="advanced">权限与申请记录</button>
    </header>
    <div class="meeting-actions">
      <button class="primary" :disabled="!permissions.start || busy" @click="openForm('create')">发起会议</button>
      <button :disabled="!permissions.join || busy" @click="openForm('join')">加入会议</button>
      <button :disabled="!permissions.schedule || busy" @click="openForm('schedule')">预约会议</button>
      <span v-if="configReady && !permissions.start && !permissions.join && !permissions.schedule" class="muted">会议功能尚未开通，可在权限页申请</span>
    </div>

    <div class="list-heading">
      <nav aria-label="会议列表">
        <button :class="{ selected: kind === 'rooms' }" :aria-pressed="kind === 'rooms'" @click="changeKind('rooms')">我的会议</button>
        <button :class="{ selected: kind === 'history' }" :aria-pressed="kind === 'history'" @click="changeKind('history')">参与记录</button>
      </nav>
      <button class="text-button" :disabled="loading || busy" @click="load(true)">{{ loading ? '更新中…' : '刷新' }}</button>
    </div>
    <p v-if="error" class="feedback error" role="alert">{{ error }}</p>
    <p v-if="notice" class="feedback" role="status">{{ notice }}</p>
    <div v-if="!rows.length" class="empty" :aria-busy="loading">
      <h2>{{ loading ? '正在加载会议' : error ? '暂时无法加载' : '还没有会议记录' }}</h2>
      <p>{{ loading ? '请稍候' : error ? '你可以重新加载，已填写的内容会保留。' : '发起一场会议，或提前预约并分享邀请。' }}</p>
      <button v-if="error" @click="load(true)">重新加载</button>
    </div>
    <ul v-else class="agenda">
      <li v-for="row in displayRows" :key="meetingKey(row)" class="meeting-row">
        <div class="row-main">
          <div class="row-title"><h2>{{ row.title || 'LINKX 会议' }}</h2><span class="status" :class="{ ongoing: row.status === 'active' }">{{ meetingStatus(row) }}</span></div>
          <p>{{ meetingTime(row.scheduled_start_at || row.started_at || row.created_at) || '时间待确认' }}<span v-if="row.scheduled_start_at || row.started_at || row.created_at"> · 北京时间</span></p>
          <button class="code-button" :disabled="busy" @click="copyCode(row)">会议号 {{ row.meeting_code }} <span>复制</span></button>
        </div>
        <div class="row-actions">
          <button v-if="isMeetingOpen(row) && permissions.invite" :disabled="busy" @click="openInvite(row)">邀请</button>
          <button v-if="ownsScheduledMeeting(row, getIMUserID()) && permissions.start" class="primary-soft" :disabled="busy" @click="startAppointment(row)">主持会议</button>
          <button v-else-if="isMeetingOpen(row) && (permissions.join || String(row.creator_id || '') === String(getIMUserID()))" class="primary-soft" :disabled="busy" @click="openForm('join', row)">进入</button>
          <details v-if="ownsScheduledMeeting(row, getIMUserID())" class="meeting-more">
            <summary :aria-disabled="busy" @click="busy && $event.preventDefault()">更多</summary>
            <div class="meeting-menu">
              <button v-if="permissions.schedule" :disabled="busy" @click="openEdit(row, $event)">修改预约</button>
              <button class="danger-text" :disabled="busy" @click="openCancel(row, $event)">取消预约</button>
            </div>
          </details>
        </div>
      </li>
    </ul>
    <div v-if="hasMore && rows.length" class="load-more"><button :disabled="loading || busy" @click="load(false)">{{ loading ? '加载中…' : '加载更多' }}</button></div>

    <DesktopMeetingAccess v-if="accessVisible" @close="accessVisible = false" @changed="load(true)" />
    <div v-if="form" class="dialog-backdrop" @click.self="closeForm">
      <section ref="formDialog" class="meeting-dialog" role="dialog" aria-modal="true" aria-labelledby="meeting-form-title" tabindex="-1" @keydown="trapMeetingDialogFocus" @keydown.esc="closeForm">
        <header><h2 id="meeting-form-title">{{ formTitle }}</h2><button class="text-button" :disabled="busy" aria-label="关闭" @click="closeForm">关闭</button></header>
        <form @submit.prevent="submit">
          <template v-if="form === 'join'">
            <label>会议号或邀请信息<textarea v-model="fields.code" rows="2" maxlength="2000" autofocus required :disabled="busy" placeholder="粘贴会议号或完整邀请" @input="onJoinInviteInput"></textarea></label>
            <label>会中名称<input v-model="fields.displayName" maxlength="80" required :disabled="busy" autocomplete="nickname" /></label>
          </template>
          <label v-else>会议主题<input v-model="fields.title" maxlength="120" required :disabled="busy" autofocus /></label>
          <label v-if="form === 'schedule' || form === 'edit'">开始时间（你的本地时间）<input v-model="fields.start" type="datetime-local" required :disabled="busy" /></label>
          <label v-if="form !== 'edit'">入会密码<span class="muted">{{ form === 'join' ? '（加密会议必填，验证后再连接）' : '（可选）' }}</span><input v-model="fields.password" type="password" maxlength="64" autocomplete="off" spellcheck="false" :disabled="busy" /></label>
          <p class="form-hint">{{ form === 'edit' ? '仅修改主题与时间，会议号和原密码保持不变。保存后请重新分享邀请。' : form === 'schedule' ? '预约不会开启摄像头或麦克风，保存后即可分享。' : form === 'join' ? '设置了密码的会议必须先验证密码，通过后再进入房间。' : '进入会议后再按会议提示开启摄像头或麦克风。' }}</p>
          <p v-if="formError" class="feedback error" role="alert">{{ formError }}</p>
          <footer><button type="button" :disabled="busy" @click="closeForm">取消</button><button type="submit" class="primary" :disabled="busy">{{ busy ? '处理中…' : form === 'edit' ? '保存修改' : form === 'schedule' ? '保存预约' : form === 'create' ? '创建并进入' : '进入会议' }}</button></footer>
        </form>
      </section>
    </div>

    <div v-if="cancelTarget" class="dialog-backdrop" @click.self="closeCancel">
      <section ref="cancelDialog" class="meeting-dialog" role="dialog" aria-modal="true" aria-labelledby="meeting-cancel-title" tabindex="-1" @keydown="trapMeetingDialogFocus" @keydown.esc="closeCancel">
        <header><h2 id="meeting-cancel-title">取消这场预约？</h2><button class="text-button" :disabled="busy" @click="closeCancel">关闭</button></header>
        <p class="cancel-title">{{ cancelTarget.title || 'LINKX 会议' }}</p>
        <p class="form-hint">会议号 {{ cancelTarget.meeting_code }} · {{ meetingTime(cancelTarget.scheduled_start_at) }}（北京时间）</p>
        <p class="form-hint">取消后，已分享的邀请将无法继续进入这场会议。此操作不会删除会议记录。</p>
        <p v-if="cancelError" class="feedback error" role="alert">{{ cancelError }}</p>
        <footer><button :disabled="busy" @click="closeCancel">保留预约</button><button class="danger-button" :disabled="busy" @click="confirmCancel">{{ busy ? '正在取消…' : '确认取消预约' }}</button></footer>
      </section>
    </div>

    <div v-if="invitation" class="dialog-backdrop" @click.self="closeInvitation">
      <section ref="inviteDialog" class="meeting-dialog invitation-dialog" role="dialog" aria-modal="true" aria-labelledby="meeting-invite-title" tabindex="-1" @keydown="trapMeetingDialogFocus" @keydown.esc="closeInvitation">
        <header><h2 id="meeting-invite-title">邀请参会</h2><button class="text-button" :disabled="busy" @click="closeInvitation">关闭</button></header>
        <pre class="invitation-text">{{ meetingInvitation(invitation) }}</pre>
        <div class="invite-actions"><button :disabled="busy" @click="copyInvitation">复制完整邀请</button><button class="primary-soft" :disabled="busy || recipientsLoading" @click="loadRecipients">发送给好友或群</button></div>
        <div v-if="recipientsShown" class="recipients">
          <label class="search-label">选择接收人<input v-model="recipientQuery" placeholder="搜索好友或群名称" /></label>
          <p v-if="recipientsLoading" class="muted">正在加载联系人…</p>
          <p v-else-if="!filteredRecipients.length" class="muted">没有匹配的好友或群聊</p>
          <ul><li v-for="target in filteredRecipients" :key="`${target.type}:${target.id}`"><button :disabled="busy" :class="{ picked: chosen && chosen.id === target.id && chosen.type === target.type }" @click="chosen = target">{{ target.name }}<span>{{ target.type === 'group' ? '群聊' : '好友' }}</span></button></li></ul>
          <footer v-if="chosen"><span>发送给 {{ chosen.name }}？</span><button class="primary" :disabled="busy" @click="sendInvitation">{{ busy ? '正在发送…' : '确认发送' }}</button></footer>
        </div>
        <p v-if="inviteError" class="feedback error" role="alert">{{ inviteError }}</p>
        <p v-if="inviteNotice" class="feedback" role="status">{{ inviteNotice }}</p>
      </section>
    </div>
  </section>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, reactive, ref, watch } from 'vue'
import { createDesktopMediaBusiness } from '../services/desktopMediaBusiness.js'
import { getIMUserID, getAuthSessionID, getUserInfo } from '../../utils/storage.js'
import * as sdk from '../../composables/useIMSDK.js'
import { SessionType, CustomType } from '../../config/constants.js'
import DesktopMeetingAccess from './DesktopMeetingAccess.vue'
import { copyMeetingInvitation, createDesktopMeetings, createMeetingInvitationSender, loadMeetingRecipients, isMeetingOpen, localScheduleInput, meetingDialogTargets, meetingError, meetingInvitation, meetingKey, meetingPermissions, meetingRoomUrl, meetingStatus, meetingTime, ownsScheduledMeeting, parseMeetingCode, parseMeetingPassword, sortMeetingAgenda, trapMeetingDialogFocus } from '../services/desktopMeetings.js'

const props = defineProps({ active: { type: Boolean, default: true } })
const emit = defineEmits(['navigate'])
const owner = () => `${getIMUserID()}|${getAuthSessionID()}`
const initialOwner = owner()
let disposed = false, generation = 0, requestId = 0, invitationId = 0, sendInvite = null
const current = () => !disposed && props.active && Boolean(getIMUserID()) && owner() === initialOwner
const {get,post,dispose:disposeBusiness} = createDesktopMediaBusiness(current)
const api = createDesktopMeetings({ get, post, current, scope: () => generation, getOwner: getIMUserID })
const permissions = ref({ start: false, join: false, schedule: false, invite: false })
const rows = ref([]), kind = ref('rooms'), page = ref(0), hasMore = ref(false)
const loading = ref(false), configReady = ref(false), busy = ref(false), error = ref(''), notice = ref('')
const form = ref(''), formError = ref(''), fields = reactive({ title: '', code: '', password: '', start: '', displayName: '' })
const formDialog = ref(null), inviteDialog = ref(null), cancelDialog = ref(null)
const accessVisible = ref(false)
const editTarget = ref(null), cancelTarget = ref(null), cancelError = ref('')
let returnFocus = null
const invitation = ref(null), inviteError = ref(''), inviteNotice = ref(''), chosen = ref(null)
const recipients = ref([]), recipientsLoading = ref(false), recipientsShown = ref(false), recipientQuery = ref('')
const formTitle = computed(() => ({ create: '发起会议', join: '加入会议', schedule: '预约会议', edit: '修改预约' })[form.value])
const displayRows = computed(() => kind.value === 'rooms' ? sortMeetingAgenda(rows.value) : rows.value)
const filteredRecipients = computed(() => recipients.value.filter(row => row.name.toLowerCase().includes(recipientQuery.value.trim().toLowerCase())))
const valid = epoch => current() && epoch === generation

async function load(reset = true) {
  if (!current() || (loading.value && !reset)) return
  const epoch = generation, serial = ++requestId, requestedKind = kind.value, next = reset ? 1 : page.value + 1
  loading.value = true
  error.value = ''
  try {
    if (reset) {
      permissions.value = { start: false, join: false, schedule: false, invite: false }
      configReady.value = false
      const config = await api.config()
      if (!valid(epoch) || serial !== requestId) return
      permissions.value = meetingPermissions(config)
      configReady.value = true
    }
    const result = await api.list(requestedKind, next)
    if (!valid(epoch) || serial !== requestId) return
    const previous = reset ? [] : rows.value
    rows.value = [...new Map([...previous, ...result.items].map(row => [meetingKey(row), row])).values()]
    page.value = next; hasMore.value = result.hasMore
  } catch (failure) {
    if (valid(epoch) && serial === requestId) error.value = meetingError(failure, '会议暂时无法更新，请重试')
  } finally { if (valid(epoch) && serial === requestId) loading.value = false }
}
function changeKind(next) {
  if (next === kind.value || busy.value) return
  kind.value = next; rows.value = []; page.value = 0; hasMore.value = false
  void load(true)
}
function advanced() { if (current()) accessVisible.value = true }
async function startAppointment(row) {
  if (!current() || busy.value) return
  const confirmation = await uni.showModal({ title: '主持预约会议', content: '以主持人身份进入。预约会议仍按预约时间开始计时。', confirmText: '进入会议' })
  if (!confirmation.confirm || !current() || busy.value) return
  const epoch = generation
  busy.value = true; error.value = ''
  try { const result = await api.startScheduled(row); if(valid(epoch)) emit('navigate', {url: meetingRoomUrl(result, {displayName: getUserInfo()?.nickname || ''})}) }
  catch(failure) { if(valid(epoch)) error.value = meetingError(failure, '开会结果尚未确认，请刷新会议列表后再操作') }
  finally { if(valid(epoch)) busy.value = false }
}
function openForm(mode, row = null) {
  if (!current() || busy.value) return
  form.value = mode; editTarget.value = null; formError.value = ''; notice.value = ''
  const profile = getUserInfo() || {}
  const soon = new Date(Date.now() + 30 * 60 * 1000)
  const local = new Date(soon.getTime() - soon.getTimezoneOffset() * 60000).toISOString().slice(0, 16)
  Object.assign(fields, { title: '快速会议', code: row?.meeting_code || '', password: '', start: local, displayName: profile.nickname || profile.username || '' })
}
function closeForm() { if (!busy.value) { form.value = ''; editTarget.value = null } }
function closeMenu(event) {
  const menu = event?.currentTarget?.closest('details')
  menu?.removeAttribute('open')
  // The menu action is now hidden. Preserve a visible return target before
  // the dialog watcher captures focus, including after an awaited edit read.
  menu?.querySelector('summary')?.focus()
}
async function openEdit(row, event) {
  closeMenu(event)
  if (!current() || busy.value || !ownsScheduledMeeting(row, getIMUserID())) return
  const epoch = generation
  busy.value = true; error.value = ''; notice.value = '正在核对预约信息…'
  try {
    const fresh = await api.prepareEdit({ ...row })
    if (!valid(epoch)) return
    Object.assign(fields, { title: String(fresh.title || ''), start: localScheduleInput(fresh.scheduled_start_at), password: '', code: '', displayName: '' })
    editTarget.value = fresh; formError.value = ''; form.value = 'edit'; notice.value = ''
  } catch (failure) { if (valid(epoch)) { notice.value = ''; error.value = meetingError(failure, '预约信息暂时无法读取，请刷新后重试') } }
  finally { if (valid(epoch)) busy.value = false }
}
function openCancel(row, event) {
  closeMenu(event)
  if (!current() || busy.value || !ownsScheduledMeeting(row, getIMUserID())) return
  cancelTarget.value = { ...row }; cancelError.value = ''; notice.value = ''
}
function closeCancel() { if (!busy.value) cancelTarget.value = null }
async function confirmCancel() {
  if (!current() || busy.value || !cancelTarget.value) return
  const epoch = generation, target = { ...cancelTarget.value }
  busy.value = true; cancelError.value = ''
  try {
    await api.cancelSchedule(target)
    if (!valid(epoch)) return
    cancelTarget.value = null; notice.value = '预约已取消'
    await load(true)
  } catch (failure) { if (valid(epoch)) cancelError.value = meetingError(failure, '暂未确认取消结果，请关闭窗口并刷新会议列表后再操作') }
  finally { if (valid(epoch)) busy.value = false }
}
function onJoinInviteInput() {
  if (form.value !== 'join') return
  const raw = String(fields.code || '')
  try {
    const parsed = parseMeetingCode(raw)
    if (raw.includes('会议号') && parsed) fields.code = parsed
  } catch {}
  const pasted = parseMeetingPassword(raw)
  if (pasted && !String(fields.password || '').trim()) fields.password = pasted
}
function openInvitation(code) {
  if (!current() || busy.value) return false
  try {
    const meetingCode = parseMeetingCode(code)
    openForm('join', { meeting_code: meetingCode })
    const pasted = parseMeetingPassword(code)
    if (pasted) fields.password = pasted
    return true
  } catch (failure) { error.value = meetingError(failure); return false }
}
function openRoute(path, params = {}) { if(path === '/pages/meeting/entry') { if(params.meeting_code) return openInvitation(params.meeting_code); return true } if(path.includes('permission') || path.includes('application')) { advanced(); return true } return false }
defineExpose({ openInvitation, openRoute, openInvite })
async function submit() {
  if (busy.value || !current()) return
  if (typeof document !== 'undefined') document.activeElement?.blur?.()
  busy.value = true; formError.value = ''
  const epoch = generation, mode = form.value, input = { ...fields }
  try {
    if (mode === 'edit') {
      await api.updateSchedule({ ...editTarget.value }, input)
      if (!valid(epoch)) return
      form.value = ''; editTarget.value = null; notice.value = '预约已更新，请重新分享邀请'
      await load(true)
    } else if (mode === 'schedule') {
      const row = await api.schedule(input)
      if (!valid(epoch)) return
      form.value = ''; kind.value = 'rooms'; notice.value = '预约已保存，可直接分享邀请'
      await load(true)
      if (valid(epoch)) await openInvite(row)
    } else {
      if (mode === 'join' && !input.displayName.trim()) { formError.value = '请输入会中名称'; return }
      const row = mode === 'create' ? await api.create(input) : await api.prepareJoin(input.code, input.password)
      if (!valid(epoch)) return
      form.value = ''
      emit('navigate', { url: meetingRoomUrl(row, { displayName: input.displayName.trim(), password: input.password }) })
    }
  } catch (failure) {
    if (valid(epoch)) formError.value = meetingError(failure, mode === 'join' ? '暂时无法进入会议，请检查会议号后重试' : mode === 'edit' ? '暂未确认修改结果，请关闭窗口并刷新会议列表后再操作' : '暂未确认保存结果，请先关闭窗口并刷新会议列表，避免重复创建')
  } finally { if (valid(epoch)) busy.value = false }
}
function writeClipboard(text) {
  if (globalThis.navigator?.clipboard?.writeText) return navigator.clipboard.writeText(text)
  return new Promise((resolve, reject) => uni.setClipboardData({ data: text, success: resolve, fail: reject }))
}
async function copyCode(row) {
  if (busy.value || !current()) return
  const epoch = generation
  try { await writeClipboard(String(row.meeting_code)); if (valid(epoch)) notice.value = '会议号已复制' }
  catch { if (valid(epoch)) error.value = '复制失败，请检查浏览器剪贴板权限后重试' }
}
async function openInvite(row) {
  if (!current()) return
  const epoch = generation, id = ++invitationId
  invitation.value = null; inviteError.value = ''; inviteNotice.value = ''; recipientsShown.value = false; recipientsLoading.value = false; recipients.value = []; recipientQuery.value = ''; chosen.value = null
  try {
    const fresh = await api.invitation(row)
    if (!valid(epoch) || id !== invitationId) return
    invitation.value = fresh
    sendInvite = createMeetingInvitationSender({ sdk, getOwner: getIMUserID, current: () => valid(epoch) && id === invitationId && Boolean(invitation.value), refreshInvitation: () => api.invitation(fresh), groupSessionType: SessionType.Group, customType: CustomType.MeetingInvite })
  } catch (failure) { if (valid(epoch) && id === invitationId) error.value = meetingError(failure, '邀请信息加载失败，请重试') }
}
function closeInvitation() { if (!busy.value) { ++invitationId; invitation.value = null; sendInvite = null } }
async function copyInvitation() {
  if (!invitation.value || busy.value || !current()) return
  const epoch = generation, id = invitationId
  const stillOpen = () => valid(epoch) && id === invitationId
  inviteError.value = ''; inviteNotice.value = ''
  try { if (await copyMeetingInvitation(invitation.value, writeClipboard, stillOpen)) inviteNotice.value = '邀请信息已复制，可粘贴分享' }
  catch { if (stillOpen()) inviteError.value = '复制失败，请检查浏览器剪贴板权限后重试' }
}
async function loadRecipients() {
  if (!current() || recipientsLoading.value || busy.value) return
  const epoch = generation, id = invitationId
  recipientsShown.value = true; recipientsLoading.value = true; inviteError.value = ''
  try {
    const list = await loadMeetingRecipients({ sdk, getOwner: getIMUserID, current: () => valid(epoch) && id === invitationId && Boolean(invitation.value) })
    if (valid(epoch) && id === invitationId) recipients.value = list
  } catch (failure) { if (valid(epoch) && id === invitationId) inviteError.value = meetingError(failure, '联系人加载失败，请重试') }
  finally { if (valid(epoch) && id === invitationId) recipientsLoading.value = false }
}
async function sendInvitation() {
  if (!current() || busy.value || !chosen.value || !sendInvite) return
  const epoch = generation, id = invitationId, target = { ...chosen.value }
  busy.value = true; inviteError.value = ''; inviteNotice.value = ''
  try { await sendInvite(target); if (valid(epoch) && id === invitationId) { inviteNotice.value = `已发送给 ${target.name}`; chosen.value = null } }
  catch (failure) { if (valid(epoch) && id === invitationId) inviteError.value = meetingError(failure, '邀请未发送成功，可重试原邀请') }
  finally { if (valid(epoch)) busy.value = false }
}
watch(() => props.active, active => {
  generation += 1; requestId += 1; invitationId += 1
  loading.value = false; busy.value = false; form.value = ''; editTarget.value = null; cancelTarget.value = null; invitation.value = null; recipientsLoading.value = false; accessVisible.value = false
  if (active) void load(true)
}, { immediate: true })
watch(() => Boolean(form.value || invitation.value || cancelTarget.value), async (visible, previous) => {
  const epoch = generation
  if (visible && !previous && typeof document !== 'undefined') returnFocus = document.activeElement
  await nextTick()
  if (!valid(epoch)) return
  if (visible) {
    const dialog = formDialog.value || inviteDialog.value || cancelDialog.value
    const input = dialog?.querySelector('input:not([disabled]), textarea:not([disabled])')
    ;(input || meetingDialogTargets(dialog)[0] || dialog)?.focus()
  } else if (returnFocus?.isConnected) { returnFocus.focus(); returnFocus = null }
})
onBeforeUnmount(() => { disposed = true; generation += 1; requestId += 1; invitationId += 1; disposeBusiness() })
</script>

<style scoped>
.pc-meetings{height:100%;overflow:auto;box-sizing:border-box;padding:28px 32px;color:var(--pc-ink,#14213a);font-family:var(--linkx-font-sans);font-size:14px;background:#fff}.meeting-heading,.list-heading,.row-title,.row-actions,.meeting-actions,.meeting-dialog header,.meeting-dialog footer,.invite-actions{display:flex;align-items:center;gap:12px}.meeting-heading,.list-heading,.meeting-dialog header{justify-content:space-between}.meeting-heading h1{font-size:26px;margin:0;font-weight:600}.meeting-heading p,.row-main p{color:var(--pc-muted,#65758b);margin:6px 0 0}.meeting-actions{padding:24px 0;flex-wrap:wrap}.pc-meetings button{font:inherit;line-height:1.4;border:1px solid var(--pc-line,#e5eaf1);background:#fff;border-radius:8px;padding:9px 15px;cursor:pointer;color:inherit;margin:0;min-height:38px;white-space:nowrap}.pc-meetings button::after{border:0}.pc-meetings button:hover{background:#f4f7fc}.pc-meetings button:focus-visible,.pc-meetings input:focus-visible,.pc-meetings textarea:focus-visible{outline:2px solid var(--pc-blue,#165dff);outline-offset:3px}.pc-meetings button:disabled{opacity:.48;cursor:default}.pc-meetings button.primary{background:var(--pc-blue,#165dff);border-color:var(--pc-blue,#165dff);color:#fff}.pc-meetings button.primary-soft{background:#eef4ff;color:var(--pc-blue,#165dff);border-color:#e0eaff}.pc-meetings button.text-button{border:0;background:transparent;color:var(--pc-muted,#65758b);padding:8px}.list-heading{border-bottom:1px solid var(--pc-line,#e5eaf1);padding:0 0 10px}.list-heading nav{display:flex;gap:4px}.list-heading nav button{border:0;background:none;color:var(--pc-muted,#65758b)}.list-heading nav .selected{background:#eef4ff;color:var(--pc-blue,#165dff);font-weight:600}.agenda,.recipients ul{list-style:none;margin:0;padding:0}.meeting-row{display:flex;align-items:center;gap:24px;padding:22px 0;border-bottom:1px solid var(--pc-line,#e5eaf1)}.row-main{flex:1;min-width:0}.row-title h2{font-size:16px;font-weight:600;margin:0;overflow-wrap:anywhere}.status{font-size:12px;color:var(--pc-muted,#65758b);white-space:nowrap}.status.ongoing{color:#168352}.pc-meetings button.code-button{border:0;min-height:30px;padding:5px 0 0;color:var(--pc-muted,#65758b);font-size:13px;background:none}.code-button span{padding-left:10px;color:var(--pc-blue,#165dff)}.muted,.form-hint{color:var(--pc-muted,#65758b)}.empty{padding:70px 20px;text-align:center}.empty h2{font-size:18px}.empty p{color:var(--pc-muted,#65758b);line-height:1.8}.feedback{padding:10px 12px;color:#17673b;background:#eff9f3;border-radius:6px;line-height:1.6;margin:12px 0;overflow-wrap:anywhere}.feedback.error{background:#fff3ef;color:#aa3f25}.load-more{text-align:center;padding:20px}.dialog-backdrop{position:fixed;inset:0;z-index:1200;display:flex;justify-content:center;align-items:center;padding:24px;background:rgba(18,30,50,.3);box-sizing:border-box}.meeting-dialog{background:white;border:1px solid var(--pc-line,#e5eaf1);border-radius:14px;max-width:480px;width:100%;max-height:calc(100dvh - 48px);overflow:auto;padding:24px;box-sizing:border-box}.meeting-dialog h2{font-size:20px;margin:0}.meeting-dialog label{display:block;font-weight:500;margin-top:18px;line-height:1.7}.meeting-dialog input,.meeting-dialog textarea{font:inherit;display:block;width:100%;border:1px solid #ccd5e2;border-radius:7px;padding:11px;box-sizing:border-box;margin-top:6px;color:var(--pc-ink,#14213a);background:white;min-height:42px}.meeting-dialog textarea{resize:vertical}.meeting-dialog footer{justify-content:flex-end;margin-top:24px}.form-hint{font-size:13px;line-height:1.7}.invitation-text{font:inherit;white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.9;padding:16px;background:#f6f8fc;border-radius:8px}.invite-actions{flex-wrap:wrap}.recipients ul{max-height:220px;overflow:auto;margin-top:10px}.recipients li button{display:flex;justify-content:space-between;width:100%;border:0;text-align:left;white-space:normal}.recipients li span{color:var(--pc-muted,#65758b);font-size:12px;margin-left:12px}.recipients li .picked{background:#eef4ff;color:var(--pc-blue,#165dff)}.recipients footer{justify-content:space-between}.recipients footer>span{min-width:0;overflow-wrap:anywhere}@media(max-width:760px){.pc-meetings{padding:20px 16px}.meeting-heading{align-items:flex-start}.meeting-row{gap:12px;flex-wrap:wrap}.row-actions{margin-left:auto}.row-title{align-items:flex-start;flex-wrap:wrap}.dialog-backdrop{padding:12px}.meeting-dialog{max-height:calc(100dvh - 24px);padding:20px}.meeting-heading h1{font-size:24px}}
.meeting-more{position:relative}.meeting-more summary{list-style:none;padding:10px 8px;cursor:pointer;color:var(--pc-muted,#65758b);font-size:13px}.meeting-more summary::-webkit-details-marker{display:none}.meeting-more summary:focus-visible{outline:2px solid var(--pc-blue,#165dff);outline-offset:2px;border-radius:4px}.meeting-more summary[aria-disabled=true]{opacity:.48;cursor:default}.meeting-menu{position:absolute;right:0;top:100%;min-width:132px;padding:5px;z-index:5;border:1px solid var(--pc-line,#e5eaf1);border-radius:8px;background:#fff}.pc-meetings .meeting-menu button{width:100%;border:0;text-align:left}.pc-meetings .danger-text{color:#b33d43}.pc-meetings .danger-button{background:#b83c47;border-color:#b83c47;color:#fff}.cancel-title{font-size:16px;font-weight:600;margin-top:22px;overflow-wrap:anywhere}
</style>
