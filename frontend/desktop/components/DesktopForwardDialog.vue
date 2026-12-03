<template>
  <div v-if="active && message" class="forward-backdrop" @mousedown.self="requestClose">
    <section ref="dialog" class="forward-dialog" role="dialog" aria-modal="true" aria-labelledby="pc-forward-title" tabindex="-1" @keydown="handleKeys">
      <header><div><h2 id="pc-forward-title">转发给</h2><p>{{messages.length>1?`${forwardMode==='merge'?'合并':'逐条'}转发 ${messages.length} 条消息`:'选择好友或群聊，转发这条消息。'}}</p></div><button class="close-button" :disabled="state.busy" aria-label="关闭转发" @click="requestClose">×</button></header>
      <div class="source-preview"><span>消息</span><p>{{ preview }}</p></div>
      <div class="search-row"><input ref="searchInput" v-model="query" type="search" placeholder="搜索好友或群聊" aria-label="搜索转发对象" :disabled="state.busy" /><button :disabled="loading || state.busy" @click="load">{{ loading ? '加载中…' : '刷新' }}</button></div>
      <div class="target-tabs" aria-label="筛选转发对象"><button v-for="tab in tabs" :key="tab.key" :class="{ selected: filter === tab.key }" :aria-pressed="filter === tab.key" :disabled="state.busy" @click="filter = tab.key">{{ tab.label }}</button><span>已选 {{ selected.length }} 个</span></div>
      <p v-if="error" class="forward-error" role="alert">{{ error }}</p>
      <div class="target-list" aria-label="可选好友和群聊">
        <p v-if="loading && !targets.length" class="empty" role="status">正在加载联系人…</p>
        <p v-else-if="!visibleTargets.length" class="empty">{{ query ? '没有找到匹配的好友或群聊' : '暂无可选择的好友或群聊' }}</p>
        <label v-for="target in visibleTargets" :key="target.key" class="target-row" :class="{ checked: selected.includes(target.key) }">
          <span class="target-avatar" :class="{ group: target.kind === 'group' }" aria-hidden="true">{{ initials(target.name) }}</span>
          <span class="target-name"><strong>{{ target.name }}</strong><small>{{ target.kind === 'group' ? '群聊' : '好友' }}<template v-if="resultFor(target.key)"> · {{ statusText(resultFor(target.key).status) }}</template></small><small v-if="resultFor(target.key)?.error" class="target-error">{{ resultFor(target.key).error }}</small></span>
          <input v-model="selected" type="checkbox" :value="target.key" :disabled="state.busy || resultFor(target.key)?.status === 'sent'" :aria-label="`选择${target.name}`" />
        </label>
      </div>
      <div v-if="state.notice" class="forward-notice" role="status">{{ state.notice }}</div>
      <div v-if="confirmClose" class="close-confirm" role="alert"><p>还有转发结果未确认。关闭前请先核对聊天记录，避免重新转发造成重复消息。</p><div><button @click="confirmClose = false">继续核对</button><button @click="close">仍然关闭</button></div></div>
      <footer><button :disabled="state.busy" @click="requestClose">{{ state.complete ? '完成' : '取消' }}</button><button v-if="state.retryCount" :disabled="state.busy || loading" @click="retry">重试未完成（{{ state.retryCount }}）</button><button class="primary" :disabled="loading || state.busy || !pendingSelection.length" @click="send">{{ state.busy ? '正在转发…' : `转发${pendingSelection.length ? `（${pendingSelection.length}）` : ''}` }}</button></footer>
    </section>
  </div>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import * as sdk from '@/composables/useIMSDK.js'
import { getAuthSessionID, getHiddenCustomerServiceUserIDs, getIMUserID } from '@/utils/storage.js'
import { getAuthoritativeGroupMembership } from '@/api/openim.js'
import { createDesktopForward, forwardError, forwardPreview, trapForwardFocus } from '../services/desktopForward.js'

const props = defineProps({ message: { type: Object, default: null }, messages:{type:Array,default:()=>[]},forwardMode:{type:String,default:'individual'},contextKey: { type: [String, Number], default: '' }, active: { type: Boolean, default: true } })
const emit = defineEmits(['close', 'sent'])
const dialog = ref(null), searchInput = ref(null), targets = ref([]), selected = ref([]), query = ref(''), filter = ref('all'), error = ref(''), loading = ref(false), confirmClose = ref(false)
const state = ref({ busy: false, notice: '', retryCount: 0, results: [], complete: false, unknown: 0 })
const tabs = [{ key: 'all', label: '全部' }, { key: 'friend', label: '好友' }, { key: 'group', label: '群聊' }]
const preview = computed(() => forwardPreview(props.message))
const visibleTargets = computed(() => targets.value.filter(target => (filter.value === 'all' || target.kind === filter.value) && (!query.value.trim() || target.name.toLocaleLowerCase().includes(query.value.trim().toLocaleLowerCase()))))
const pendingSelection = computed(() => selected.value.filter(key => resultFor(key)?.status !== 'sent'))
let service = null, disposed = false, stopped = false, hiddenClosed = false, generation = 0, returnFocus = null, identity = '', sourceContext = ''
function resultFor(key) { const rows=state.value.results.filter(result=>result.key===key);if(!rows.length)return null;return rows.find(item=>item.status!=='sent')||rows[0] }
function initials(name) { return Array.from(String(name || '?').trim()).slice(0, 1).join('') }
function statusText(status) { return ({ sent: '已转发', unknown: '送达待确认', failed: '未发送', pending: '等待转发' })[status] || '' }
function visible() { return typeof document === 'undefined' || !document.hidden }
function valid(epoch) { return !disposed && !stopped && visible() && props.active && props.message && epoch === generation && identity === `${getIMUserID()}|${getAuthSessionID()}` }
function restoreFocus() { if (!hiddenClosed && visible() && props.active && props.contextKey === sourceContext && identity === `${getIMUserID()}|${getAuthSessionID()}` && returnFocus?.isConnected && returnFocus.getClientRects().length) returnFocus.focus() }
function close() { stopped = true; generation++; service?.dispose(); emit('close'); restoreFocus() }
function visibilityChanged() {
  if (visible() || stopped) return
  // Invalidate immediately, independently of the parent's later Vue update.
  stopped = true; hiddenClosed = true; generation++; service?.dispose(); service = null
  loading.value = false; state.value = { ...state.value, busy: false }
  emit('close')
}
function requestClose() {
  if (state.value.busy) return
  if (state.value.results.some(result => result.status === 'unknown')) { confirmClose.value = true; return }
  close()
}
function handleKeys(event) {
  if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); requestClose(); return }
  trapForwardFocus(event)
}
async function load() {
  if (!service || loading.value || state.value.busy) return
  const epoch = generation, activeService = service
  loading.value = true; error.value = ''
  try {
    const values = await activeService.loadTargets()
    if (!valid(epoch)) return
    targets.value = values; selected.value = selected.value.filter(key => values.some(target => target.key === key))
  } catch (failure) { if (valid(epoch)) error.value = forwardError(failure) }
  finally { if (valid(epoch)) loading.value = false }
}
async function perform(action) {
  if (!service || state.value.busy || loading.value) return
  const epoch = generation, activeService = service
  error.value = ''; confirmClose.value = false
  try {
    const result = await action(activeService)
    if (valid(epoch) && result.confirmed.length) emit('sent', result)
  } catch (failure) { if (valid(epoch)) error.value = forwardError(failure) }
  finally { if (valid(epoch)) state.value = activeService.snapshot() }
}
function send() { return perform(value => value.send([...selected.value])) }
function retry() { return perform(value => value.retry()) }
watch(() => [props.active, props.contextKey, props.message?.clientMsgID], async () => {
  generation++; service?.dispose(); service = null
  targets.value = []; selected.value = []; query.value = ''; filter.value = 'all'; error.value = ''; loading.value = false; confirmClose.value = false
  state.value = { busy: false, notice: '', retryCount: 0, results: [], complete: false, unknown: 0 }
  if (stopped || !visible() || !props.active || !props.message) return
  const epoch = generation
  identity = `${getIMUserID()}|${getAuthSessionID()}`
  sourceContext = props.contextKey
  if (typeof document !== 'undefined' && !dialog.value?.contains(document.activeElement)) returnFocus = document.activeElement
  service = createDesktopForward({ sdk, getOwner: getIMUserID, getSession: getAuthSessionID, getMessage: () => props.message, getContext: () => props.contextKey, current: () => valid(epoch), isVisible: visible,
    getMessages:()=>props.messages.length?props.messages:[props.message],mode:props.forwardMode,
    hiddenIDs: getHiddenCustomerServiceUserIDs, getMembership: getAuthoritativeGroupMembership,
    getMembers: params => sdk.IMSDK.getSpecifiedGroupMembersInfo(params), onChange: value => { if (valid(epoch)) state.value = value },
  })
  void load()
  await nextTick()
  if (valid(epoch)) (searchInput.value || dialog.value)?.focus()
}, { immediate: true })
onMounted(() => { if (typeof document !== 'undefined') { document.addEventListener('visibilitychange', visibilityChanged); visibilityChanged() } })
onBeforeUnmount(() => { disposed = true; generation++; service?.dispose(); if (typeof document !== 'undefined') document.removeEventListener('visibilitychange', visibilityChanged); restoreFocus() })
</script>

<style scoped>
.forward-backdrop{position:fixed;inset:0;z-index:1200;display:flex;align-items:center;justify-content:center;padding:24px;background:#14213a52;font-family:var(--linkx-font-sans);color:var(--pc-ink,#14213a)}
.forward-dialog{display:flex;flex-direction:column;width:min(560px,100%);max-height:min(760px,calc(100dvh - 48px));border:1px solid var(--pc-line,#e5eaf1);border-radius:16px;background:#fff;overflow:hidden;outline:0}
header{display:flex;justify-content:space-between;gap:16px;align-items:flex-start;padding:22px 24px 16px}h2{margin:0;font-family:var(--linkx-font-display);font-size:21px;font-weight:600}header p{margin:7px 0 0;color:var(--pc-muted,#65758b);font-size:13px}.forward-dialog button{border:1px solid var(--pc-line,#e5eaf1);border-radius:8px;min-height:36px;padding:7px 12px;background:#fff;color:var(--pc-ink,#14213a);font:inherit;font-size:13px;cursor:pointer}.forward-dialog button:disabled{opacity:.5;cursor:default}.forward-dialog button:focus-visible,.forward-dialog input:focus-visible{outline:2px solid var(--pc-blue,#165dff);outline-offset:2px}.forward-dialog .close-button{border:0;font-size:24px;padding:0;width:32px;min-height:32px;color:var(--pc-muted,#65758b)}
.source-preview{margin:0 24px 16px;padding:11px 13px;background:#f5f7fb;border-radius:8px;font-size:13px;line-height:1.55}.source-preview span{font-size:11px;color:var(--pc-muted,#65758b)}.source-preview p{margin:4px 0 0;white-space:pre-wrap;overflow-wrap:anywhere;max-height:74px;overflow:auto}.search-row{display:flex;gap:8px;padding:0 24px}.search-row input{min-width:0;flex:1;border:1px solid var(--pc-line,#e5eaf1);border-radius:8px;padding:10px 12px;font:inherit;font-size:13px;background:#fff}.target-tabs{display:flex;align-items:center;gap:8px;padding:12px 24px}.target-tabs button{border:0;background:#f5f7fb;min-height:31px;padding:5px 11px;font-size:12px}.target-tabs button.selected{color:var(--pc-blue,#165dff);background:#edf3ff}.target-tabs>span{margin-left:auto;font-size:12px;color:var(--pc-muted,#65758b)}
.target-list{min-height:100px;max-height:330px;flex:1;overflow:auto;padding:0 14px 8px;scrollbar-width:thin}.target-row{display:flex;align-items:center;gap:11px;padding:11px 10px;margin:2px 0;border-radius:9px;cursor:pointer}.target-row:hover,.target-row.checked{background:#f2f6fd}.target-avatar{width:37px;height:37px;flex-shrink:0;display:flex;align-items:center;justify-content:center;border-radius:11px;background:#eaf0fc;color:#496caa;font-weight:600}.target-avatar.group{background:#e8f4ef;color:#36715b}.target-name{flex:1;min-width:0}.target-name strong{display:block;font-size:13px;font-weight:500;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.target-name small{display:block;color:var(--pc-muted,#65758b);font-size:11px;line-height:1.5;margin-top:3px}.target-row input{width:17px;height:17px;accent-color:var(--pc-blue,#165dff)}.target-name .target-error,.forward-error{color:#ad493e}.forward-error{font-size:12px;line-height:1.6;margin:0 24px 10px}.empty{padding:24px 12px;text-align:center;font-size:13px;color:var(--pc-muted,#65758b)}
.forward-notice{padding:10px 24px;color:#496684;font-size:12px;line-height:1.6;background:#f6f9fd}.close-confirm{padding:12px 24px;background:#fff8eb;font-size:12px;line-height:1.6;color:#855c22}.close-confirm p{margin:0 0 8px}.close-confirm>div{display:flex;justify-content:flex-end;gap:8px}footer{display:flex;justify-content:flex-end;gap:8px;padding:16px 24px;border-top:1px solid var(--pc-line,#e5eaf1)}.forward-dialog .primary{background:var(--pc-blue,#165dff);border-color:var(--pc-blue,#165dff);color:#fff;min-width:84px}
@media(max-width:600px){.forward-backdrop{padding:12px}.forward-dialog{max-height:calc(100dvh - 24px)}header,.search-row,.target-tabs,footer{padding-left:16px;padding-right:16px}.source-preview{margin-left:16px;margin-right:16px}footer{flex-wrap:wrap}}
</style>
