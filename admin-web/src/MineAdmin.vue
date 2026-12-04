<template>
  <div class="panel mine-admin">
    <p v-if="error && !form && !adjustment && !packet" role="alert">{{ error }}</p>
    <form v-if="searchFields.length" class="mine-search" @submit.prevent="load(1)">
      <label v-for="[key, label, options] in searchFields" :key="key">{{ label }}
        <select v-if="Array.isArray(options)" :value="filters[key] ?? ''" class="select" @change="filters[key] = $event.target.value">
          <option value="">全部</option><option v-for="[value, text] in options" :key="value" :value="value">{{ text }}</option>
        </select>
        <input v-else v-model.trim="filters[key]" class="input" :type="options || 'text'" :inputmode="key.startsWith('amount_') ? 'decimal' : undefined" />
      </label>
      <div class="toolbar"><button class="btn primary small">查询</button><button type="button" class="btn ghost small" @click="clearFilters">重置</button></div>
    </form>
    <button v-if="can('mines:manage') && type==='rules'" class="btn primary small" @click="edit()">新增规则</button>
    <component :is="type==='defaults' ? 'div' : 'dialog'" v-if="form" ref="settingsDialog" class="mine-settings" :aria-labelledby="type==='defaults' ? undefined : 'mine-settings-title'" @cancel.prevent="closeSettings">
    <header v-if="type!=='defaults'" class="modal-head">
      <div><h2 id="mine-settings-title">{{ settingsTitle }}</h2><p v-if="form.name">{{ form.name }}</p></div>
      <button type="button" class="close" aria-label="关闭" @click="closeSettings">×</button>
    </header>
    <form v-if="type==='owners'" class="fee-form" @submit.prevent="save">
      <div class="modal-body fee-body">
        <div class="fee-person">
          <span class="avatar" aria-hidden="true">{{ (form.nickname || form.username || form.id).slice(0,1).toUpperCase() }}</span>
          <dl>
            <div><dt>昵称</dt><dd>{{ form.nickname || '未填写' }}</dd></div>
            <div><dt>邮箱</dt><dd>{{ form.email || '未绑定' }}</dd></div>
            <div><dt>用户 ID</dt><dd>{{ form.id }}</dd></div>
          </dl>
        </div>
        <label class="fee-label" for="creator-grant">建群授权</label>
        <select id="creator-grant" v-model="form.enabled" class="select" aria-describedby="creator-grant-hint">
          <option value="1">开启</option><option value="0">关闭</option>
        </select>
        <p id="creator-grant-hint" class="fee-hint">授权适用于这个用户创建的群，单独配置的群开关优先。</p>
        <label class="fee-label" for="owner-fee">群主手续费</label>
        <div class="fee-input"><input id="owner-fee" v-model.trim="form.fee" class="input" inputmode="decimal" placeholder="0–100" aria-describedby="owner-fee-hint"><span aria-hidden="true">%</span></div>
        <p id="owner-fee-hint" class="fee-hint">留空时使用系统默认手续费。群单独设置的费率优先。</p>
        <p v-if="error" class="fee-error" role="alert">{{ error }}</p>
      </div>
      <footer class="modal-foot">
        <button type="button" class="btn ghost" :disabled="busy" @click="closeSettings">取消</button>
        <button class="btn primary" :disabled="busy">{{ busy ? '保存中…' : '保存设置' }}</button>
      </footer>
    </form>
    <form v-else class="mine-admin-form" @submit.prevent="save">
      <p v-if="error" role="alert">{{ error }}</p>
      <div v-if="groupInfo" class="mine-context">
        <strong>{{ groupInfo.name }}</strong>
        <span>当前群主 · {{ personName(groupInfo.owner, '暂未获取') }}</span>
        <span>建群人 · {{ personName(groupInfo.creator, '历史记录缺失') }}</span>
        <span>当前模式 · {{ modes[groupInfo.effective.mode] }}</span>
        <span>生效手续费 {{ percent(groupInfo.effective.fee) }}%（{{ sources[groupInfo.effective.fee_source] }}） · 分成 {{ percent(groupInfo.effective.share_rate) }}%（{{ sources[groupInfo.effective.share_source] }}）</span>
      </div>
      <label v-for="[key,label] in fields" :key="key">{{ label }}
        <select v-if="['enabled','allow_members'].includes(key)" v-model="form[key]" class="select">
          <option v-if="type === 'groups'" value="">继承</option><option value="0">关闭</option><option value="1">开启</option>
        </select>
        <input v-else v-model="form[key]" class="input" :readonly="key === 'id'" />
      </label>
      <button v-if="can('mines:manage')" class="btn primary small" :disabled="busy || groupLoading">保存配置</button>
      <button v-if="type !== 'defaults'" type="button" class="btn small" @click="closeSettings">取消</button>
    </form>
    </component>
    <div v-if="type !== 'defaults'" class="table-wrap">
      <table><thead><tr><th v-for="[key,label] in columns" :key="key">{{ label }}</th><th>操作</th></tr></thead>
        <tbody><tr v-for="row in rows" :key="row.id || row.user_id || row.group_id">
          <td v-for="[key] in columns" :key="key" :class="{ 'mine-cell-identifier': key==='created_at' }">
            <div v-if="identityCells[key]" class="mine-identity">
              <strong>{{ identityCells[key](row)[0] }}</strong>
              <span v-for="(line,index) in identityCells[key](row).slice(1)" :key="index">{{ line }}</span>
            </div>
            <template v-else>{{ display(row, key) }}</template>
          </td>
          <td>
            <button v-if="['rules','groups','owners'].includes(type) && can('mines:manage')" class="btn small" :disabled="type==='groups' && Number(row.status)!==1" @click="edit(row)">{{ type==='rules' ? '编辑' : '设置' }}</button>
            <button v-if="isPacketList" class="btn small" @click="detail(row.id)">详情</button>
            <button v-if="type === 'accounts'" class="btn small" @click="accountLedger(row.user_id)">流水</button>
            <button v-if="type === 'accounts' && can('mines:adjust')" class="btn small" @click="beginAdjustment(row)">调账</button>
            <button v-if="type === 'ledger'" class="btn small" @click="showLedger(row)">详情</button>
            <button v-if="type === 'ledger' && row.kind === 'adjust' && can('mines:adjust')" class="btn small" @click="beginReversal(row)">冲回</button>
          </td>
        </tr><tr v-if="!rows.length"><td :colspan="columns.length + 1">暂无记录</td></tr></tbody>
      </table>
      <div class="pagination"><span>第 {{ page }} 页，共 {{ total }} 条</span><button class="btn ghost small" :disabled="page<=1" @click="load(page-1)">上一页</button><button class="btn ghost small" :disabled="page*30>=total" @click="load(page+1)">下一页</button></div>
    </div>
    <dialog v-if="adjustment" ref="adjustmentDialog" class="mine-settings" aria-labelledby="mine-adjustment-title" @cancel.prevent="closeAdjustment">
      <header class="modal-head"><h2 id="mine-adjustment-title">{{ adjustment.reverses_id ? '冲回调账' : 'USDT调账' }}</h2><button class="close" aria-label="关闭" @click="closeAdjustment">×</button></header>
      <form class="mine-overlay-form" @submit.prevent="adjust">
        <div class="modal-body adjustment-fields">
          <div class="mine-context"><strong>{{ personName(adjustmentPerson, '历史用户') }}</strong><span>{{ adjustmentPerson?.email || '未绑定邮箱' }}</span><span>用户 ID · {{ adjustment.user_id }}</span><span>当前余额 · {{ adjustment.balance }} USDT</span></div>
          <label>方向<select class="select" v-model="adjustment.direction" :disabled="Boolean(adjustment.reverses_id)"><option value="credit">增加</option><option value="debit">扣减</option></select></label>
          <label>金额<input class="input" v-model="adjustment.amount" :readonly="Boolean(adjustment.reverses_id)" inputmode="decimal" required /></label>
          <label>原因<input class="input" v-model="adjustment.reason" maxlength="250" required /></label>
          <strong v-if="expected !== ''">预计余额 {{ expected }}</strong>
          <p v-if="error" class="fee-error" role="alert">{{ error }}</p>
        </div>
        <footer class="modal-foot"><button type="button" class="btn ghost" :disabled="busy" @click="closeAdjustment">取消</button><button class="btn primary" :disabled="busy">{{ adjustment.reverses_id ? '确认冲回' : '确认调账' }}</button></footer>
      </form>
    </dialog>
    <dialog v-if="packet" ref="packetDialog" class="mine-settings mine-detail-dialog" aria-labelledby="mine-packet-title" @cancel.prevent="closePacket">
      <header class="modal-head"><div><h2 id="mine-packet-title">红包详情</h2><p>{{ display(packet.packet,'group_name') }} · {{ display(packet.packet,'status') }}</p></div><button class="close" aria-label="关闭" @click="closePacket">×</button></header>
      <div class="modal-body mine-detail-body">
      <p v-if="error" class="fee-error" role="alert">{{ error }}</p>
      <dl class="mine-details"><div v-for="[key,label] in (ordinary ? ordinaryPacketFields : packetFields)" :key="key"><dt>{{ label }}</dt><dd>{{ display(packet.packet,key) }}</dd></div></dl>
      <p v-if="!ordinary">随机份额 · {{ packet.packet.portions?.join('、') }}</p>
      <div class="table-wrap"><table><thead><tr><th>领取人</th><th>领取</th><th v-if="ordinary">领取时间</th><template v-else><th>赔付</th><th>手续费</th><th>群主分成</th></template></tr></thead>
        <tbody><tr v-for="claim in packet.claims" :key="claim.id"><td>{{ personName(claim, '历史用户') }}<div v-if="claim.email" class="cell-sub">{{ claim.email }}</div></td><td>{{ claim.amount }}</td><td v-if="ordinary">{{ claim.created_at }}</td><template v-else><td>{{ claim.payout }}</td><td>{{ claim.fee }}</td><td>{{ claim.share }}</td></template></tr></tbody>
      </table></div>
      </div>
      <footer class="modal-foot"><button class="btn small" @click="packetLedger(packet.packet.id)">关联流水</button>
        <template v-if="ordinary && can('mines:recover')">
          <button v-if="['publishing','publish_unknown'].includes(packet.packet.status)" class="btn small" :disabled="busy" @click="recover('check')">核对发布</button>
          <button v-if="['refund_pending','publish_failed'].includes(packet.packet.status)" class="btn small" :disabled="busy" @click="recover('refund')">重试退款</button>
        </template>
        <template v-if="!ordinary && ['publishing','publish_unknown','publish_failed'].includes(packet.packet.status) && can('mines:recover')">
          <button class="btn small" :disabled="busy" @click="recover('check')">核对发布</button>
          <button class="btn small" :disabled="busy" @click="recover('retry')">重试发布</button>
          <button class="btn small" :disabled="busy || Number(packet.packet.publish_attempted)===1" @click="recover('cancel')">撤销并退款</button>
        </template>
      </footer>
    </dialog>
    <dialog v-if="ledgerRecord" ref="ledgerDialog" class="mine-settings" aria-labelledby="mine-ledger-title" @cancel.prevent="ledgerRecord=null">
      <header class="modal-head"><div><h2 id="mine-ledger-title">流水详情</h2><p>{{ display(ledgerRecord,'account_name') }} · {{ display(ledgerRecord,'kind') }}</p></div><button class="close" aria-label="关闭" @click="ledgerRecord=null">×</button></header>
      <div class="modal-body"><dl class="mine-details"><div v-for="[key,label] in ledgerFields" :key="key"><dt>{{ label }}</dt><dd>{{ display(ledgerRecord,key) }}</dd></div></dl></div>
      <footer class="modal-foot"><button class="btn ghost" @click="ledgerRecord=null">关闭</button></footer>
    </dialog>
  </div>
</template>

<script setup>
import { computed, nextTick, onMounted, ref, watch } from 'vue'
import { get, post } from './api.js'

const props = defineProps({ type: String, search: Object, can: Function, refresh: Number })
const emit = defineEmits(['ledger'])
const modes = { owner:'仅群主', selected:'群主和指定成员', all:'全员' }
const sources = { group:'群配置', owner:'群主配置', system:'系统默认' }
const labels = { publishing:'发布中', publish_failed:'发布失败', publish_unknown:'发布异常', open:'领取中', filled:'已领完', expired:'已过期', refund_pending:'退款处理中', cancelled:'已撤销' }
const type = computed(() => props.type)
const ordinary = computed(() => type.value==='ordinary')
const isPacketList = computed(() => ['packets','ordinary'].includes(type.value))
const ordinaryKinds = { single:'单聊红包', random:'群拼手气', equal:'群等额' }
const rows = ref([]), total = ref(0), page = ref(1), error = ref(''), filters = ref({ ...props.search })
const form = ref(null), groupInfo = ref(null), packet = ref(null), adjustment = ref(null), busy = ref(false)
const settingsDialog = ref(null), groupLoading = ref(false)
const adjustmentDialog = ref(null), packetDialog = ref(null), ledgerDialog = ref(null)
const adjustmentPerson = ref(null), ledgerRecord = ref(null)
const settingsTitle = computed(() => ({
  groups:'设置群红包',owners:'设置建群授权与手续费',rules:form.value?.id ? '编辑玩法规则' : '新增玩法规则',
}[type.value]))
const settings = [['fee','系统手续费（%）'],['share_rate','群主分成（%）'],['allow_members','允许开放成员']]
const fields = computed(() => ({
  rules:[['shares','份数'],['mines','雷数'],['odds','赔率'],['minimum','最低发包金额'],['ttl_seconds','有效期（秒）'],['enabled','启用']],
  defaults:settings, groups:[['id','群 ID'],['enabled','群发包开关'],...settings],
}[type.value] || []))
const columns = computed(() => ({
  rules:[...fields.value,['id','规则编号']], groups:[['group_identity','群聊'],['owner_identity','群主'],['member_count','成员数'],['status','群状态'],['enabled','发包开关'],['allow_members','成员上限'],['member_mode','群主模式'],['fee','费率'],['share_rate','分成'],['created_at','建群时间']],
  owners:[['user_identity','用户'],['enabled','建群授权'],['fee','群主手续费'],['status','账号状态'],['created_at','注册时间']],
  accounts:[['user_identity','用户'],['status','账号状态'],['balance','余额'],['created_at','注册时间']],
  ordinary:[['ordinary_chat','会话'],['sender_identity','发包人'],['packet_kind','玩法'],['original','红包金额'],['ordinary_progress','领取进度'],['status','状态'],['refunded','已退款'],['created_at','发包时间']],
  packets:[['group_identity','群聊'],['sender_identity','发包人'],['original','原金额'],['claimed','已领取'],['status','状态'],['created_at','发包时间']],
  ledger:[['account_identity','USDT账户'],['group_identity','关联群'],['kind','类型'],['delta','变动'],['after_balance','变动后'],['actor_name','操作人'],['created_at','时间']],
}[type.value] || []))
function userIdentity(nickname, username, email, missing = '用户资料未同步') {
  const title = nickname || username || email || missing
  return [title, email || '未绑定邮箱', username && username!==title ? '账号 · '+username : ''].filter(Boolean)
}
const identityCells = {
  ordinary_chat: row => row.group_id ? [row.group_name || '群名称未同步'] : userIdentity(row.recipient_name, '', row.recipient_email, '单聊'),
  group_identity: row => row.group_id ? [row.group_name || row.name || '群名称未同步', '群 ID · '+row.group_id] : ['无关联群'],
  owner_identity: row => userIdentity(row.owner_nickname,row.owner_username,row.owner_email,'群主资料未同步'),
  sender_identity: row => userIdentity(row.sender_name,row.sender_username,row.sender_email),
  user_identity: row => userIdentity(row.nickname,row.username,row.email),
  account_identity: row => row.owner_key==='system:red-packet' ? ['系统红包账户'] : userIdentity(row.nickname,row.username,row.email,'历史用户'),
}
const binary = [['1','开启'],['0','关闭']]
const dates = [['from','开始日期','date'],['to','结束日期','date']]
const range = [['amount_min','最低金额'],['amount_max','最高金额']]
const users = [['user_id','用户 ID'],['username','账号'],['nickname','昵称'],['email','邮箱'],['status','账号状态',[['1','正常'],['0','停用']]]]
const kinds = {send:'发包',deduction:'随机扣除',receive:'领取到账',payout:'中雷赔付',payout_income:'收到赔付',fee:'系统手续费',owner_share:'群主分成',expiry_refund:'到期退款',publish_refund:'发布撤销退款',deduction_reversal:'随机扣除冲回',adjust:'后台调账',adjust_reversal:'调账冲回'}
Object.assign(kinds, { ordinary_send:'普通红包发出', ordinary_receive:'普通红包领取', ordinary_refund:'普通红包退款', ordinary_publish_refund:'普通红包发布失败退款' })
const searchFields = computed(() => ({
  rules:[['rule_id','规则 ID'],['shares','份数'],['mines','雷数'],['enabled','启用状态',binary]],
  groups:[['name','群名称'],['owner_nickname','群主昵称'],['owner_email','群主邮箱'],['owner_username','群主账号'],['status','群状态',[['1','正常'],['0','已解散']]],['enabled','发包开关',[...binary,['inherit','继承']]],['member_mode','群主模式',Object.entries(modes)],...dates,['group_id','群 ID'],['owner_user_id','群主 ID']],
  owners:[...users,['enabled','授权状态',binary],['configured','费率配置',[['1','已设置'],['0','继承系统默认']]],...dates],
  accounts:[...users,['configured','USDT账户',[['1','已建账'],['0','未建账']]],...range,...dates],
  ordinary:[['group_name','群名称'],['nickname','发包人昵称'],['email','发包人邮箱'],['kind','玩法',Object.entries(ordinaryKinds)],['status','红包状态',Object.entries(labels)],...range,...dates,['packet_id','红包编号'],['user_id','发包用户 ID']],
  packets:[['group_name','群名称'],['nickname','发包人昵称'],['email','发包人邮箱'],['username','发包账号'],['status','红包状态',Object.entries(labels)],...range,...dates,['packet_id','红包编号'],['group_id','群 ID'],['user_id','发包用户 ID']],
  ledger:[['nickname','用户昵称'],['email','用户邮箱'],['username','用户账号'],['group_name','群名称'],['kind','流水类型',Object.entries(kinds)],['direction','收支方向',[['income','收入'],['expense','支出']]],['reason','调账原因'],...dates,['packet_id','红包编号'],['account','USDT账户'],['settlement_id','结算编号']],
}[type.value] || []))
const packetFields = [['group_name','群名称'],['sender','发包人'],['sender_email','发包人邮箱'],['owner','分成群主'],['original','原始金额'],['deduction','随机扣除'],['distributed','可分配金额'],['remaining','待分配余额'],['refunded','退款金额'],['expires_at','到期'],['publish_error','发布异常原因'],['id','红包编号'],['group_id','群 ID']]
const ordinaryPacketFields = [['packet_kind','玩法'],['group_name','群名称'],['recipient','单聊接收人'],['sender','发包人'],['sender_email','发包人邮箱'],['original','红包金额'],['ordinary_progress','领取进度'],['remaining','待领取余额'],['refunded','退款金额'],['refund_reason','退款原因'],['expires_at','到期'],['refunded_at','退款时间'],['publish_error','发布异常原因'],['id','红包编号']]
const ledgerFields = [['account_name','USDT账户'],['email','邮箱'],['group_name','关联群'],['actor_name','操作人'],['kind','流水类型'],['delta','变动金额'],['before_balance','变动前'],['after_balance','变动后'],['created_at','入账时间'],['reason','原因'],['id','流水编号'],['settlement_id','结算编号'],['packet_id','关联红包']]
const percent = value => (Number(value) / 100).toFixed(2)
const requestId = () => crypto.randomUUID()
const expected = computed(() => {
  const a = adjustment.value
  if (!a || a.balance == null || !/^\d+(\.\d{1,2})?$/.test(a.amount)) return ''
  const cents = value => BigInt(String(value).replace('.', '') + (String(value).includes('.') ? ''.padEnd(2 - String(value).split('.')[1].length, '0') : '00'))
  const value = cents(a.balance) + (a.direction === 'credit' ? 1n : -1n) * cents(a.amount)
  const magnitude = String(value < 0n ? -value : value).padStart(3,'0')
  return (value < 0n ? '-' : '') + magnitude.slice(0,-2) + '.' + magnitude.slice(-2)
})
let query = 0
async function load(next = page.value) {
  const sequence = ++query
  error.value = ''
  try {
    const data = await get('/admin/api/mines/index',{ type:type.value, page:next, ...filters.value })
    if (sequence !== query) return
    page.value=next
    if(type.value==='defaults') edit(data)
    else { rows.value=data.rows; total.value=data.total }
  } catch (e) { if(sequence===query) error.value=e.message }
}
function display(row, key) {
  const value=row[key]
  if (key==='packet_kind') return ordinaryKinds[row.kind]
  if (key==='ordinary_progress') return row.claimed + '/' + row.shares
  if (key==='refund_reason') return ({ expiry:'到期', dismissed:'群解散', publication:'发布失败' })[value] || '—'
  if (key==='recipient') return value ? personName(value, value.email || '历史用户') : '—'
  if (key==='group_name') return value || (row.group_id ? '群名称未同步' : '—')
  if (key==='account_name') return row.owner_key==='system:red-packet' ? '系统红包账户' : personName(row, '历史用户')
  if (key==='sender') return personName(value, row.sender_name || '历史用户')
  if (key==='owner') return personName(value, '历史群主')
  if (key==='sender_email') return row.sender?.email || value || '未绑定'
  if (key==='actor_name' && !value) return row.actor_id ? '历史管理员' : '系统结算'
  if (['enabled','allow_members'].includes(key)) return value == null ? '继承' : Number(value) ? '开启' : '关闭'
  if (['fee','share_rate'].includes(key)) return value == null ? '继承' : percent(value)+'%'
  if (key==='owner_nickname') return value || row.owner_username || '—'
  if (key==='status' && type.value==='groups') return Number(value)===1 ? '正常' : '已解散'
  if (key==='status' && ['fees','accounts','creators'].includes(type.value)) return Number(value)===1 ? '正常' : '停用'
  if (key==='kind') return kinds[value] || value
  return key==='status' ? labels[value] || value : key==='member_mode' ? modes[value] : value ?? '—'
}
function personName(person, fallback) {
  if (person?.nickname && person.username && person.nickname !== person.username) return `${person.nickname}（${person.username}）`
  return person?.nickname || person?.username || fallback
}
function clearFilters() {
  filters.value = {}
  load(1)
}
async function edit(row = {}) {
  groupInfo.value=null
  error.value=''
  form.value={...row, id:row.group_id || row.user_id || row.id || '', enabled:String(Number(row.enabled ?? false)),
    allow_members:row.allow_members==null ? (type.value==='defaults'?'0':'') : String(Number(row.allow_members))}
  if (type.value==='groups' && row.enabled==null) form.value.enabled=''
  if (type.value==='rules' && !row.id) Object.assign(form.value,{shares:7,mines:1,odds:'1.2',minimum:'10',ttl_seconds:300})
  for (const key of ['fee','share_rate']) form.value[key]=row[key]==null ? '' : percent(row[key])
  if(type.value==='defaults') return
  await nextTick()
  settingsDialog.value?.showModal()
  if(type.value==='groups') void lookupGroup()
}
function closeSettings() {
  if (busy.value) return
  form.value = null
  groupLoading.value = false
  error.value = ''
}
async function perform(action) {
  if(busy.value) return
  busy.value=true; error.value=''
  try { await action() } catch(e) { error.value=e.message } finally { busy.value=false }
}
async function lookupGroup() {
  const current = form.value
  groupLoading.value = true
  try {
    const data=await get('/admin/api/mines/group',{group_id:current.id})
    if (form.value !== current) return
    groupInfo.value=data
    for (const key of ['enabled','allow_members','fee','share_rate']) {
      const value=data.settings?.[key]
      form.value[key]=value==null ? '' : ['fee','share_rate'].includes(key) ? percent(value) : String(value)
    }
  } catch(e) {
    if (form.value === current) error.value=e.message
  } finally {
    if (form.value === current) groupLoading.value=false
  }
}
function save(){return perform(async()=>{
  const {id, enabled, fee}=form.value
  const values=type.value==='owners' ? {id,enabled,fee} : form.value
  await post('/admin/api/mines/save',{...values,type:type.value})
  form.value=null
  await load()
})}
async function detail(id){
  error.value=''
  try {
    packet.value=await get('/admin/api/mines/detail',{packet_id:id,type:type.value})
    await nextTick()
    if (!packetDialog.value?.open) packetDialog.value?.showModal()
  } catch(e) { error.value=e.message }
}
function closePacket(){if(!busy.value){packet.value=null;error.value=''}}
async function showLedger(row){ledgerRecord.value=row;await nextTick();ledgerDialog.value?.showModal()}
function packetLedger(id){emit('ledger',{packet_id:id})}
function accountLedger(id){emit('ledger',{account:'user:'+id})}
watch(() => props.search, search => {
  filters.value = { ...search }
  adjustment.value = null
  load(1)
})
async function openAdjustment(row, fields) {
  error.value=''
  adjustmentPerson.value=row
  adjustment.value={user_id:row.user_id || row.owner_key.replace(/^user:/,''),reason:'',request_id:requestId(),...fields}
  await nextTick()
  adjustmentDialog.value?.showModal()
}
function beginAdjustment(row){return openAdjustment(row,{balance:row.balance,amount:'',direction:'credit'})}
function beginReversal(row){return openAdjustment(row,{balance:row.current_balance,amount:row.delta.replace(/^-/,''),
  direction:row.delta.startsWith('-')?'credit':'debit',reverses_id:row.id})}
function closeAdjustment(){if(!busy.value){adjustment.value=null;error.value=''}}
function adjust(){return perform(async()=>{await post('/admin/api/mines/adjust',adjustment.value);adjustment.value=null;await load()})}
function recover(action){return perform(async()=>{const id=packet.value.packet.id;await post('/admin/api/mines/recover',{packet_id:id,action,type:type.value});await detail(id);await load()})}
watch(()=>props.refresh,()=>load())
onMounted(()=>load(1))
</script>

<style scoped>
.mine-admin{padding:16px}.mine-admin form,.mine-admin section{margin:14px 0}.mine-admin-form{padding:15px;border:1px solid var(--line,#dbe4ef);border-radius:10px;display:flex;flex-wrap:wrap;align-items:end;gap:12px}.mine-admin-form label{display:grid;gap:5px}.mine-admin-form dl,.mine-admin-form p,.mine-admin-form .table-wrap{flex:0 0 100%}.mine-admin-form dl{display:grid;grid-template-columns:max-content 1fr;gap:5px 14px}.mine-admin-form dd{margin:0;overflow-wrap:anywhere}
.mine-search{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,145px),1fr));gap:12px;align-items:end;padding:16px;background:#f5f8fc;border:1px solid var(--line);border-radius:12px}.mine-search label{display:grid;gap:6px;color:var(--muted);font-size:12px;font-weight:600}.mine-search label .input,.mine-search label .select{width:100%;min-width:0}
.mine-admin > .table-wrap{margin-top:14px;border:1px solid var(--line);border-radius:10px}.mine-admin table td{min-width:70px}.mine-admin table td:last-child{white-space:nowrap}
.mine-admin table .mine-cell-identifier{white-space:nowrap}
.mine-identity{display:grid;gap:4px;min-width:145px}.mine-identity strong{color:var(--ink);font-weight:650}.mine-identity span{font-size:12px;color:var(--muted);overflow-wrap:anywhere}
@media (max-width: 760px){.mine-search{grid-template-columns:repeat(2,minmax(0,1fr));padding:12px}.mine-search .toolbar{grid-column:1/-1}}
dialog.mine-settings{width:min(620px,calc(100% - 24px));max-height:88vh;border:0;border-radius:20px;padding:0;box-shadow:0 32px 90px rgba(4,18,42,.3)}dialog.mine-settings::backdrop{background:rgba(5,18,38,.58)}dialog .mine-admin-form{border:0;margin:0;padding:20px 22px}dialog .mine-admin-form label{min-width:140px;flex:1}dialog .mine-admin-form label input,dialog .mine-admin-form label select{width:100%}
.mine-admin .fee-form{margin:0}.fee-body{display:grid;gap:10px}.fee-person{display:grid;grid-template-columns:auto minmax(0,1fr);gap:14px;padding:15px;background:#f3f6fb;border:1px solid var(--line);border-radius:12px;margin-bottom:8px}.fee-person .avatar{width:38px;height:38px}.fee-person dl{display:grid;gap:7px;margin:0}.fee-person dl div{display:grid;grid-template-columns:62px minmax(0,1fr);gap:8px}.fee-person dt{color:var(--muted);font-size:12px}.fee-person dd{margin:0;overflow-wrap:anywhere}.fee-label{font-weight:600}.fee-input{position:relative;max-width:230px}.fee-input input{padding-right:34px}.fee-input span{position:absolute;right:13px;top:10px;color:var(--muted)}.fee-hint,.fee-error{margin:0;font-size:12px;line-height:1.5}.fee-hint{color:var(--muted)}.fee-error{color:var(--danger)}
.mine-admin .mine-overlay-form{margin:0}.mine-context{flex:0 0 100%;display:grid;gap:6px;padding:14px;background:#f3f6fb;border:1px solid var(--line);border-radius:12px;overflow-wrap:anywhere}.mine-context span{color:var(--muted);font-size:13px}.adjustment-fields{display:grid;gap:12px}.adjustment-fields label{display:grid;gap:5px}.mine-details{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,160px),1fr));gap:8px;margin:0}.mine-details div{display:grid;gap:5px;padding:12px;border-radius:9px;background:#f3f6fb}.mine-details dt{color:var(--muted);font-size:12px}.mine-details dd{margin:0;overflow-wrap:anywhere}.mine-detail-body .table-wrap{border:1px solid var(--line);border-radius:9px}.mine-detail-dialog .modal-foot{flex-wrap:wrap}
</style>
