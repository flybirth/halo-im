<template>
  <div class="access-backdrop" @click.self="close"><section ref="dialog" class="access-dialog" role="dialog" aria-modal="true" aria-labelledby="meeting-access-title" tabindex="-1" @keydown="trapMeetingDialogFocus" @keydown.esc="close">
    <header><h2 id="meeting-access-title">会议权限</h2><button :disabled="busy" @click="$emit('close')">关闭</button></header>
    <p>已开通的权限无需重复申请。申请提交后由管理员审核。</p>
    <form @submit.prevent="submit"><div class="capabilities"><label v-for="item in choices" :key="item.key"><input :checked="permissions[item.key] || fields[`want_${item.key}`]" type="checkbox" :disabled="busy || !ready || permissions[item.key] || pending" @change="fields[`want_${item.key}`] = $event.target.checked" /><span>{{ item.name }}<small>{{ permissions[item.key] ? '已开通' : '未开通' }}</small></span></label></div>
      <template v-if="ready && !allOwned && !pending"><label class="reason">申请说明<textarea v-model="fields.description" maxlength="500" rows="3" :disabled="busy" placeholder="说明需要使用的会议能力" /></label><button class="primary" :disabled="busy || !fields.description.trim() || !chosen">{{ busy ? '提交中…' : '提交申请' }}</button></template>
      <p v-else-if="pending" role="status">申请正在审核中，请等待处理结果。</p><p v-else-if="allOwned" role="status">会议功能已全部开通。</p>
    </form>
    <div class="records-heading"><h3>申请记录</h3><button :disabled="busy || loading" @click="load(true)">刷新</button></div>
    <p v-if="error" class="error" role="alert">{{ error }}</p><p v-if="notice" role="status">{{ notice }}</p><p v-if="loading && !records.length">加载中…</p><p v-else-if="!records.length && !error">暂无申请记录</p>
    <ul><li v-for="row in records" :key="row.id"><div><strong>{{ applicationStatus(row.status) }}</strong><time>{{ row.created_at }}</time></div><p>{{ row.description || '未填写说明' }}</p><small v-if="row.remark || row.reject_reason">{{ row.remark || row.reject_reason }}</small></li></ul>
    <button v-if="hasMore" :disabled="loading || busy" @click="load(false)">加载更多</button>
  </section></div>
</template>
<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import { createDesktopMediaBusiness } from '../services/desktopMediaBusiness.js'
import { getIMUserID, getAuthSessionID } from '../../utils/storage.js'
import { createDesktopMeetings, meetingError, meetingPermissions, trapMeetingDialogFocus } from '../services/desktopMeetings.js'
const emit = defineEmits(['close', 'changed'])
function close() { if(!busy.value) emit('close') }
const dialog = ref(null), busy = ref(false), loading = ref(false), ready = ref(false), error = ref(''), notice = ref(''), records = ref([]), hasMore = ref(false), permissions = ref({})
const fields = reactive({ want_start: false, want_join: false, want_schedule: false, description: '' })
const choices = [{key:'start', name:'发起会议'}, {key:'join', name:'加入会议'}, {key:'schedule', name:'预约会议'}]
const allOwned = computed(() => choices.every(item => permissions.value[item.key]))
const pending = computed(() => records.value.some(row => row.status === 'pending'))
const chosen = computed(() => choices.some(item => !permissions.value[item.key] && fields[`want_${item.key}`]))
const owner = `${getIMUserID()}|${getAuthSessionID()}`
let disposed = false, page = 0, serial = 0, returnFocus = null
const current = () => !disposed && owner === `${getIMUserID()}|${getAuthSessionID()}`
const {get,post,dispose:disposeBusiness} = createDesktopMediaBusiness(current)
const api = createDesktopMeetings({get, post, current, getOwner:getIMUserID})
const applicationStatus = status => ({pending:'待审核',approved:'已通过',rejected:'未通过',revoked:'已收回'})[status] || '状态待确认'
async function load(reset = true) { if (loading.value || !current()) return; loading.value = true; error.value = ''; const id = ++serial, next = reset ? 1 : page + 1; try { if(reset) { const config = await api.config(); if(!current() || id !== serial) return; permissions.value = meetingPermissions(config); ready.value = true } const result = await api.applications(next); if(!current() || id !== serial) return; records.value = reset ? result.items : [...records.value, ...result.items]; hasMore.value = result.hasMore; page = next } catch(failure) { if(current()) error.value = meetingError(failure, '申请记录加载失败，请重试') } finally { if(current() && id === serial) loading.value = false } }
async function submit() { if(busy.value || !current()) return; busy.value = true; error.value = ''; notice.value = ''; try { await api.applyPermission({...fields}); if(!current()) return; notice.value = '申请已提交'; fields.description = ''; emit('changed'); await load(true) } catch(failure) { if(current()) error.value = meetingError(failure, '提交结果尚未确认，请先刷新申请记录，不要重复提交') } finally { if(current()) busy.value = false } }
onMounted(async () => { returnFocus = globalThis.document?.activeElement; await nextTick(); if(current()) dialog.value?.focus(); void load(true) })
onBeforeUnmount(() => { disposed = true; serial++; disposeBusiness(); if(owner === `${getIMUserID()}|${getAuthSessionID()}` && !globalThis.document?.hidden && returnFocus?.isConnected) returnFocus.focus() })
</script>
<style scoped>
.access-backdrop{position:fixed;inset:0;z-index:1200;background:#14213a55;display:flex;align-items:center;justify-content:center;padding:24px}.access-dialog{width:600px;max-width:100%;max-height:85dvh;overflow:auto;background:#fff;border-radius:12px;padding:24px;color:var(--pc-ink,#14213a);font-family:var(--linkx-font-sans);box-sizing:border-box}.access-dialog header,.records-heading,.access-dialog li>div{display:flex;justify-content:space-between;align-items:center;gap:12px}.access-dialog h2{font-size:20px;margin:0}.access-dialog h3{font-size:15px}.access-dialog p,.access-dialog small,.access-dialog time{font-size:13px;line-height:1.7;color:var(--pc-muted,#65758b)}.access-dialog button{font:inherit;border:1px solid #e5eaf1;border-radius:7px;background:white;color:inherit;padding:8px 14px;margin:0;cursor:pointer}.access-dialog button:disabled{opacity:.5;cursor:default}.access-dialog button.primary{background:#0068FF;color:white;border-color:#0068FF;margin-top:14px}.capabilities{display:grid;grid-template-columns:repeat(3,1fr);gap:12px;margin:24px 0}.capabilities label{display:flex;gap:10px;align-items:center;border:1px solid #e5eaf1;padding:12px;border-radius:8px}.capabilities input{width:16px;height:16px;accent-color:#0068FF}.capabilities small{display:block}.reason{display:block;font-size:13px}.reason textarea{display:block;box-sizing:border-box;width:100%;padding:12px;margin-top:8px;border:1px solid #ccd5e2;border-radius:7px;font:inherit;resize:vertical;background:#fff}.records-heading{margin-top:28px;border-top:1px solid #e5eaf1;padding-top:16px}.access-dialog ul{list-style:none;padding:0;margin:0}.access-dialog li{padding:14px 0;border-bottom:1px solid #e5eaf1}.access-dialog li p{white-space:pre-wrap;overflow-wrap:anywhere;margin:6px 0}.access-dialog .error{color:#a43543}.access-dialog :focus-visible{outline:2px solid #0068FF;outline-offset:3px}
</style>
