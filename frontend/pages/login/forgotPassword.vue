<template>
  <view class="page-container">
    <NavBar title="找回密码" />
    <view class="reset-intro"><text class="reset-kicker">ACCOUNT RECOVERY</text><text class="reset-title">重置登录密码</text><text class="reset-desc">验证账户身份后设置新密码。</text><view class="reset-steps"><text class="active">1 验证账户</text><text>2 设置密码</text><text>3 完成</text></view></view>
    <view class="form-card">
      <text class="tip">使用绑定的邮箱接收6位验证码。</text>
      <view class="reset-fields">
        <view class="reset-field">
          <text class="field-label">邮箱</text>
          <input v-model="form.email" class="input" placeholder="请输入绑定的邮箱" type="email" />
        </view>
        <view class="reset-field code-row">
          <view class="code-control">
            <text class="field-label">验证码</text>
            <input v-model="form.code" class="input code-input" placeholder="请输入验证码" type="number" />
          </view>
          <button class="code-btn" :disabled="countdown > 0 || sending" @click="sendCode">
            {{ countdown > 0 ? `${countdown}s` : '获取验证码' }}
          </button>
        </view>
        <view class="reset-field password-field">
          <text class="field-label">新密码</text>
          <input v-model="form.new_password" class="input" placeholder="至少 6 位字符" :type="showPassword ? 'text' : 'password'" />
          <text class="visibility-action" @click="showPassword = !showPassword">{{ showPassword ? '隐藏' : '显示' }}</text>
        </view>
        <view class="reset-field password-field">
          <text class="field-label">确认密码</text>
          <input v-model="confirmPassword" class="input" placeholder="再次输入新密码" :type="showConfirm ? 'text' : 'password'" />
          <text class="visibility-action" @click="showConfirm = !showConfirm">{{ showConfirm ? '隐藏' : '显示' }}</text>
        </view>
      </view>
      <button class="primary-btn" :loading="loading" :disabled="loading" @click="submit">重置密码</button>
    </view>
  </view>
</template>

<script setup>
import { onUnmounted, reactive, ref } from 'vue'
import { sendResetCode, resetPassword } from '../../api/auth.js'
import NavBar from '../../components/NavBar/index.vue'

const form = reactive({ email: '', code: '', new_password: '' })
const confirmPassword = ref('')
const sending = ref(false)
const loading = ref(false)
const countdown = ref(0)
const showPassword = ref(false)
const showConfirm = ref(false)
let timer = null

async function sendCode() {
  if (!isValidEmail(form.email)) return uni.showToast({ title: '请输入有效邮箱', icon: 'none' })
  sending.value = true
  try {
    const response = await sendResetCode(form.email.trim().toLowerCase())
    if (response.data?.delivery_configured === false) {
      uni.showModal({ title: '暂时无法发送', content: '邮箱服务尚未配置，请联系管理员重置密码。', showCancel: false })
      return
    }
    countdown.value = 60
    timer = setInterval(() => {
      countdown.value--
      if (countdown.value <= 0) clearInterval(timer)
    }, 1000)
    uni.showToast({ title: '验证码已发送', icon: 'success' })
  } catch (error) {
    uni.showToast({ title: error?.message || '验证码发送失败', icon: 'none' })
  } finally {
    sending.value = false
  }
}

function isValidEmail(value) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(String(value || '').trim())
}

async function submit() {
  if (!isValidEmail(form.email) || !form.code.trim()) return uni.showToast({ title: '请填写有效邮箱和验证码', icon: 'none' })
  if (form.new_password.length < 6) return uni.showToast({ title: '新密码至少6位', icon: 'none' })
  if (form.new_password !== confirmPassword.value) return uni.showToast({ title: '两次密码不一致', icon: 'none' })
  loading.value = true
  try {
    await resetPassword({ ...form, email: form.email.trim().toLowerCase(), code: form.code.trim() })
    uni.showToast({ title: '密码已重置', icon: 'success' })
    setTimeout(() => uni.navigateBack(), 700)
  } catch (error) {
    uni.showToast({ title: error?.message || '密码重置失败', icon: 'none' })
  } finally {
    loading.value = false
  }
}

onUnmounted(() => timer && clearInterval(timer))
</script>

<style scoped>
.page-container { overflow:auto; background:#fff; }
.reset-intro { max-width:384px; margin:0 auto; padding:18px 16px 10px; box-sizing:border-box; }.reset-kicker,.reset-title,.reset-desc { display:block; }.reset-kicker { color:#2563eb; font-size:11px; font-weight:600; letter-spacing:.12em; line-height:16px; }.reset-title { margin-top:3px; color:#0f172a; font-size:20px; font-weight:600; line-height:28px; }.reset-desc { margin-top:2px; color:#64748b; font-size:12px; line-height:18px; }
.reset-steps { display:grid; margin-top:16px; padding:4px; grid-template-columns:repeat(3,minmax(0,1fr)); gap:4px; border:1px solid #dbeafe; border-radius:16px; background:#eff6ff; }.reset-steps text { display:flex; min-height:34px; padding:0 4px; align-items:center; justify-content:center; border-radius:12px; color:#64748b; font-size:10px; font-weight:600; text-align:center; }.reset-steps text.active { color:#2563eb; background:#fff; box-shadow:0 1px 3px rgba(15,23,42,.08); }
.form-card { width:calc(100% - 32px); max-width:352px; margin:6px auto calc(24px + env(safe-area-inset-bottom)); padding:24px; border:1px solid #f1f5f9; border-radius:28px; background:#fff; box-shadow:0 25px 50px -12px rgba(15,23,42,.10); box-sizing:border-box; }
.tip { display:block; margin-bottom:16px; color:#94a3b8; font-size:11px; line-height:17px; }
.reset-fields { border:0; }
.reset-field { position:relative; min-height:0; margin-bottom:14px; padding:0; border:0; box-sizing:border-box; }
.field-label { width:max-content; margin-bottom:6px; padding:0 1px 3px; display:flex; border-bottom:2px solid #2563eb; color:#0f172a; font-size:12px; font-weight:600; line-height:16px; }
.input { display:flex; width:100%; height:44px; min-height:44px; padding:0 14px; align-items:center; border:1px solid #e2e8f0; border-radius:16px; color:#1e293b; background:#fff; box-shadow:0 1px 2px rgba(15,23,42,.04); box-sizing:border-box; font-size:14px; line-height:20px; transition:border-color .15s ease,box-shadow .15s ease; }
.input:focus-within { border-color:#60a5fa; box-shadow:0 0 0 3px rgba(59,130,246,.12); }
.input :deep(.uni-input-input) { min-height:42px; line-height:42px; }
.password-field .input { width:100%; padding-right:58px; }
.visibility-action { position:absolute; right:12px; bottom:0; width:44px; height:44px; display:flex; align-items:center; justify-content:flex-end; color:#2563eb; font-size:11px; font-weight:600; }
.code-row { display:flex; gap:8px; align-items:flex-end; }
.code-control { flex:1; min-width:0; }
.code-input { width:100%; }
.code-btn { width:104px; height:44px; min-height:44px; margin:0; padding:0 8px; border:0; border-radius:12px; color:#475569; background:#f1f5f9; box-sizing:border-box; font-size:12px; font-weight:600; line-height:44px; }
.code-btn::after { border:0; }
.primary-btn { height:48px; min-height:48px; margin-top:4px; border-radius:16px!important; background:#2563eb!important; box-shadow:0 8px 20px rgba(37,99,235,.22)!important; font-size:15px; font-weight:600; line-height:48px; }
@media (orientation:landscape) and (max-height:500px) { .page-container { height:100vh; height:100dvh; overflow:hidden; }.reset-intro { max-width:none; padding:6px 24px; display:grid; grid-template-columns:auto auto 1fr; gap:8px; align-items:center; }.reset-title { margin:0; font-size:17px; }.reset-desc { margin:0; }.reset-steps { grid-column:1 / -1; margin:0; }.form-card { width:auto; max-width:none; height:228px; margin:4px 24px; padding:12px 16px; display:grid; grid-template-columns:1fr 1fr; gap:8px 14px; border-radius:24px; }.tip { grid-column:1 / -1; margin:0; }.reset-fields { grid-column:1 / -1; display:grid; grid-template-columns:1fr 1fr; gap:8px 14px; }.reset-field { margin:0; }.field-label { margin-bottom:3px; font-size:10px; }.primary-btn { grid-column:2; height:44px; min-height:44px; margin:0; border-radius:12px!important; font-size:14px; line-height:44px; } }
</style>
