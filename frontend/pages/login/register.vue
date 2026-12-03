<template>
  <view class="page register-page">
    <NavBar title="注册账号" />
    <scroll-view class="auth-scroll" scroll-y>
      <view class="form-card">
      <view class="register-heading">使用邮箱验证后创建 LINKX 账号</view>
      <view class="input-item">
        <text class="input-label">用户名</text>
        <input class="input-field" placeholder="请输入用户名" @input="updateFormField('username', $event)" @blur="updateFormField('username', $event)" />
      </view>
      <view class="input-item">
        <text class="input-label">邮箱</text>
        <input class="input-field" placeholder="请输入邮箱" @input="updateFormField('email', $event)" @blur="updateFormField('email', $event)" />
      </view>
      <view class="input-item code-row">
        <view class="code-control">
          <text class="input-label">邮箱验证码</text>
          <input class="input-field" placeholder="请输入6位验证码" type="number" @input="updateFormField('email_code', $event)" @blur="updateFormField('email_code', $event)" />
        </view>
        <button class="code-btn" :disabled="countdown > 0 || sending" @click="sendEmailCode">
          {{ countdown > 0 ? `${countdown}s` : '获取验证码' }}
        </button>
      </view>
      <view class="input-item">
        <text class="input-label">邀请码（可选）</text>
        <input
          :value="invitationCodePreset"
          class="input-field"
          placeholder="请输入邀请码"
          @input="updateFormField('invitation_code', $event)"
          @blur="updateFormField('invitation_code', $event)"
        />
      </view>
      <view class="input-item">
        <text class="input-label">密码</text>
        <input class="input-field" placeholder="至少6位" type="password" @input="updateFormField('password', $event)" @blur="updateFormField('password', $event)" />
      </view>
      <view v-if="form.password" class="password-strength"><view><text :class="{ active: passwordStrength >= 1 }" /><text :class="{ active: passwordStrength >= 2 }" /><text :class="{ active: passwordStrength >= 3 }" /></view><text>{{ passwordStrengthText }}</text></view>
      <view class="input-item">
        <text class="input-label">确认密码</text>
        <input class="input-field" placeholder="请再次输入密码" type="password" @input="updateFormField('confirmPassword', $event)" @blur="updateFormField('confirmPassword', $event)" />
      </view>
      <button class="primary-btn" :loading="loading" :disabled="loading" @click="triggerRegister">
        {{ loading ? '注册中...' : '注册' }}
      </button>
      <text v-if="submitError" class="form-error">{{ submitError }}</text>
      <view class="login-return"><text>已有账号？</text><text class="login-return-action" @click="goLogin">返回登录</text></view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import { onLoad } from '@dcloudio/uni-app'
import { registerByEmail, sendRegistrationCode } from '../../api/auth.js'
import { getClientDeviceID } from '../../utils/storage.js'
import { getOpenIMPlatformID } from '../../utils/platform.js'
import NavBar from '../../components/NavBar/index.vue'
import { completeAppAuthentication } from '../../services/app-authentication.js'

const loading = ref(false)
const sending = ref(false)
const submitError = ref('')
let submitTriggerLocked = false
const invitationCodePreset = ref('')
const form = reactive({ username: '', email: '', email_code: '', invitation_code: '', password: '', confirmPassword: '' })
const countdown = ref(0)
let countdownTimer = null
const passwordStrength = computed(() => {
  let score = form.password.length >= 6 ? 1 : 0
  if (/[a-z]/i.test(form.password) && /\d/.test(form.password)) score += 1
  if (form.password.length >= 10 && /[^a-z\d]/i.test(form.password)) score += 1
  return Math.min(score, 3)
})
const passwordStrengthText = computed(() => ['密码过短', '强度较弱', '强度适中', '强度较高'][passwordStrength.value])

onLoad((query) => {
  if (query?.invitation_code) {
    invitationCodePreset.value = decodeURIComponent(query.invitation_code)
    form.invitation_code = invitationCodePreset.value
  }
})

function updateFormField(field, event) {
  form[field] = event?.detail?.value ?? event?.target?.value ?? ''
  submitError.value = ''
}

function goLogin() {
  const pages = getCurrentPages()
  if (pages.length > 1) uni.navigateBack()
  else uni.reLaunch({ url: '/pages/login/index' })
}

function isValidEmail(value) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(String(value || '').trim())
}

async function sendEmailCode() {
  if (sending.value || countdown.value > 0) return
  const email = form.email.trim()
  if (!isValidEmail(email)) {
    submitError.value = '请输入有效邮箱'
    return uni.showToast({ title: '请输入有效邮箱', icon: 'none' })
  }
  sending.value = true
  try {
    const response = await sendRegistrationCode(email)
    if (response.data?.delivery_configured === false) {
      uni.showModal({ title: '暂时无法发送', content: '邮箱服务尚未配置，请联系管理员。', showCancel: false })
      return
    }
    countdown.value = 60
    countdownTimer = setInterval(() => {
      countdown.value--
      if (countdown.value <= 0) clearInterval(countdownTimer)
    }, 1000)
    uni.showToast({ title: '验证码已发送', icon: 'success' })
  } catch (error) {
    uni.showToast({ title: error?.message || '验证码发送失败', icon: 'none' })
  } finally {
    sending.value = false
  }
}

async function handleRegister() {
  if (loading.value) return
  submitError.value = ''
  const failValidation = (message) => {
    submitError.value = message
    uni.showToast({ title: message, icon: 'none' })
  }
  if (!form.username.trim()) return failValidation('请输入用户名')
  if (!isValidEmail(form.email)) return failValidation('请输入有效邮箱')
  if (!/^\d{6}$/.test(form.email_code.trim())) return failValidation('请输入邮箱验证码')
  if (form.password.length < 6) return failValidation('密码至少6位')
  if (form.password !== form.confirmPassword) return failValidation('两次密码不一致')

  loading.value = true
  try {
    const payload = {
      username: form.username.trim(), password: form.password, platform_id: getOpenIMPlatformID(),
      email: form.email.trim().toLowerCase(), email_code: form.email_code.trim(),
      invitation_code: form.invitation_code.trim(),
      device_id: getClientDeviceID(),
    }
    const response = await registerByEmail(payload)
    const data = response.data
    await completeAppAuthentication(data)
  } catch (e) {
    submitError.value = e?.message || '注册失败，请稍后重试'
    uni.showToast({ title: submitError.value, icon: 'none' })
  } finally {
    loading.value = false
  }
}

function triggerRegister() {
  if (submitTriggerLocked || loading.value) return
  submitTriggerLocked = true
  Promise.resolve(handleRegister()).finally(() => {
    setTimeout(() => {
      submitTriggerLocked = false
    }, 300)
  })
}

function handleNativeRegisterClick(event) {
  if (!event?.target?.closest?.('.register-page .primary-btn')) return
  // H5 may forward uni-input changes after the first uni-button click.
  const fields = event.target.closest('.register-page')?.querySelectorAll('input') || []
  if (fields.length >= 6) {
    form.username = fields[0].value || ''
    form.email = fields[1].value || ''
    form.email_code = fields[2].value || ''
    form.invitation_code = fields[3].value || ''
    form.password = fields[4].value || ''
    form.confirmPassword = fields[5].value || ''
  }
  triggerRegister()
}

onMounted(() => {
  if (typeof document !== 'undefined') document.addEventListener('click', handleNativeRegisterClick, true)
})

onBeforeUnmount(() => {
  if (typeof document !== 'undefined') document.removeEventListener('click', handleNativeRegisterClick, true)
  if (countdownTimer) clearInterval(countdownTimer)
})
</script>

<style scoped>
.page { min-height:100vh; background:#fff; }
.auth-scroll { height:calc(100vh - 56px - env(safe-area-inset-top)); box-sizing:border-box; }
.form-card { width:100%; max-width:384px; margin:0 auto; padding:16px 16px calc(24px + env(safe-area-inset-bottom)); border:0!important; border-radius:0!important; background:#fff!important; box-shadow:none!important; box-sizing:border-box; }
.register-heading { margin:0 0 18px; color:#64748b; font-size:12px; line-height:18px; }
.input-item { width:100%; margin-bottom:16px; border:0; background:transparent; box-shadow:none; }
.code-row { display:flex; gap:8px; align-items:flex-end; }.code-control { flex:1; min-width:0; }.code-btn { width:104px; height:46px; min-height:46px; margin:0; padding:0 8px; border:0; border-radius:12px; color:#475569; background:#f1f5f9; box-sizing:border-box; font-size:12px; font-weight:600; line-height:46px; }.code-btn::after { border:0; }
.input-label { width:max-content; margin:0 0 6px; padding:0 1px 3px; display:block; border:0; border-bottom:2px solid #2563eb; color:#0f172a; font-size:14px; font-weight:600; line-height:18px; }
.input-field { display:flex; width:100%; height:46px; min-height:46px; padding:0 16px; align-items:center; border:1px solid #e2e8f0!important; border-radius:16px; color:#1e293b; background:#fff!important; box-shadow:0 1px 2px rgba(15,23,42,.04); box-sizing:border-box; font-size:14px; line-height:20px; transition:border-color .15s ease,box-shadow .15s ease; }
.input-field:focus-within { border-color:#60a5fa!important; box-shadow:0 0 0 3px rgba(59,130,246,.12); }
:deep(.input-field .uni-input-input) { height:44px; min-height:44px; line-height:44px; }
.password-strength { margin:-8px 0 14px; display:flex; align-items:center; justify-content:space-between; color:#94a3b8; font-size:11px; }.password-strength > view { flex:1; display:flex; gap:5px; margin-right:12px; }.password-strength > view text { flex:1; height:4px; border-radius:999px; background:#e2e8f0; }.password-strength > view text.active { background:#2563eb; }
.primary-btn { width:100%; height:52px; min-height:52px; margin:2px 0 0; border-radius:16px!important; background:#2563eb!important; box-shadow:0 10px 24px rgba(37,99,235,.24)!important; font-size:16px; font-weight:600; line-height:52px; }
.form-error { margin-top:10px; padding:10px 12px; display:block; border:1px solid #fecdd3; border-radius:12px; color:#be123c; background:#fff1f2; font-size:12px; line-height:18px; text-align:left; }
.login-return { display:flex; margin-top:18px; align-items:center; justify-content:center; color:#64748b; font-size:12px; line-height:18px; }
.login-return-action { margin-left:6px; color:#2563eb; font-weight:600; }
@media (orientation:landscape) and (max-height:500px) { .page { height:100vh; height:100dvh; overflow:hidden; }.auth-scroll { height:calc(100dvh - 56px); }.form-card { max-width:none; padding:8px 24px 14px; display:grid; grid-template-columns:repeat(2,minmax(0,1fr)); gap:6px 14px; }.input-item { margin:0; }.register-heading { grid-column:1 / -1; margin:0; }.input-label { margin-bottom:3px; font-size:11px; }.input-field { height:44px; min-height:44px; border-radius:12px; font-size:13px; }.code-btn { height:44px; min-height:44px; line-height:44px; }.password-strength { display:none; }.primary-btn { height:44px; min-height:44px; margin:0; border-radius:12px!important; font-size:14px; line-height:44px; align-self:end; }.form-error,.login-return { margin-top:0; } }
</style>
