<template>
  <section v-if="visible" ref="panel" class="pc-mention-picker" role="dialog" aria-label="提醒群成员" tabindex="-1" @keydown="onKeydown">
    <header><div><h3>提醒群成员</h3><p>最多选择 10 位，或提醒所有人</p></div><button type="button" class="pc-mention-close" aria-label="关闭成员选择" @click="close">×</button></header>
    <div v-if="selectedMembers.length" class="pc-mention-chips" aria-label="已选择的提醒对象">
      <button v-for="member in selectedMembers" :key="member.userID" type="button" :disabled="picking" :aria-label="`移除对 ${member.nickname} 的提醒`" @click="remove(member)"><span>@{{ member.nickname }}</span><span aria-hidden="true">×</span></button>
    </div>
    <label class="pc-mention-search"><span class="pc-mention-sr">搜索已加载群成员</span><input ref="searchInput" v-model="query" type="search" placeholder="搜索群成员名称" autocomplete="off" :disabled="picking" /></label>
    <p v-if="error" class="pc-mention-error" role="alert">{{ error }}</p>
    <p v-else-if="!loading && members.length && !all" class="pc-mention-state">暂时无法提醒所有人，可选择单个成员</p>
    <div class="pc-mention-options" :aria-busy="loading || picking">
      <button v-if="all && (!query.trim() || '所有人'.includes(query.trim()))" type="button" class="pc-mention-option pc-mention-all" :disabled="picking" @click="pick(all)"><span class="pc-mention-avatar">@</span><span class="pc-mention-name"><strong>所有人</strong><small>提醒群内全部成员</small></span><span v-if="selectedMembers.some(member => member.isAll)" class="pc-mention-selected">已选</span></button>
      <button v-for="member in filteredMembers" :key="member.userID" type="button" class="pc-mention-option" :disabled="picking" @click="pick(member)"><span class="pc-mention-avatar">{{ initial(member.nickname) }}</span><span class="pc-mention-name"><strong>{{ member.nickname }}</strong></span><span v-if="selectedMembers.some(selected => selected.userID === member.userID)" class="pc-mention-selected">已选</span></button>
      <p v-if="loading" class="pc-mention-state" role="status">正在加载群成员…</p>
      <p v-else-if="!filteredMembers.length && !error" class="pc-mention-state">{{ query.trim() ? hasMore ? '已加载的成员中没有匹配，可继续加载' : '没有找到这位群成员' : '暂无可选择的成员' }}</p>
    </div>
    <footer><span>{{ picking ? '正在确认成员…' : query.trim() && hasMore ? '搜索范围：已加载成员' : `已加载 ${members.length} 位成员` }}</span><button v-if="error" type="button" :disabled="loading || picking" @click="load(members.length === 0)">重试</button><button v-else-if="hasMore" type="button" :disabled="loading || picking" @click="load(false)">继续加载</button></footer>
  </section>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import * as sdk from '../../composables/useIMSDK.js'
import { getIMUserID, getAuthSessionID } from '../../utils/storage.js'
import { getAuthoritativeGroupMembership } from '../../api/openim.js'
import { createDesktopMentions, filterMentionMembers, mentionErrorMessage, mergeMentionSelection, normalizeMention } from '../services/desktopMentions.js'

const props = defineProps({ groupID: { type: String, required: true }, active: { type: Boolean, default: true }, contextKey: { type: [String, Number], required: true }, selected: { type: Array, default: () => [] } })
const emit = defineEmits(['pick', 'remove', 'close'])
const panel = ref(null), searchInput = ref(null), visible = ref(false), query = ref('')
const members = ref([]), all = ref(null), offset = ref(0), hasMore = ref(false), loading = ref(false), picking = ref(false), error = ref('')
const selectedMembers = computed(() => props.selected.map(normalizeMention).filter(Boolean))
const filteredMembers = computed(() => filterMentionMembers(members.value, query.value))
let service = null, generation = 0, disposed = false, returnFocus = null, activationIdentity = ''
const identity = () => JSON.stringify([getIMUserID(), getAuthSessionID()])
const current = () => !disposed && visible.value && props.active && identity() === activationIdentity && (typeof document === 'undefined' || !document.hidden)
const context = () => JSON.stringify([props.contextKey, props.groupID, getAuthSessionID()])
const valid = epoch => current() && generation === epoch
function initial(name) { return Array.from(name || '群').slice(0, 1).join('') }
function reset() { service?.dispose(); generation++; loading.value = false; picking.value = false; error.value = ''; members.value = []; all.value = null; offset.value = 0; hasMore.value = false; query.value = '' }
async function load(resetList = false) {
  if (!current() || !service || loading.value || picking.value) return
  const epoch = generation
  loading.value = true; error.value = ''
  try {
    const result = await service.loadPage({ groupID: props.groupID, offset: resetList ? 0 : offset.value })
    if (!valid(epoch)) return
    members.value = [...new Map([...(resetList ? [] : members.value), ...result.members].map(member => [member.userID, member])).values()]
    if (resetList) all.value = result.all
    offset.value = result.nextOffset; hasMore.value = result.hasMore
  } catch (failure) { if (valid(epoch) && !failure?.stale) error.value = mentionErrorMessage(failure) }
  finally { if (valid(epoch)) loading.value = false }
}
async function pick(member) {
  if (!current() || !service || picking.value) return
  const epoch = generation
  picking.value = true; error.value = ''
  try {
    mergeMentionSelection(props.selected, member)
    const picked = await service.resolvePick({ groupID: props.groupID, member })
    if (!valid(epoch)) return
    if (String(sdk.getLoginUserIDSync?.() || '') !== String(getIMUserID()) || sdk.isIMSessionReady?.() !== true) { error.value = '消息服务正在连接，请稍后重试'; return }
    emit('pick', picked)
    if (valid(epoch)) close()
  } catch (failure) { if (valid(epoch) && !failure?.stale) error.value = mentionErrorMessage(failure, '暂时无法选择这位成员，请重试') }
  finally { if (valid(epoch)) picking.value = false }
}
function remove(member) { if (current() && !picking.value) emit('remove', member.userID) }
function close() {
  if (!visible.value) return
  visible.value = false; service?.dispose(); generation++
  emit('close')
  if (props.active && (typeof document === 'undefined' || !document.hidden) && returnFocus?.isConnected && returnFocus.getClientRects().length) returnFocus.focus()
  returnFocus = null
}
function onKeydown(event) {
  if (event.isComposing || event.keyCode === 229) return
  if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); close(); return }
  const controls = [...(panel.value?.querySelectorAll('button:not([disabled]), input:not([disabled])') || [])].filter(element => element.getClientRects().length)
  const focused = typeof document !== 'undefined' ? document.activeElement : null
  if (event.key === 'Tab' && controls.length) {
    if (event.shiftKey && focused === controls[0]) { event.preventDefault(); controls.at(-1).focus() }
    else if (!event.shiftKey && focused === controls.at(-1)) { event.preventDefault(); controls[0].focus() }
  }
  if (!['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(event.key)) return
  const options = [...(panel.value?.querySelectorAll('.pc-mention-option:not([disabled])') || [])]
  if (!options.length || (['Home', 'End'].includes(event.key) && focused === searchInput.value)) return
  const index = options.indexOf(focused)
  const next = event.key === 'Home' ? 0 : event.key === 'End' ? options.length - 1 : event.key === 'ArrowDown' ? (index + 1) % options.length : index <= 0 ? options.length - 1 : index - 1
  event.preventDefault(); options[next].focus()
}
watch(() => [props.active, props.groupID, props.contextKey], async ([active, groupID]) => {
  reset(); visible.value = Boolean(active && groupID)
  if (!visible.value || disposed) return
  activationIdentity = identity()
  returnFocus = typeof document !== 'undefined' ? document.activeElement : null
  service = createDesktopMentions({ sdk, getOwner: getIMUserID, getContext: context, current, getMembership: getAuthoritativeGroupMembership })
  const epoch = generation
  void load(true)
  await nextTick()
  if (valid(epoch)) searchInput.value?.focus()
}, { immediate: true, flush: 'sync' })
function onVisibilityChange() { if (typeof document !== 'undefined' && document.hidden) close() }
onMounted(() => { if (typeof document !== 'undefined') document.addEventListener('visibilitychange', onVisibilityChange) })
onBeforeUnmount(() => { disposed = true; visible.value = false; service?.dispose(); generation++; if (typeof document !== 'undefined') document.removeEventListener('visibilitychange', onVisibilityChange) })
</script>

<style scoped>
.pc-mention-picker{position:absolute;left:0;bottom:calc(100% + 8px);z-index:30;width:360px;max-width:calc(100vw - 32px);max-height:min(460px,70dvh);display:flex;flex-direction:column;overflow:hidden;border:1px solid var(--pc-line,#e5eaf1);border-radius:12px;background:#fff;color:var(--pc-ink,#14213a);font:14px/1.5 var(--linkx-font-sans);text-align:left}.pc-mention-picker *{box-sizing:border-box}.pc-mention-picker header{display:flex;align-items:flex-start;justify-content:space-between;gap:12px;padding:16px 16px 10px}.pc-mention-picker h3{margin:0;font-size:15px;font-weight:600}.pc-mention-picker p{margin:4px 0 0;font-size:12px;color:var(--pc-muted,#65758b)}.pc-mention-picker button{min-width:0;min-height:0;width:auto;margin:0;border:0;background:transparent;color:inherit;font:inherit;cursor:pointer}.pc-mention-picker button:disabled{opacity:.5;cursor:default}.pc-mention-picker button:focus-visible,.pc-mention-picker input:focus-visible{outline:2px solid var(--pc-blue,#165dff);outline-offset:-2px}.pc-mention-picker .pc-mention-close{width:28px;height:28px;padding:0;font-size:21px;border-radius:6px;color:var(--pc-muted,#65758b)}.pc-mention-close:hover{background:#f0f4fa}.pc-mention-chips{display:flex;flex-wrap:wrap;gap:6px;padding:0 16px 10px;max-height:78px;overflow:auto}.pc-mention-picker .pc-mention-chips button{display:flex;gap:6px;padding:3px 7px;border-radius:5px;background:#edf3ff;color:var(--pc-blue,#165dff);font-size:12px;max-width:100%}.pc-mention-chips button>span:first-child{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}.pc-mention-search{display:block;padding:0 16px 10px}.pc-mention-search input{width:100%;height:36px;min-height:36px;padding:7px 10px;border:1px solid var(--pc-line,#e5eaf1);border-radius:7px;background:#f8faff;color:inherit;font:13px var(--linkx-font-sans)}.pc-mention-options{min-height:60px;overflow:auto;overscroll-behavior:contain;padding:0 8px 8px}.pc-mention-picker .pc-mention-option{display:flex;align-items:center;justify-content:flex-start;gap:10px;width:100%;min-height:46px;padding:7px 8px;border-radius:7px;text-align:left}.pc-mention-option:hover{background:#f0f5ff}.pc-mention-avatar{display:grid;place-items:center;width:30px;height:30px;flex:none;border-radius:9px;background:#edf2fa;color:#41628c;font-size:14px}.pc-mention-all .pc-mention-avatar{background:#e9f0ff;color:var(--pc-blue,#165dff)}.pc-mention-name{min-width:0;display:flex;flex-direction:column;flex:1}.pc-mention-name strong{overflow:hidden;white-space:nowrap;text-overflow:ellipsis;font-size:13px;font-weight:500}.pc-mention-name small,.pc-mention-selected{font-size:11px;color:var(--pc-muted,#65758b)}.pc-mention-picker .pc-mention-state{padding:16px 8px;text-align:center}.pc-mention-picker .pc-mention-error{margin:0 16px 8px;color:#aa3f25;line-height:1.6}.pc-mention-picker footer{display:flex;align-items:center;justify-content:space-between;gap:10px;min-height:38px;padding:7px 16px;border-top:1px solid var(--pc-line,#e5eaf1);font-size:11px;color:var(--pc-muted,#65758b)}.pc-mention-picker footer button{font-size:12px;padding:3px 0;color:var(--pc-blue,#165dff)}.pc-mention-sr{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}
</style>
