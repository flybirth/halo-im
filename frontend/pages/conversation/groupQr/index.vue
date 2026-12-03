<template>
  <view class="page-container invite-page">
    <NavBar title="群邀请" />

    <scroll-view class="invite-scroll" scroll-y>
      <view v-if="loading" class="state-view"><view class="spinner" /><text>正在加载群邀请信息</text></view>
      <view v-else-if="errorText" class="state-view">
        <text class="state-title">群邀请信息加载失败</text>
        <text>{{ errorText }}</text>
        <button @click="loadGroupInvite">重新加载</button>
      </view>
      <view v-else class="invite-content">
        <view class="invite-sheet">
          <view class="group-heading">
            <MyAvatar :src="groupInfo.faceURL" :name="groupInfo.groupName" :size="96" :round="false" />
            <view class="group-copy">
              <text class="group-name text-ellipsis">{{ groupInfo.groupName || 'LINKX 群聊' }}</text>
              <text>{{ groupInfo.memberCount || 0 }} 位成员</text>
            </view>
          </view>

          <view class="invite-code-panel" @click="copyInviteCode">
            <text class="invite-code-label">群邀请码</text>
            <text class="invite-code-value">{{ inviteCode }}</text>
            <text class="invite-code-action">点击复制</text>
          </view>

          <view class="invite-guide">
            <text class="guide-title">如何加入群聊</text>
            <text class="guide-copy">将 6 位邀请码发送给好友，对方可在“添加群聊”中输入邀请码查找并加入。</text>
          </view>
        </view>

        <view class="invite-actions">
          <button class="primary-action" @click="copyInviteCode">复制群邀请码</button>
        </view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { reactive, ref } from 'vue'
import { onLoad } from '@dcloudio/uni-app'
import { getGroupInviteCode } from '../../../api/group.js'
import { getSpecifiedGroupsInfo } from '../../../composables/useIMSDK.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'

const groupID = ref('')
const inviteCode = ref('')
const groupInfo = reactive({})
const loading = ref(true)
const errorText = ref('')

onLoad((query = {}) => {
  groupID.value = String(query.group_id || query.groupID || '')
  loadGroupInvite()
})

async function loadGroupInvite() {
  if (!groupID.value) {
    loading.value = false
    errorText.value = '缺少群聊信息'
    return
  }
  loading.value = true
  errorText.value = ''
  try {
    const [codeResponse, groupResponse] = await Promise.all([
      getGroupInviteCode(groupID.value),
      getSpecifiedGroupsInfo([groupID.value]),
    ])
    inviteCode.value = String(codeResponse?.data?.invite_code || '').toUpperCase()
    const groups = groupResponse?.data || groupResponse || []
    Object.assign(groupInfo, Array.isArray(groups) ? (groups[0] || {}) : {})
    if (!inviteCode.value) throw new Error('群邀请码不可用')
    loading.value = false
  } catch (error) {
    loading.value = false
    errorText.value = error?.message || '请检查网络后重试'
  }
}

function copyInviteCode() {
  if (!inviteCode.value) return
  uni.setClipboardData({
    data: inviteCode.value,
    success: () => uni.showToast({ title: '群邀请码已复制', icon: 'success' }),
    fail: () => uni.showToast({ title: '复制失败，请重试', icon: 'none' }),
  })
}

</script>

<style scoped>
.invite-page { height:100vh; height:100dvh; display:flex; flex-direction:column; overflow:hidden; color:var(--im-ink); background:linear-gradient(180deg,#ebf3ff 0,#f4f8fd 44%,#f7fafc 100%); }
.invite-scroll { flex:1; min-height:0; }
.invite-content { max-width:420px; margin:0 auto; padding:22px 22px calc(32px + env(safe-area-inset-bottom)); box-sizing:border-box; }
.invite-sheet { padding:22px; border:1px solid rgba(255,255,255,.9); border-radius:12px; background:#fff; box-shadow:0 8px 24px rgba(15,23,42,.09); box-sizing:border-box; }
.group-heading { display:flex; align-items:center; gap:12px; }
.group-copy { flex:1; min-width:0; }
.group-copy text { display:block; }
.group-name { color:#0f172a; font-size:16px; font-weight:600; line-height:23px; }
.group-copy text:last-child { margin-top:3px; color:#94a3b8; font-size:11px; line-height:16px; }
.invite-code-panel { margin-top:22px; padding:22px 18px; display:flex; flex-direction:column; align-items:center; border:1px solid #dbe7ff; border-radius:12px; background:linear-gradient(145deg,#f7faff,#edf4ff); cursor:pointer; }
.invite-code-panel:active { opacity:.72; }
.invite-code-label { color:#64748b; font-size:12px; }
.invite-code-value { margin-top:9px; color:#1558ff; font-family:var(--linkx-font-display); font-size:34px; font-weight:600; letter-spacing:7px; line-height:1.2; }
.invite-code-action { margin-top:8px; color:#8ca0bf; font-size:11px; }
.invite-guide { margin-top:18px; padding-top:16px; border-top:1px solid #edf1f6; }
.guide-title,.guide-copy { display:block; }
.guide-title { color:#334155; font-size:13px; font-weight:600; }
.guide-copy { margin-top:6px; color:#7a879b; font-size:12px; line-height:1.7; }
.invite-actions { margin-top:14px; display:grid; grid-template-columns:1fr; gap:10px; }
.invite-actions button { height:44px; min-height:44px; margin:0; padding:0 10px; border:0; border-radius:8px; font-size:13px; font-weight:600; line-height:44px; }
.invite-actions button::after { border:0; }
.primary-action { color:#fff; background:#1558ff; }
.invite-actions button:active { transform:scale(.98); }
.state-view { min-height:340px; padding:30px; display:flex; flex-direction:column; align-items:center; justify-content:center; gap:8px; color:#94a3b8; font-size:12px; text-align:center; }
.state-title { color:#52627a; font-size:15px; font-weight:600; }
.state-view button { min-width:112px; height:40px; min-height:40px; margin-top:12px; border:0; border-radius:8px; color:#fff; background:#1558ff; font-size:13px; line-height:40px; }
.state-view button::after { border:0; }
.spinner { width:24px; height:24px; margin-bottom:6px; border:3px solid #dbe7ff; border-top-color:#1558ff; border-radius:50%; animation:spin .8s linear infinite; }
@keyframes spin { to { transform:rotate(360deg); } }
@media (max-width:360px) { .invite-content { padding-right:14px; padding-left:14px; }.invite-sheet { padding:16px; }.invite-code-value { font-size:30px; letter-spacing:5px; } }
</style>
