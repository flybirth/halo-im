<template>
  <view class="login-page">
    <view class="status-bar" :style="{ height: statusBarHeight + 'px' }" />
    <view class="login-shell">
      <view class="logo-section">
        <view class="brand-row" aria-label="Halo">
          <image class="brand-logo" src="/static/images/halo-mark.png" mode="aspectFit" alt="Halo" />
          <text class="brand-accessible">Halo</text>
        </view>
        <text class="brand-name">Halo</text>
        <text class="app-name">随时连接，沟通更自然</text>
      </view>

      <view class="form-section">
        <view class="form-heading">
          <text class="form-title">登录</text>
          <text class="form-subtitle">使用账号和密码登录</text>
        </view>

        <view class="input-item">
          <text class="input-label">账号</text>
          <view class="input-control">
            <image class="input-icon" src="/static/icons/user.png" mode="aspectFit" aria-hidden="true" />
            <input v-model="form.account" class="input-field" placeholder="用户名 / 邮箱 / 手机号 / Halo号" autocomplete="username" confirm-type="next" />
          </view>
        </view>
        <view class="input-item">
          <view class="label-row">
            <text class="input-label">密码</text>
            <text class="forgot-link" @click="goForgotPassword">忘记密码？</text>
          </view>
          <view class="input-control">
            <image class="input-icon" src="/static/icons/lock.png" mode="aspectFit" aria-hidden="true" />
            <input v-model="form.password" class="input-field" type="password" placeholder="请输入密码" autocomplete="current-password" confirm-type="done" @confirm="handleLogin" />
          </view>
        </view>

        <button class="primary-btn" :loading="loginDisabled" :disabled="loginDisabled" @click="handleLogin">登录</button>
        <view class="register-row">
          <text class="register-copy">还没有 Halo 账号？</text>
          <text class="link" @click="goRegister">立即注册</text>
        </view>
      </view>
    </view>
  </view>
</template>

<script setup>
import { computed, reactive, ref } from 'vue'
import { login } from '../../api/auth.js'
import { getClientDeviceID } from '../../utils/storage.js'
import { getOpenIMPlatformID } from '../../utils/platform.js'
import { authInProgress, startAuthFlow } from '../../composables/useAuthFlow.js'
import { completeAppAuthentication } from '../../services/app-authentication.js'

const statusBarHeight = uni.getSystemInfoSync().statusBarHeight || 0
const loading = ref(false)
const loginDisabled = computed(() => loading.value || authInProgress.value)
const form = reactive({ account: '', password: '' })

async function handleLogin() {
  if (loginDisabled.value) return
  if (!form.account.trim()) return uni.showToast({ title: '请输入账号', icon: 'none' })
  if (!form.password) return uni.showToast({ title: '请输入密码', icon: 'none' })

  const auth = startAuthFlow('manual', async () => {
    loading.value = true
    try {
      const response = await login({
        account: form.account.trim(),
        password: form.password,
        platform_id: getOpenIMPlatformID(),
        device_id: getClientDeviceID(),
      })
      const data = response.data
      await completeAppAuthentication(data)
    } catch (e) {
      uni.showToast({ title: e?.message || '登录失败，请稍后重试', icon: 'none' })
    } finally {
      loading.value = false
    }
  })
  if (!auth.started) return
  await auth.promise
}

function goRegister() {
  uni.navigateTo({ url: '/pages/login/register' })
}

function goForgotPassword() {
  uni.navigateTo({ url: '/pages/login/forgotPassword' })
}
</script>

<style scoped>
.login-page {
  position: relative;
  min-height: 100vh;
  min-height: 100dvh;
  display: flex;
  flex-direction: column;
  padding-bottom: env(safe-area-inset-bottom);
  overflow-x: hidden;
  overflow-y: auto;
  background-color: #ffffff;
  background-image: none;
}
.status-bar { flex: 0 0 auto; }
.login-shell {
  width: 100%;
  max-width: 384px;
  margin: auto;
  padding: 24px 16px;
  box-sizing: border-box;
}
.logo-section {
  position: relative;
  padding: 0 12px 28px;
  display: flex;
  flex-direction: column;
  align-items: center;
}
.brand-row { position: relative; width: 72px; height: 72px; }
.brand-logo { width: 72px; height: 72px; border-radius: 18px; }
.brand-accessible { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
.brand-name { margin-top: 14px; color: #1A1A1A; font-size: 28px; font-weight: 600; letter-spacing: -0.04em; line-height: 1; }
.app-name { margin-top: 8px; color: #8A8A8A; font-size: 14px; line-height: 1.4; font-weight: 400; text-align: center; }
.form-section {
  position: relative;
  padding: 8px 8px 0;
  border: 0;
  border-radius: 0;
  background: #fff;
  box-shadow: none;
}
.form-heading { margin-bottom: 22px; }
.form-title { display: block; color: #1A1A1A; font-size: 22px; font-weight: 600; line-height: 1.25; }
.form-subtitle { display: block; margin-top: 6px; color: #8A8A8A; font-size: 14px; line-height: 1.45; }
.input-item { margin-bottom: 14px; border: 0; background: transparent; box-shadow: none; }
.label-row { min-height: 36rpx; display: flex; align-items: flex-start; justify-content: space-between; }
.input-label { width:max-content; margin:0 0 8px; padding:0; display:flex; border:0; color:#1A1A1A; font-size:14px; font-weight:500; line-height:18px; }
.forgot-link { min-height: 32px; margin: -8rpx -8rpx 0 0; padding: 8rpx; display: flex; align-items: flex-start; color: #0090FC; font-size: 13px; line-height: 1.2; }
.input-control { position:relative; height:48px; border:0; border-radius:10px; background:#F3F8FC; box-sizing:border-box; transition:background-color .12s ease, box-shadow .12s ease; }
.input-control:focus-within { background:#fff; box-shadow:0 0 0 1.5px #0090FC; }
.input-icon { position: absolute; z-index: 2; top: 50%; left: 14px; width: 18px; height: 18px; transform: translateY(-50%); opacity: .55; pointer-events: none; }
.input-field { width:100%; height:48px; min-height:48px; padding:0 16px 0 44px; border:0!important; border-radius:10px!important; background:transparent!important; box-shadow:none!important; box-sizing:border-box; font-size:16px; }
.primary-btn { height:48px; min-height:48px; margin-top:8px; border-radius:10px!important; background:#0090FC!important; font-size:16px; font-weight:600; line-height:48px; box-shadow:none; }
.primary-btn:active { background:#0078D4!important; }
.register-row { min-height: 44px; margin-top: 18px; display: flex; align-items: center; justify-content: center; }
.register-copy { color: var(--im-muted); font-size: 14px; }
.link { min-height: 44px; padding: 0 10px; display: flex; align-items: center; color: var(--im-primary); font-size: 14px; font-weight: 600; }
@media (max-width: 600px) {
  .login-shell { width: auto; max-width: none; margin-right: 0; margin-left: 0; }
}
@media (max-width: 340px),(max-height: 650px) {
  .login-shell { margin-top: 0; padding-top: 18px; padding-bottom: 20px; }
  .logo-section { padding-bottom: 18px; }
  .brand-row { width: 64px; height: 64px; }
  .brand-logo { width: 64px; height: 64px; }
  .brand-name { margin-top: 10px; font-size: 24px; }
  .app-name { margin-top: 6px; font-size: 13px; }
  .form-section { padding: 4px 0 0; }
  .form-heading { margin-bottom: 14px; }
  .form-title { font-size: 20px; }
  .input-item { margin-bottom: 13px; }
  .input-control,.input-field { height: 46px; min-height: 46px; }
  .primary-btn { height: 46px; min-height: 46px; line-height: 46px; }
  .register-row { margin-top: 6px; }
}
@media (orientation: landscape) and (max-height: 500px) {
  .login-page { display: block; padding: 12px; }
  .status-bar { display: none; }
  .login-shell { width: min(100%, 920px); min-height: calc(100vh - 24px); min-height: calc(100dvh - 24px); padding: 0; display: grid; grid-template-columns: minmax(250px,.8fr) minmax(390px,1.2fr); align-items: center; gap: 24px; }
  .logo-section { min-height: calc(100vh - 24px); min-height: calc(100dvh - 24px); padding: 20px; }
  .brand-row { width: 72px; height: 72px; }
  .app-name { margin-top: 6px; font-size: 14px; }
  .form-section { max-height: calc(100vh - 24px); max-height: calc(100dvh - 24px); margin: 0; padding: 14px 20px 6px; overflow: hidden; border-radius: 24px; }
  .form-heading { margin-bottom: 5px; }
  .form-title { margin-top: 0; font-size: 22px; }
  .input-item { margin-bottom: 4px; }
  .input-label { margin-bottom: 2px; font-size: 12px; }
  .input-control,.input-field { height: 44px; min-height: 44px; font-size: 14px; }
  .primary-btn { height: 44px; min-height: 44px; line-height: 44px; margin-top: 3px; font-size: 15px; }
  .register-row { min-height: 34px; margin-top: 0; }
  .register-copy,.link,.forgot-link { font-size: 12px; }
}
</style>
