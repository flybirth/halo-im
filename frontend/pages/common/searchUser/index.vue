<template>
  <view class="search-page">
    <NavBar title="搜索用户" />
    <scroll-view class="search-scroll" scroll-y><view class="search-content">
      <view class="search-heading"><view class="heading-icon"><image src="/static/icons/reference-user-plus-blue.png" mode="aspectFit" /></view><view><text>查找 LINKX 用户</text><text>输入完整、准确的 LINKX 号或账号</text></view></view>
      <view class="search-card">
        <view class="search-field"><image src="/static/icons/reference-search-blue.png" mode="aspectFit" /><input v-model="keyword" maxlength="64" placeholder="输入完整 LINKX号 / 账号" confirm-type="search" @confirm="handleSearch" /><button v-if="keyword" class="clear-button" aria-label="清除搜索" @click="clearSearch"><image src="/static/icons/reference-x-grey.png" mode="aspectFit" /></button><button class="search-action" :disabled="loading || !keyword.trim()" @click="handleSearch">{{ loading ? '查找中' : '查找' }}</button></view>
        <text class="search-tip">仅精确匹配 LINKX号或完整账号，不按昵称或手机号查找</text>
      </view>

      <view v-if="results.length" class="result-card"><text class="result-heading">搜索结果 · {{ results.length }}</text><view class="result-list">
        <view v-for="item in results" :key="item.user_id" class="result-item" @click="goUserCard(item)">
          <MyAvatar class="result-avatar" :src="item.avatar" :name="item.nickname || item.username" :user-id="item.user_id" :size="96" />
          <view class="result-info"><view><text class="result-name">{{ isOfficialCustomerService(item.user_id) ? 'LINKX 官方客服' : (item.nickname || item.username || 'LINKX 用户') }}</text><OfficialBadge v-if="isOfficialCustomerService(item.user_id)" compact /></view><text class="result-id">LINKX号：{{ item.registration_no_masked || '—' }}</text><text class="result-signature">{{ item.signature || '这个人很低调，什么都没写' }}</text></view>
          <button class="view-button" @click.stop="goUserCard(item)">查看</button>
        </view>
      </view></view>

      <view v-else-if="loading" class="search-state"><view class="loading-ring" /><text>正在查找 LINKX 用户...</text></view>
      <view v-else-if="searched" class="search-state"><view class="state-icon"><image src="/static/icons/reference-search-blue.png" mode="aspectFit" /></view><text>未找到用户</text><text>请检查输入内容，或尝试完整的 LINKX 号</text></view>
      <view v-else class="search-state"><view class="state-icon"><image src="/static/icons/reference-user-plus-blue.png" mode="aspectFit" /></view><text>查找并连接好友</text><text>找到用户后可先查看资料，再决定是否添加好友</text></view>
    </view></scroll-view>
  </view>
</template>

<script setup>
import { ref } from 'vue'
import { searchUser } from '../../../api/user.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'
import OfficialBadge from '../../../components/OfficialBadge/index.vue'
import { isOfficialCustomerService } from '../../../utils/storage.js'

const keyword = ref('')
const results = ref([])
const searched = ref(false)
const loading = ref(false)
async function handleSearch() {
  const value = keyword.value.trim()
  if (!value || loading.value) return
  loading.value = true; searched.value = true
  try {
    const res = await searchUser(value)
    results.value = Array.isArray(res.data?.data) ? res.data.data : res.data?.data ? [res.data.data] : []
  } catch (error) { results.value = []; uni.showToast({ title: error?.message || '查找失败，请稍后重试', icon: 'none' }) }
  finally { loading.value = false }
}
function clearSearch() { keyword.value = ''; results.value = []; searched.value = false }
function goUserCard(item) { if (item.user_id) uni.navigateTo({ url: `/pages/common/userCard/index?user_id=${encodeURIComponent(item.user_id)}` }) }
</script>

<style scoped>
.search-page{height:100vh;height:100dvh;display:flex;flex-direction:column;overflow:hidden;background:#edf5ff}.search-scroll{flex:1;min-height:0}.search-content{width:100%;max-width:680px;margin:0 auto;padding:20px 16px calc(24px + env(safe-area-inset-bottom));box-sizing:border-box}.search-heading{padding:0 4px 14px;display:flex;align-items:center;gap:12px}.heading-icon{width:48px;height:48px;flex:0 0 48px;display:flex;align-items:center;justify-content:center;border-radius:16px;background:#eff6ff}.heading-icon image{width:23px;height:23px}.search-heading>view:last-child text{display:block}.search-heading>view:last-child text:first-child{color:#0f172a;font-size:18px;font-weight:600;line-height:25px}.search-heading>view:last-child text:last-child{margin-top:2px;color:#64748b;font-size:10px;line-height:15px}
.search-card{padding:16px;border:1px solid rgba(31,75,156,.08);border-radius:24px;background:#fff;box-shadow:0 14px 34px rgba(27,69,139,.06)}.search-field{height:48px;padding:0 5px 0 13px;display:flex;align-items:center;border:1px solid #cbd5e1;border-radius:16px;background:#f8fafc;box-sizing:border-box;transition:border-color .16s ease,box-shadow .16s ease}.search-field:focus-within{border-color:#3b82f6;background:#fff;box-shadow:0 0 0 3px rgba(37,99,235,.1)}.search-field>image{width:18px;height:18px;flex:0 0 18px}.search-field input{min-width:0;height:46px;flex:1;margin-left:8px;border:0!important;background:transparent!important;box-shadow:none!important;font-size:12px}.clear-button{width:34px;height:34px;min-height:34px;flex:0 0 34px;margin:0;padding:0;display:flex;align-items:center;justify-content:center;border:0;border-radius:50%;background:transparent}.clear-button::after{border:0}.clear-button image{width:15px;height:15px}.search-action{height:38px;min-height:38px;flex:0 0 auto;margin:0;padding:0 14px;border:0;border-radius:12px;color:#fff;background:#2563eb;font-size:11px;font-weight:600;line-height:38px}.search-action::after{border:0}.search-action[disabled]{color:#94a3b8;background:#e2e8f0;opacity:1}.search-tip{display:block;margin:9px 2px 0;color:#94a3b8;font-size:9px}
.result-card{margin-top:14px;padding:18px;border:1px solid rgba(31,75,156,.08);border-radius:32px;background:#fff;box-shadow:0 18px 46px rgba(27,69,139,.07)}.result-heading{display:block;padding-bottom:10px;color:#64748b;font-size:10px;font-weight:700}.result-item{min-height:72px;padding:12px;display:flex;align-items:center;border-radius:18px;background:#f8fafc}.result-item+.result-item{margin-top:7px}.result-item :deep(.avatar-wrapper){width:48px!important;height:48px!important;border-radius:16px!important}.result-info{min-width:0;flex:1;margin-left:12px}.result-info>view{display:flex;align-items:center;gap:5px}.result-name{min-width:0;overflow:hidden;color:#0f172a;font-size:13px;font-weight:600;text-overflow:ellipsis;white-space:nowrap}.result-id,.result-signature{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.result-id{margin-top:2px;color:#2563eb;font-size:9px}.result-signature{margin-top:1px;color:#94a3b8;font-size:9px}.view-button{height:36px;min-height:36px;flex:0 0 auto;margin:0 0 0 8px;padding:0 12px;border:0;border-radius:12px;color:#fff;background:#2563eb;font-size:10px;font-weight:600;line-height:36px}.view-button::after{border:0}
.search-state{min-height:270px;display:flex;align-items:center;justify-content:center;flex-direction:column;text-align:center}.state-icon{width:52px;height:52px;display:flex;align-items:center;justify-content:center;border-radius:18px;background:#eff6ff}.state-icon image{width:25px;height:25px}.loading-ring{width:24px;height:24px;border:3px solid #dbeafe;border-top-color:#2563eb;border-radius:50%;animation:search-spin .72s linear infinite}.search-state>text:nth-child(2){margin-top:12px;color:#334155;font-size:13px;font-weight:700}.search-state>text:nth-child(3){max-width:250px;margin-top:3px;color:#94a3b8;font-size:10px;line-height:16px}@keyframes search-spin{to{transform:rotate(360deg)}}
@media(max-width:340px){.search-content{padding-right:10px;padding-left:10px}.search-heading>view:last-child text:last-child{display:none}.search-card{padding:12px}.search-action{padding:0 10px}.result-card{padding:14px 10px;border-radius:26px}}
@media(orientation:landscape) and (max-height:500px){.search-content{max-width:900px;padding:8px 24px 14px;display:grid;grid-template-columns:.85fr 1.15fr;gap:10px 16px}.search-heading{grid-column:1/-1;padding-bottom:4px}.search-card{grid-column:1;margin:0}.result-card,.search-state{grid-column:2;grid-row:2;margin-top:0;min-height:190px}.result-card{max-height:210px;overflow:auto}.search-state{min-height:190px}}
</style>
