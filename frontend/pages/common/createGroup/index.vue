<template>
  <view class="group-page">
    <NavBar title="创建群组" />
    <scroll-view class="group-scroll" scroll-y><view class="group-content"><view class="group-card">
      <view class="group-heading"><view class="heading-icon"><image src="/static/icons/reference-users-indigo.png" mode="aspectFit" /></view><view><text class="heading-title">创建全新群聊</text><text class="heading-desc">设置群名称并选择至少一位联系人</text></view><text class="step-badge">{{ selectedMembers.length ? '2 / 2' : '1 / 2' }}</text></view>

      <view class="group-name-field"><view class="field-heading"><text>群聊名称</text><text>{{ groupName.length }} / 30</text></view><input v-model="groupName" class="group-name-input" placeholder="输入群聊名称" :maxlength="30" /></view>

      <view class="member-section">
        <view class="member-heading"><view><text>选择拉入的联系人</text><text>{{ selectedMembers.length }} 人已选</text></view><button @click="goChooseContact"><image src="/static/icons/reference-user-plus-blue.png" mode="aspectFit" /><text>{{ selectedMembers.length ? '重新选择' : '选择联系人' }}</text></button></view>
        <view v-if="selectedMembers.length" class="selected-list">
          <view v-for="member in selectedMembers" :key="member.friendUserID || member.userID" class="member-row">
            <MyAvatar class="member-avatar" :src="member.faceURL" :name="member.remark || member.nickname" :user-id="member.friendUserID || member.userID" :size="64" />
            <view class="member-copy"><text>{{ member.remark || member.nickname || 'LINKX 用户' }}</text><text>{{ member.signature || 'LINKX 联系人' }}</text></view>
            <button class="member-remove" :aria-label="`移除 ${member.remark || member.nickname || '成员'}`" @click="removeMember(member)"><image src="/static/icons/reference-x-grey.png" mode="aspectFit" /></button>
          </view>
        </view>
        <view v-else class="member-empty" @click="goChooseContact"><view><image src="/static/icons/reference-users-indigo.png" mode="aspectFit" /></view><text>还没有选择联系人</text><text>点击这里从好友列表选择群成员</text></view>
      </view>

      <button class="create-btn" :loading="loading" :disabled="loading || !canCreate" @click="handleCreate">{{ loading ? '正在创建' : `立即创建群聊${selectedMembers.length ? `（${selectedMembers.length + 1}人）` : ''}` }}</button>
      <view class="group-note"><image src="/static/icons/reference-shield-blue.png" mode="aspectFit" /><text>群聊创建后可继续邀请成员并设置群公告</text></view>
    </view></view></scroll-view>
  </view>
</template>

<script setup>
import { computed, ref } from 'vue'
import { createGroup } from '../../../api/group.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'

const groupName = ref('')
const selectedMembers = ref([])
const loading = ref(false)
const canCreate = computed(() => Boolean(groupName.value.trim()) && selectedMembers.value.length > 0)

function goChooseContact() {
  uni.navigateTo({ url: '/pages/common/contactChoose/index', events: { onChoose: (data) => { selectedMembers.value = Array.isArray(data.selected) ? data.selected : [] } } })
}
function removeMember(member) {
  const id = member.friendUserID || member.userID
  selectedMembers.value = selectedMembers.value.filter((item) => (item.friendUserID || item.userID) !== id)
}
async function handleCreate() {
  if (loading.value) return
  const name = groupName.value.trim()
  if (!name) return uni.showToast({ title: '请输入群聊名称', icon: 'none' })
  if (!selectedMembers.value.length) return uni.showToast({ title: '请至少选择一位联系人', icon: 'none' })
  loading.value = true
  try {
    const memberIds = selectedMembers.value.map((member) => member.friendUserID || member.userID).filter(Boolean)
    await createGroup({ name, member_ids: memberIds })
    uni.showToast({ title: '群聊创建成功', icon: 'success' })
    setTimeout(() => uni.navigateBack(), 500)
  } catch (error) { uni.showToast({ title: error?.message || '创建失败，请稍后重试', icon: 'none' }) }
  finally { loading.value = false }
}
</script>

<style scoped>
.group-page{height:100vh;height:100dvh;display:flex;flex-direction:column;overflow:hidden;background:#edf5ff}.group-scroll{flex:1;min-height:0}.group-content{width:100%;max-width:640px;margin:0 auto;padding:20px 16px calc(26px + env(safe-area-inset-bottom));box-sizing:border-box}.group-card{padding:24px;border:1px solid rgba(31,75,156,.08);border-radius:32px;background:#fff;box-shadow:0 18px 46px rgba(27,69,139,.07)}
.group-heading{padding-bottom:16px;display:flex;align-items:center;gap:12px;border-bottom:1px solid #f1f5f9}.heading-icon{width:48px;height:48px;flex:0 0 48px;display:flex;align-items:center;justify-content:center;border-radius:16px;background:#eef2ff}.heading-icon image{width:23px;height:23px}.group-heading>view:nth-child(2){min-width:0;flex:1}.heading-title,.heading-desc{display:block}.heading-title{color:#0f172a;font-size:17px;font-weight:600;line-height:24px}.heading-desc{margin-top:2px;color:#64748b;font-size:10px;line-height:15px}.step-badge{flex:0 0 auto;padding:5px 9px;border-radius:999px;color:#4f46e5;background:#eef2ff;font-size:10px;font-weight:700}
.group-name-field{margin-top:20px}.field-heading{margin-bottom:7px;display:flex;align-items:center;justify-content:space-between}.field-heading text:first-child{color:#334155;font-size:12px;font-weight:600}.field-heading text:last-child{color:#94a3b8;font-size:9px}.group-name-input{width:100%;height:48px;padding:0 14px;border:1px solid #cbd5e1;border-radius:16px;color:#0f172a;background:#f8fafc;font-size:14px;font-weight:600;box-sizing:border-box}.group-name-input:focus{border-color:#6366f1;background:#fff;box-shadow:0 0 0 3px rgba(79,70,229,.1)}
.member-section{margin-top:20px}.member-heading{display:flex;align-items:center;justify-content:space-between;gap:12px}.member-heading>view text{display:block}.member-heading>view text:first-child{color:#334155;font-size:12px;font-weight:600}.member-heading>view text:last-child{margin-top:2px;color:#94a3b8;font-size:9px}.member-heading>button{height:38px;min-height:38px;margin:0;padding:0 11px;display:flex;align-items:center;justify-content:center;gap:5px;border:0;border-radius:12px;color:#2563eb;background:#eff6ff;font-size:10px;font-weight:600;line-height:38px}.member-heading>button::after{border:0}.member-heading>button image{width:15px;height:15px}
.selected-list{max-height:258px;margin-top:10px;padding:6px;overflow:auto;border:1px solid #e2e8f0;border-radius:18px;background:#f8fafc}.member-row{min-height:56px;padding:8px 9px;display:flex;align-items:center;border-radius:14px;background:#fff}.member-row+.member-row{margin-top:5px}.member-row :deep(.avatar-wrapper){width:32px!important;height:32px!important;border-radius:11px!important}.member-copy{min-width:0;flex:1;margin-left:10px}.member-copy text{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.member-copy text:first-child{color:#0f172a;font-size:12px;font-weight:700}.member-copy text:last-child{margin-top:1px;color:#94a3b8;font-size:9px}.member-remove{width:44px;height:44px;min-height:44px;flex:0 0 44px;margin:0;padding:0;display:flex;align-items:center;justify-content:center;border:0;border-radius:12px;background:#f8fafc}.member-remove::after{border:0}.member-remove image{width:16px;height:16px}.member-empty{min-height:138px;margin-top:10px;display:flex;align-items:center;justify-content:center;flex-direction:column;border:1px dashed #c7d2fe;border-radius:18px;background:#f8fafc;text-align:center}.member-empty>view{width:42px;height:42px;display:flex;align-items:center;justify-content:center;border-radius:14px;background:#eef2ff}.member-empty image{width:21px;height:21px}.member-empty>text:nth-child(2){margin-top:9px;color:#334155;font-size:12px;font-weight:700}.member-empty>text:nth-child(3){margin-top:3px;color:#94a3b8;font-size:9px}
.create-btn{width:100%;height:48px;min-height:48px;margin:22px 0 0;border:0;border-radius:16px;color:#fff;background:#4f46e5;font-size:14px;font-weight:600;line-height:48px;box-shadow:0 12px 28px rgba(79,70,229,.22)}.create-btn::after{border:0}.create-btn[disabled]{color:#94a3b8;background:#e2e8f0;box-shadow:none;opacity:1}.group-note{margin-top:13px;display:flex;align-items:center;justify-content:center;gap:6px;color:#64748b}.group-note image{width:14px;height:14px}.group-note text{font-size:9px}
@media(max-width:340px){.group-content{padding-right:10px;padding-left:10px}.group-card{padding:20px 16px;border-radius:26px}.heading-desc{display:none}.member-heading>button text{display:none}.member-heading>button{width:38px;padding:0}}
@media(orientation:landscape) and (max-height:500px){.group-content{max-width:840px;padding:8px 24px 14px}.group-card{padding:18px 22px;display:grid;grid-template-columns:minmax(0,.85fr) minmax(0,1.15fr);grid-template-rows:62px 76px 74px 48px;gap:8px 20px;border-radius:26px}.group-heading{grid-column:1/-1;padding-bottom:9px}.group-name-field{grid-column:1;grid-row:2;margin-top:0}.member-section{grid-column:2;grid-row:2/5;margin-top:0}.selected-list{max-height:150px}.member-empty{min-height:140px}.create-btn{grid-column:1;grid-row:4;margin-top:0}.group-note{grid-column:1;grid-row:3;margin-top:0;align-self:center}}
</style>
