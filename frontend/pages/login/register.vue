<template>
  <view class="page register-page">
    <NavBar title="注册账号" />
    <scroll-view class="auth-scroll" scroll-y>
      <view class="form-card">
      <view class="register-heading">填写账号、昵称和 6 位邀请码</view>
      <view class="input-item">
        <text class="input-label">账号</text>
        <input class="input-field" placeholder="请输入账号" @input="updateFormField('username', $event)" @blur="updateFormField('username', $event)" />
      </view>
      <view class="input-item">
        <text class="input-label">昵称</text>
        <input class="input-field" placeholder="请输入昵称，可重复" @input="updateFormField('nickname', $event)" @blur="updateFormField('nickname', $event)" />
      </view>
      <view class="input-item">
        <text class="input-label">邀请码</text>
        <input
          :value="invitationCodePreset"
          class="input-field"
          placeholder="请输入6位数字邀请码"
          type="number"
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
import { registerByEmail } from '../../api/auth.js'
import { getClientDeviceID } from '../../utils/storage.js'
import { getOpenIMPlatformID } from '../../utils/platform.js'
import NavBar from '../../components/NavBar/index.vue'
import { completeAppAuthentication } from '../../services/app-authentication.js'

const loading = ref(false)
const submitError = ref('')
let submitTriggerLocked = false
const invitationCodePreset = ref('')
const form = reactive({ username: '', nickname: '', invitation_code: '', password: '', confirmPassword: '' })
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

async function handleRegister() {
  if (loading.value) return
  submitError.value = ''
  const failValidation = (message) => {
    submitError.value = message
    uni.showToast({ title: message, icon: 'none' })
  }
  if (!form.username.trim()) return failValidation('请输入账号')
  if (!form.nickname.trim()) return failValidation('请填写昵称')
  if (!/^\d{6}$/.test(form.invitation_code.trim())) return failValidation('请输入6位邀请码')
  if (form.password.length < 6) return failValidation('密码至少6位')
  if (form.password !== form.confirmPassword) return failValidation('两次密码不一致')

  loading.value = true
  try {
    const payload = {
      username: form.username.trim(),
      nickname: form.nickname.trim(),
      password: form.password,
      platform_id: getOpenIMPlatformID(),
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
})
</script>

<style scoped>
.page { min-height:100vh; background:#fff; }
.auth-scroll { height:calc(100vh - 56px - env(safe-area-inset-top)); box-sizing:border-box; }
.form-card { width:100%; max-width:384px; margin:0 auto; padding:16px 16px calc(24px + env(safe-area-inset-bottom)); border:0!important; border-radius:0!important; background:#fff!important; box-shadow:none!important; box-sizing:border-box; }
.register-heading { margin:0 0 18px; color:#64748b; font-size:12px; line-height:18px; }
.input-item { width:100%; margin-bottom:16px; border:0; background:transparent; box-shadow:none; }
.label-row { min-height: 24px; display: flex; align-items: center; justify-content: space-between; }
.code-link { color:#0090FC; font-size:13px; font-weight:500; line-height:18px; }
.code-link.disabled { color:#8A8A8A; }
.input-label { width:max-content; margin:0 0 8px; padding:0; display:block; border:0; color:#1A1A1A; font-size:14px; font-weight:500; line-height:18px; }
.input-field { display:flex; width:100%; height:48px; min-height:48px; padding:0 14px; align-items:center; border:0!important; border-radius:8px; color:#1A1A1A; background:#F3F8FC!important; box-shadow:none; box-sizing:border-box; font-size:16px; line-height:20px; }
.input-field:focus-within { background:#fff!important; box-shadow:0 0 0 1.5px #0090FC; }
:deep(.input-field .uni-input-input) { height:44px; min-height:44px; line-height:44px; }
.password-strength { margin:-8px 0 14px; display:flex; align-items:center; justify-content:space-between; color:#94a3b8; font-size:11px; }.password-strength > view { flex:1; display:flex; gap:5px; margin-right:12px; }.password-strength > view text { flex:1; height:4px; border-radius:999px; background:#e2e8f0; }.password-strength > view text.active { background:#0090FC; }
.primary-btn { width:100%; height:48px; min-height:48px; margin:8px 0 0; border-radius:8px!important; background:#0090FC!important; box-shadow:none!important; font-size:16px; font-weight:600; line-height:48px; }
.form-error { margin-top:10px; padding:10px 12px; display:block; border:1px solid #fecdd3; border-radius:12px; color:#be123c; background:#fff1f2; font-size:12px; line-height:18px; text-align:left; }
.login-return { display:flex; margin-top:18px; align-items:center; justify-content:center; color:#64748b; font-size:12px; line-height:18px; }
.login-return-action { margin-left:6px; color:#0090FC; font-weight:600; }
@media (orientation:landscape) and (max-height:500px) { .page { height:100vh; height:100dvh; overflow:hidden; }.auth-scroll { height:calc(100dvh - 56px); }.form-card { max-width:none; padding:8px 24px 14px; display:grid; grid-template-columns:repeat(2,minmax(0,1fr)); gap:6px 14px; }.input-item { margin:0; }.register-heading { grid-column:1 / -1; margin:0; }.input-label { margin-bottom:3px; font-size:11px; }.input-field { height:44px; min-height:44px; border-radius:12px; font-size:13px; }.code-btn { height:44px; min-height:44px; line-height:44px; }.password-strength { display:none; }.primary-btn { height:44px; min-height:44px; margin:0; border-radius:12px!important; font-size:14px; line-height:44px; align-self:end; }.form-error,.login-return { margin-top:0; } }
</style>
