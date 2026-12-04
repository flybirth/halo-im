<template>
  <view class="wallet-content-page">
    <view class="wallet-content">
      <text v-if="error" class="wallet-error" role="alert">{{ error }}</text>
      <text v-if="walletLoading && !history" class="wallet-empty" role="status">正在加载流水…</text>
      <template v-if="walletEntry">
        <view class="wallet-body">
          <button class="wallet-back" @click="walletEntry=null; error=''">‹ 返回积分流水</button>
          <view class="wallet-entry-hero">
            <text>{{ ledgerKinds[walletEntry.kind] || walletEntry.kind }}</text>
            <strong :class="deltaTone(walletEntry.delta)">{{ signedPoints(walletEntry.delta) }} <text>积分</text></strong>
            <text>{{ walletTime(walletEntry.created_at) }}</text>
          </view>
          <view class="wallet-entry-facts">
            <view><text>变动前余额</text><strong>{{ formatPoints(walletEntry.before_balance) }}</strong></view>
            <view><text>变动后余额</text><strong>{{ formatPoints(walletEntry.after_balance) }}</strong></view>
            <view v-if="walletEntry.reason"><text>原因</text><strong>{{ walletEntry.reason }}</strong></view>
            <view><text>流水编号</text><strong>{{ walletEntry.id }}</strong></view>
            <view v-if="walletEntry.packet_id"><text>红包编号</text><strong>{{ walletEntry.packet_id }}</strong></view>
          </view>
          <button v-if="walletEntry.packet_id && walletEntry.kind.startsWith('ordinary_')" class="wallet-linked" @click="ordinaryWalletPacket=walletEntry.packet_id">查看关联红包 <text aria-hidden="true">›</text></button>
        </view>
      </template>
      <view v-else-if="history" class="wallet-body">
        <view class="wallet-balance">
          <text>可用积分</text>
          <view><strong>{{ formatPoints(history.balance) }}</strong><text> 积分</text></view>
        </view>
        <view class="wallet-toolbar">
          <strong>积分流水</strong>
          <button class="wallet-filter-button" :aria-expanded="showWalletFilters" @click="toggleWalletFilters">筛选<text v-if="hasWalletFilters" class="wallet-filter-dot" aria-label="已筛选"></text></button>
        </view>
        <view class="wallet-directions" aria-label="收支方向">
          <button v-for="[key,label] in directions" :key="key" :aria-pressed="direction===key" :class="{ active: direction===key }" @click="setWalletDirection(key)">{{ label }}</button>
        </view>
        <view v-if="showWalletFilters" class="wallet-filters">
          <view class="wallet-filter-field">
            <text>流水类型</text>
            <picker mode="selector" :range="kindLabels" :value="draftKindIndex" @change="pickWalletKind">
              <view class="wallet-picker">{{ kindLabels[draftKindIndex] }}<text aria-hidden="true">⌄</text></view>
            </picker>
          </view>
          <view class="wallet-filter-dates">
            <view class="wallet-filter-field"><text>开始日期</text><picker mode="date" :value="draftFrom" @change="draftFrom=$event.detail.value"><view class="wallet-picker">{{ draftFrom || '请选择' }}<text aria-hidden="true">⌄</text></view></picker></view>
            <view class="wallet-filter-field"><text>结束日期</text><picker mode="date" :value="draftTo" @change="draftTo=$event.detail.value"><view class="wallet-picker">{{ draftTo || '请选择' }}<text aria-hidden="true">⌄</text></view></picker></view>
          </view>
          <text v-if="walletFilterError" class="wallet-error" role="alert">{{ walletFilterError }}</text>
          <view class="wallet-filter-actions">
            <button @click="applyWalletFilters(true)">重置</button>
            <button class="wallet-filter-apply" @click="applyWalletFilters(false)">应用筛选</button>
          </view>
        </view>
        <text v-if="hasWalletFilters && !showWalletFilters" class="wallet-filter-summary">{{ walletFilterSummary }}</text>
        <text v-if="walletLoading" class="wallet-empty" role="status">正在加载流水…</text>
        <button v-else-if="error" class="wallet-retry" @click="loadHistory(requestedPage)">重试加载</button>
        <view v-else-if="!history.rows.length" class="wallet-empty"><strong>暂无流水</strong><text>{{ hasWalletFilters || direction ? '试试调整筛选条件' : '积分变动会显示在这里' }}</text></view>
        <view v-else class="wallet-records">
          <template v-for="group in walletDays" :key="group.day">
            <text class="wallet-day">{{ group.day }}</text>
            <button v-for="row in group.rows" :key="row.id" class="wallet-record" @click="walletEntry=row">
              <text class="wallet-mark" :class="deltaTone(row.delta)" aria-hidden="true">{{ deltaTone(row.delta)==='wallet-negative' ? '−' : '+' }}</text>
              <view class="wallet-record-copy"><strong>{{ ledgerKinds[row.kind] || row.kind }}</strong><text>{{ walletTime(row.created_at,true) }}</text></view>
              <view class="wallet-record-end"><strong :class="deltaTone(row.delta)">{{ signedPoints(row.delta) }}</strong><text>余额 {{ formatPoints(row.after_balance) }}</text></view>
              <text class="wallet-chevron" aria-hidden="true">›</text>
            </button>
          </template>
        </view>
        <view v-if="history.total && !walletLoading && !error" class="wallet-pages" aria-label="流水分页">
          <button :disabled="page<=1" @click="loadHistory(page-1,true)">上一页</button>
          <view class="wallet-page-number"><strong>第 {{ page }} / {{ Math.ceil(history.total / 30) }} 页</strong><text>共 {{ history.total }} 条</text></view>
          <button :disabled="page*30>=history.total" @click="loadHistory(page+1,true)">下一页</button>
        </view>
      </view>
      <button v-else-if="error" class="wallet-retry" @click="loadHistory(1)">重试加载</button>
    </view>
    <OrdinaryPacketDialog v-if="ordinaryWalletPacket" :packet-id="ordinaryWalletPacket" @close="ordinaryWalletPacket=''" />
  </view>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import OrdinaryPacketDialog from './OrdinaryPacketDialog.vue'
import { ledgerKinds, loadPointsHistory } from '@/api/points.js'

const directions=[['','全部'],['income','收入'],['expense','支出']]
const kinds=[['','全部类型'],...Object.entries(ledgerKinds).filter(([key])=>key.startsWith('ordinary_') || key.startsWith('adjust'))]
const kindLabels=kinds.map(([,label])=>label)
const history=ref(null),page=ref(1),direction=ref(''),kind=ref(''),from=ref(''),to=ref('')
const ordinaryWalletPacket=ref('')
const error=ref('')
let alive=true,historyRequest=0
const walletEntry=ref(null),walletLoading=ref(false),showWalletFilters=ref(false),walletFilterError=ref('')
const requestedPage=ref(1)
const draftKindIndex=ref(0),draftFrom=ref(''),draftTo=ref('')
const hasWalletFilters=computed(()=>Boolean(kind.value || from.value || to.value))
const walletFilterSummary=computed(()=>{
  const dates = from.value && to.value ? from.value + ' 至 ' + to.value : from.value ? '自 ' + from.value : to.value ? '截至 ' + to.value : ''
  return [ledgerKinds[kind.value], dates].filter(Boolean).join(' · ')
})
const walletDays=computed(()=>{
  const days=new Map()
  for (const row of history.value?.rows || []) {
    const day=walletDate(row.created_at)
    if (!days.has(day)) days.set(day,[])
    days.get(day).push(row)
  }
  return [...days].map(([day,rows])=>({day,rows}))
})
watch(walletEntry, () => uni.pageScrollTo({scrollTop:0,duration:0}), {flush:'post'})
function ledgerDate(value) { return new Date(String(value || '').replace(' ','T')+'Z') }
function walletDate(value) {
  const date=ledgerDate(value)
  return Number.isNaN(date.getTime()) ? String(value || '').slice(0,10) : date.toLocaleDateString('zh-CN',{year:'numeric',month:'long',day:'numeric'})
}
function walletTime(value, timeOnly=false) {
  const date=ledgerDate(value)
  if (Number.isNaN(date.getTime())) return String(value || '').slice(timeOnly ? 11 : 0,16)
  const time=date.toLocaleTimeString('zh-CN',{hour:'2-digit',minute:'2-digit',hourCycle:'h23'})
  return timeOnly ? time : walletDate(value)+' '+time
}
function formatPoints(value) { return String(value ?? '0.00').replace(/\B(?=(\d{3})+(?:\.|$))/g,',') }
function signedPoints(value) { return (String(value).startsWith('-') ? '' : '+') + formatPoints(value) }
function deltaTone(value) { return String(value).startsWith('-') ? 'wallet-negative' : 'wallet-positive' }
function utcDateBoundary(value, end) {
  if (!value) return ''
  const utc=new Date(value+'T'+(end ? '23:59:59' : '00:00:00')).toISOString()
  return utc.slice(0,19).replace('T',' ')+(end ? '.999999' : '')
}
function setWalletDirection(value) {
  if (direction.value===value) return
  direction.value=value
  void loadHistory(1)
}
function toggleWalletFilters() {
  if (!showWalletFilters.value) {
    draftKindIndex.value=Math.max(0,kinds.findIndex(([key])=>key===kind.value))
    draftFrom.value=from.value
    draftTo.value=to.value
    walletFilterError.value=''
  }
  showWalletFilters.value=!showWalletFilters.value
}
function pickWalletKind(event) { draftKindIndex.value=Number(event.detail.value) || 0 }
function applyWalletFilters(reset) {
  if (!reset && draftFrom.value && draftTo.value && draftFrom.value>draftTo.value) {
    walletFilterError.value='结束日期不能早于开始日期'
    return
  }
  kind.value=reset ? '' : kinds[draftKindIndex.value][0]
  from.value=reset ? '' : draftFrom.value
  to.value=reset ? '' : draftTo.value
  showWalletFilters.value=false
  void loadHistory(1)
}
async function loadHistory(next, scrollTop=false){
  requestedPage.value=next
  const request=++historyRequest
  const current=()=>alive && request===historyRequest
  walletLoading.value=true
  error.value=''
  try {
    const data=await loadPointsHistory({page:next,kind:kind.value,direction:direction.value,from:utcDateBoundary(from.value,false),to:utcDateBoundary(to.value,true)})
    if(current()){
      history.value=data
      page.value=next
      if(scrollTop) uni.pageScrollTo({scrollTop:0,duration:0})
    }
  }catch(e){if(current())error.value=e.message}
  finally{if(current())walletLoading.value=false}
}
onMounted(() => loadHistory(1))
onBeforeUnmount(() => {alive=false})
</script>

<style scoped>
.wallet-content{display:block;background:#f4f7fb;font-size:14px;color:#14233d}
.wallet-content :is(button,uni-button){margin:0;padding:6px 12px;border:1px solid #dbe3f0;border-radius:8px;background:#fff;color:#1d3754;font-size:14px;line-height:1.4}
.wallet-content :is(button,uni-button)::after{display:none}
.wallet-content :is(button,uni-button)[disabled]{opacity:.5}
.wallet-error{display:block;margin:10px 18px;color:#a52b3d}
.wallet-body{display:grid;gap:12px;padding:14px 17px 18px;color:#1b2942}
.wallet-balance{display:grid;gap:6px;padding:16px 18px;border-radius:15px;color:#fff;background:linear-gradient(125deg,#182d59,#234887);box-shadow:0 6px 18px #172d5724}
.wallet-balance>text,.wallet-balance>uni-text,.wallet-balance view>text,.wallet-balance uni-view>uni-text{color:#dce8fc;font-size:12px}
.wallet-balance strong{font-size:clamp(24px,7vw,33px);font-weight:720;line-height:1.15;overflow-wrap:anywhere;font-variant-numeric:tabular-nums}
.wallet-toolbar{display:flex;align-items:center;justify-content:space-between;gap:8px;margin-top:3px}
.wallet-toolbar strong{font-size:15px}
.wallet-content .wallet-filter-button{display:flex;align-items:center;gap:6px;min-height:34px;background:#fff;border-radius:10px}
.wallet-filter-dot{display:inline-block;width:6px;height:6px;background:#2257be;border-radius:50%}
.wallet-directions{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:4px;padding:4px;border-radius:11px;background:#e8eef8}
.wallet-content .wallet-directions :is(button,uni-button){min-height:34px;background:transparent;border:0;color:#516682}
.wallet-content .wallet-directions .active{background:#fff;color:#16418c;font-weight:700;box-shadow:0 2px 6px #34598617}
.wallet-filters{display:grid;gap:10px;padding:12px;border:1px solid #dce6f3;border-radius:12px;background:#fff}
.wallet-filter-field,.wallet-filter-dates{display:grid;gap:6px;min-width:0;font-size:12px;color:#485a74}
.wallet-filter-dates{grid-template-columns:repeat(2,minmax(0,1fr));gap:8px}
.wallet-picker{display:flex;justify-content:space-between;align-items:center;gap:4px;min-height:38px;padding:0 9px;background:#f5f8fd;border:1px solid #dce6f3;border-radius:8px;color:#1d3754}
.wallet-filter-actions,.wallet-pages{display:flex;justify-content:flex-end;align-items:center;gap:7px}
.wallet-content .wallet-filter-apply{background:#224987;border-color:#224987;color:#fff}
.wallet-filter-summary{font-size:12px;color:#456286;overflow-wrap:anywhere}
.wallet-records{display:grid;overflow:hidden;border:1px solid #e1e8f2;border-radius:13px;background:#fff}
.wallet-day{display:block;background:#f4f7fb;color:#526783;font-size:12px;font-weight:650;padding:8px 12px}
.wallet-content .wallet-record{display:grid;grid-template-columns:30px minmax(0,1fr) minmax(68px,auto) 8px;align-items:center;gap:8px;width:100%;min-height:54px;padding:9px 10px;border:0;border-bottom:1px solid #eef2f7;border-radius:0;text-align:left}
.wallet-record:last-child{border-bottom:0}.wallet-record-copy,.wallet-record-end{display:grid;gap:2px;min-width:0}.wallet-record-copy strong,.wallet-record-end strong{font-size:13px;overflow-wrap:anywhere}
.wallet-record-copy :is(text,uni-text),.wallet-record-end :is(text,uni-text),.wallet-chevron{font-size:11px;color:#526783;overflow-wrap:anywhere}
.wallet-record-end{text-align:right;font-variant-numeric:tabular-nums}
.wallet-positive{color:#21644c}.wallet-negative{color:#84404e}
.wallet-mark{display:grid;place-items:center;width:28px;height:28px;border-radius:9px;background:#e9f3ee;font-size:14px}
.wallet-mark.wallet-negative{background:#f8eaed}
.wallet-empty{display:grid;justify-items:center;gap:6px;padding:30px 10px;color:#526783;text-align:center;font-size:13px}
.wallet-pages{justify-content:space-between;color:#526783}
.wallet-content .wallet-back{justify-self:start;color:#224987;background:transparent;border:0;padding-left:0}
.wallet-entry-hero{display:grid;justify-items:center;gap:7px;padding:17px 8px;text-align:center;border:1px solid #e1e8f2;border-radius:13px;background:#fff;color:#526783}
.wallet-entry-hero strong{font-size:30px;overflow-wrap:anywhere}
.wallet-entry-hero strong :is(text,uni-text){font-size:13px}
.wallet-entry-facts{display:grid;padding:0 12px;border:1px solid #e1e8f2;border-radius:13px;background:#fff}
.wallet-entry-facts>view,.wallet-entry-facts>uni-view{display:grid;grid-template-columns:minmax(80px,auto) minmax(0,1fr);gap:9px;padding:11px 0;border-bottom:1px solid #eef2f7;color:#526783}
.wallet-entry-facts>:last-child{border:0}.wallet-entry-facts strong{text-align:right;overflow-wrap:anywhere;color:#1b2942}
.wallet-content .wallet-linked{display:flex;justify-content:space-between;color:#224987;padding:10px 12px}
.wallet-content .wallet-retry{margin:10px 18px}
.wallet-content-page{min-height:calc(100dvh - 56px);padding:12px max(0px, (100% - 760px)/2) env(safe-area-inset-bottom);background:#f4f7fb;box-sizing:border-box}
.wallet-content-page .wallet-content{width:100%;max-height:none;overflow:visible;border-radius:0}
.wallet-content-page .wallet-body{padding-top:6px;padding-bottom:20px}
.wallet-content-page .wallet-balance{padding:20px}
.wallet-page-number{display:grid;gap:2px;text-align:center;font-size:12px}
.wallet-page-number strong{color:#294566}
</style>
