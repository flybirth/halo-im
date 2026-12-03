<template>
  <view class="page-container help-page">
    <NavBar title="帮助与反馈" />
    <scroll-view class="help-scroll" scroll-y>
      <view class="help-card faq-card">
        <view v-for="(item,index) in faqs" :key="item.q" class="faq" :class="{ open: openFaq === index }" @click="openFaq = openFaq === index ? -1 : index">
          <view class="question-row"><text class="question">{{ item.q }}</text><image class="faq-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" /></view>
          <text v-if="openFaq === index" class="answer">{{ item.a }}</text>
        </view>
      </view>
      <view class="help-card feedback-card">
        <view class="feedback-heading"><view><text class="feedback-title">提交建议与体验反馈</text><text class="feedback-desc">请描述问题、出现时间和使用设备</text></view><text class="feedback-count">{{ feedback.length }} / 500</text></view>
        <textarea v-model="feedback" class="feedback-textarea" placeholder="请尽量描述复现步骤…" maxlength="500" />
        <button class="feedback-submit" :loading="submitting" :disabled="submitting || !feedback.trim()" @click="submitFeedback">{{ submitting ? '提交中' : '提交反馈' }}</button>
        <text class="version">当前版本：{{ appVersionName }}</text>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { ref } from 'vue'
import { onShow } from '@dcloudio/uni-app'
import NavBar from '../../../components/NavBar/index.vue'
import { submitFeedback as submitFeedbackApi } from '../../../api/user.js'
import { getBundledAppVersionName, getInstalledAppVersion } from '../../../utils/appVersion.js'

const feedback = ref('')
const openFaq = ref(0)
const submitting = ref(false)
const appVersionName = ref(getBundledAppVersionName())
const faqs = [
  { q: '收不到消息怎么办？', a: '请检查网络和系统通知权限，并确认 LINKX 可以在后台正常运行。' },
  { q: '通话无法接通怎么办？', a: '请允许麦克风和摄像头权限，并切换到稳定网络后重试。' },
  { q: '如何保护账号？', a: '不要向他人透露密码和验证码，发现异常请立即修改密码。' },
]
onShow(() => {
  void getInstalledAppVersion().then(({ versionName }) => {
    if (versionName) appVersionName.value = versionName
  })
})
async function submitFeedback() {
  if (!feedback.value.trim() || submitting.value) return
  const system = uni.getSystemInfoSync()
  submitting.value = true
  try {
    await submitFeedbackApi({
      content: feedback.value.trim(),
      app_version: appVersionName.value,
      device_info: `${system.platform || ''} ${system.system || ''} ${system.model || ''}`.trim(),
    })
    uni.showToast({ title: '反馈已提交', icon: 'success' })
    feedback.value = ''
  } catch (error) {
    uni.showToast({ title: error?.message || '提交失败，请稍后重试', icon: 'none' })
  } finally { submitting.value = false }
}
</script>

<style scoped>
.help-page { overflow:hidden; background:linear-gradient(180deg,#ebf3ff 0,#f4f8fd 42%,#f7fafc 100%); }
.help-scroll { flex:1; min-height:0; box-sizing:border-box; }
.question,.answer,.feedback-title,.feedback-desc,.version { display:block; }
.help-card { margin:16px 16px 0; padding:24px; border:1px solid #f1f5f9; border-radius:32px; background:#fff; box-shadow:0 25px 50px -12px rgba(15,23,42,.10); box-sizing:border-box; }
.faq { margin-bottom:10px; padding:12px; border-radius:16px; background:#f8fafc; transition:background-color .15s ease,transform .15s ease; }
.faq:last-child { margin-bottom:0; }
.faq:active { transform:scale(.99); background:#f1f5f9; }
.question-row { min-height:24px; display:flex; align-items:center; justify-content:space-between; }
.question { flex:1; min-width:0; color:#1e293b; font-size:12px; font-weight:600; line-height:18px; }
.faq-chevron { display:block; width:16px; height:16px; margin-left:10px; transition:transform .18s ease; }
.faq.open .faq-chevron { transform:rotate(90deg); }
.answer { margin-top:8px; padding-top:8px; border-top:1px solid #e2e8f0; color:#64748b; font-size:12px; line-height:19px; animation:reference-answer-in .15s ease-out both; }
.feedback-card { margin-top:16px; margin-bottom:calc(24px + env(safe-area-inset-bottom)); }
.feedback-heading { display:flex; align-items:flex-start; justify-content:space-between; }
.feedback-title { color:#1d4ed8; font-size:13px; font-weight:600; line-height:19px; }
.feedback-desc { margin-top:2px; color:#94a3b8; font-size:11px; line-height:16px; }
.feedback-count { margin-left:12px; color:#94a3b8; font-size:11px; line-height:18px; }
.feedback-textarea { width:100%; height:112px; margin-top:14px; padding:12px; border:1px solid transparent; border-radius:16px; color:#334155; background:#f8fafc; box-sizing:border-box; font-size:13px; line-height:20px; transition:border-color .15s ease,background-color .15s ease,box-shadow .15s ease; }
.feedback-textarea:focus-within { border-color:#60a5fa; background:#fff; box-shadow:0 0 0 3px rgba(59,130,246,.12); }
.feedback-submit { height:40px; min-height:40px; margin:14px 0 0; border:0; border-radius:12px; color:#fff; background:#2563eb; box-shadow:0 4px 8px rgba(37,99,235,.20); font-size:13px; font-weight:600; line-height:40px; }
.feedback-submit::after { border:0; }
.feedback-submit[disabled] { color:#fff; background:#93c5fd; box-shadow:none; opacity:1; }
.version { margin-top:12px; color:#94a3b8; font-size:11px; line-height:16px; text-align:center; }
@keyframes reference-answer-in { from { opacity:0; transform:translateY(-3px); } }
@media (orientation:landscape) and (max-height:500px) { .help-scroll { padding:8px 24px 16px; }.help-card { margin:0; padding:14px; border-radius:24px; }.faq-card { display:grid; grid-template-columns:repeat(3,minmax(0,1fr)); gap:8px; }.faq { min-height:54px; margin:0; }.answer { display:none; }.feedback-card { margin-top:10px; display:grid; grid-template-columns:1fr 1.4fr 150px; gap:10px; align-items:center; }.feedback-textarea { height:76px; margin:0; }.feedback-submit { margin:0; }.version { grid-column:3; margin:0; } }
</style>
