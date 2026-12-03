<template>
  <view class="page-container privacy-page">
    <NavBar title="隐私管理" />
    <view v-if="loadStatus === 'error'" class="privacy-error"><text>隐私设置加载失败</text><button @click="loadPrivacy">重新加载</button></view>
    <view v-else class="privacy-card" :class="{ loading: loadStatus === 'loading' }">
      <picker :range="visibilityOptions" range-key="label" :value="privacy.online_visibility" @change="setValue('online_visibility', $event.detail.value)">
        <view class="privacy-row"><view class="row-copy"><text class="row-title">在线状态可见性</text><text class="row-desc">控制谁能看到您的在线状态</text></view><view class="row-value"><text>{{ labelOf(privacy.online_visibility) }}</text><image src="/static/icons/reference-chevron-right.png" mode="aspectFit" /></view></view>
      </picker>
      <picker :range="visibilityOptions" range-key="label" :value="privacy.group_invite_permission" @change="setValue('group_invite_permission', $event.detail.value)">
        <view class="privacy-row"><view class="row-copy"><text class="row-title">谁能邀请我进群</text><text class="row-desc">设置所有人、好友或没有人</text></view><view class="row-value"><text>{{ labelOf(privacy.group_invite_permission) }}</text><image src="/static/icons/reference-chevron-right.png" mode="aspectFit" /></view></view>
      </picker>
      <view class="privacy-row">
        <view class="row-copy"><text class="row-title">允许群聊中发起好友添加</text><text class="row-desc">关闭后隐藏群来源的添加入口；精准搜索仍可申请</text></view>
        <view class="privacy-toggle" :class="{ active: Boolean(privacy.allow_group_friend_add), disabled: saving }" role="switch" :aria-checked="Boolean(privacy.allow_group_friend_add)" @click="setBoolean(!Boolean(privacy.allow_group_friend_add))"><view class="toggle-thumb" /></view>
      </view>
    </view>
  </view>
</template>

<script setup>
import { reactive, ref } from 'vue'
import { onLoad } from '@dcloudio/uni-app'
import { getPrivacy, updatePrivacy } from '../../../api/user.js'
import NavBar from '../../../components/NavBar/index.vue'

const visibilityOptions = [{ label: '所有人' }, { label: '好友' }, { label: '没有人' }]
const privacy = reactive({ online_visibility: 0, group_invite_permission: 1, allow_group_friend_add: 1 })
const loadStatus = ref('loading')
const saving = ref(false)

onLoad(loadPrivacy)
async function loadPrivacy() {
  loadStatus.value = 'loading'
  try { Object.assign(privacy, (await getPrivacy()).data || {}); loadStatus.value = 'ready' }
  catch { loadStatus.value = 'error' }
}
function labelOf(value) { return visibilityOptions[Number(value)]?.label || '所有人' }
async function setValue(field, value) {
  if (saving.value) return
  const previous = privacy[field]
  saving.value = true
  try { const response = await updatePrivacy({ [field]: Number(value) }); Object.assign(privacy, response.data || {}); uni.showToast({ title: '已保存', icon: 'success' }) }
  catch { privacy[field] = previous; uni.showToast({ title: '保存失败', icon: 'none' }) }
  finally { saving.value = false }
}
async function setBoolean(value) {
  if (saving.value) return
  const previous = privacy.allow_group_friend_add
  saving.value = true
  try { const response = await updatePrivacy({ allow_group_friend_add: value }); Object.assign(privacy, response.data || {}); uni.showToast({ title: '已保存', icon: 'success' }) }
  catch { privacy.allow_group_friend_add = previous; uni.showToast({ title: '保存失败', icon: 'none' }) }
  finally { saving.value = false }
}
</script>

<style scoped>
.privacy-page { overflow:hidden; background:linear-gradient(180deg,#ebf3ff 0,#f4f8fd 42%,#f7fafc 100%); }
.row-title,.row-desc { display:block; }
.privacy-card { margin:16px 16px 0; padding:24px; border:1px solid #f1f5f9; border-radius:32px; background:#fff; box-shadow:0 25px 50px -12px rgba(15,23,42,.10); box-sizing:border-box; }
.privacy-card.loading { opacity:.55; pointer-events:none; }
.privacy-row { display:flex; min-height:68px; margin-bottom:16px; padding:12px; align-items:center; justify-content:space-between; border-radius:16px; background:#f8fafc; box-sizing:border-box; transition:background-color .15s ease,transform .15s ease; }
picker:last-of-type .privacy-row { margin-bottom:16px; }
.privacy-row:last-child { margin-bottom:0; }
.privacy-row:active { transform:scale(.99); background:#f1f5f9; }
.row-copy { flex:1; min-width:0; padding-right:12px; }
.row-title { color:#1e293b; font-size:12px; font-weight:600; line-height:18px; }
.row-desc { margin-top:2px; color:#94a3b8; font-size:11px; line-height:16px; }
.row-value { display:flex; align-items:center; flex:0 0 auto; color:#2563eb; font-size:12px; font-weight:600; }
.row-value image { display:block; width:16px; height:16px; margin-left:4px; }
.privacy-toggle { position:relative; width:48px; height:24px; flex:0 0 48px; border-radius:999px; background:#e2e8f0; transition:background-color .15s ease; }
.privacy-toggle.active { background:#2563eb; }
.privacy-toggle.disabled { opacity:.55; pointer-events:none; }
.toggle-thumb { position:absolute; top:4px; left:4px; width:16px; height:16px; border-radius:50%; background:#fff; box-shadow:0 1px 3px rgba(15,23,42,.18); transition:transform .15s ease; }
.privacy-toggle.active .toggle-thumb { transform:translateX(24px); }
.privacy-error { margin:16px; padding:48px 24px; display:flex; align-items:center; flex-direction:column; border:1px solid #f1f5f9; border-radius:32px; color:#64748b; background:#fff; box-shadow:0 25px 50px -12px rgba(15,23,42,.10); }.privacy-error button { height:40px; min-height:40px; margin-top:20px; padding:0 20px; border:0; border-radius:12px; color:#fff; background:#2563eb; font-size:14px; line-height:40px; }
@media (orientation:landscape) and (max-height:500px) { .privacy-card { margin:8px 24px 0; padding:14px; display:grid; grid-template-columns:repeat(3,minmax(0,1fr)); gap:10px; border-radius:24px; }.privacy-row,picker:last-of-type .privacy-row { min-height:70px; margin:0; padding:10px; }.row-value { margin-left:4px; }.privacy-toggle { width:42px; flex-basis:42px; }.privacy-toggle.active .toggle-thumb { transform:translateX(18px); } }
</style>
