<template>
  <view class="login-page">
    <view class="status-bar" :style="{ height: statusBarHeight + 'px' }" />
    <view class="login-shell">
      <view class="logo-section">
        <view class="brand-row" aria-label="LINKX">
          <image class="brand-logo" src="/static/images/linkx-logo.png" mode="widthFix" alt="LINKX" />
          <text class="brand-accessible">LINKX</text>
        </view>
        <text class="hero-kicker">LINKING THE WORLD</text>
        <text class="app-name">连接全球价值网络</text>
        <text class="app-desc">让每一次连接，更清晰、更即时、更可靠。</text>
      </view>

      <view class="form-section">
        <view class="form-heading">
          <text class="form-kicker">WELCOME BACK</text>
          <text class="form-title">登录你的账号</text>
          <text class="form-subtitle">欢迎回来，继续与好友分享此刻</text>
        </view>

        <view class="input-item">
          <text class="input-label">账号</text>
          <view class="input-control">
            <image class="input-icon" src="/static/icons/user.png" mode="aspectFit" aria-hidden="true" />
            <input v-model="form.account" class="input-field" placeholder="用户名 / 邮箱 / 手机号 / LINKX号" autocomplete="username" confirm-type="next" />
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
          <text class="register-copy">还没有 LINKX 账号？</text>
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
  background-color: #ebf3ff;
  background-image: linear-gradient(rgba(59,130,246,.12) 1px,transparent 1px),linear-gradient(90deg,rgba(59,130,246,.12) 1px,transparent 1px);
  background-size: 24px 24px;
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
  padding: 0 12px 20px;
  display: flex;
  flex-direction: column;
  align-items: center;
}
.brand-row { position: relative; width: 300rpx; margin-bottom: 14rpx; }
.brand-logo { width: 100%; height: auto; }
.brand-accessible { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
.hero-kicker { color: var(--im-primary); font-size: 17rpx; line-height: 1; letter-spacing: 4rpx; }
.app-name { margin-top: 15rpx; color: var(--im-ink); font-size: 34rpx; line-height: 1.2; font-weight: 600; letter-spacing: 0; }
.app-desc { margin-top: 9rpx; color: var(--im-muted); font-size: 22rpx; line-height: 1.55; letter-spacing: 0; text-align: center; }
.form-section {
  position: relative;
  padding: 24px;
  border: 1px solid rgba(255,255,255,.95);
  border-radius: 28px;
  background: #fff;
  box-shadow: 0 20px 25px -5px rgba(30,64,175,.05),0 8px 10px -6px rgba(30,64,175,.05);
}
.form-heading { margin-bottom: 20px; }
.form-kicker { display: block; color: var(--im-primary); font-size: 17rpx; line-height: 1; letter-spacing: 3rpx; }
.form-title { display: block; margin-top: 12rpx; color: var(--im-ink); font-size: 36rpx; font-weight: 600; letter-spacing: 0; }
.form-subtitle { display: block; margin-top: 8rpx; color: var(--im-muted); font-size: 22rpx; line-height: 1.5; }
.input-item { margin-bottom: 16px; border: 0; background: transparent; box-shadow: none; }
.label-row { min-height: 36rpx; display: flex; align-items: flex-start; justify-content: space-between; }
.input-label { width:max-content; margin:0 0 6px; padding:0 1px 3px; display:flex; border-bottom:2px solid #2563eb; color:#0f172a; font-size:14px; font-weight:600; line-height:18px; }
.forgot-link { min-height: 32px; margin: -8rpx -8rpx 0 0; padding: 8rpx; display: flex; align-items: flex-start; color: var(--im-primary); font-size: 21rpx; line-height: 1.2; }
.input-control { position:relative; height:52px; border:1px solid #e2e8f0; border-radius:16px; background:#fff; box-sizing:border-box; transition:border-color .15s ease,box-shadow .15s ease; }
.input-control:focus-within { border-color:#60a5fa; box-shadow:0 0 0 3px rgba(59,130,246,.12); }
.input-icon { position: absolute; z-index: 2; top: 50%; left: 17px; width: 19px; height: 19px; transform: translateY(-50%); opacity: .7; pointer-events: none; }
.input-field { width:100%; height:50px; min-height:50px; padding:0 18px 0 50px; border:0!important; border-radius:16px!important; background:transparent!important; box-shadow:none!important; box-sizing:border-box; font-size:14px; }
.primary-btn { height:52px; min-height:52px; margin-top:4px; border-radius:16px!important; background:#2563eb!important; font-size:16px; font-weight:600; line-height:52px; box-shadow:0 10px 24px rgba(37,99,235,.25); }
.register-row { min-height: 44px; margin-top: 18rpx; display: flex; align-items: center; justify-content: center; }
.register-copy { color: var(--im-muted); font-size: 22rpx; }
.link { min-height: 44px; padding: 0 10rpx; display: flex; align-items: center; color: var(--im-primary); font-size: 22rpx; font-weight: 600; }
@media (max-width: 600px) {
  .login-shell { width: auto; max-width: none; margin-right: 0; margin-left: 0; }
}
@media (max-width: 340px),(max-height: 650px) {
  .login-shell { margin-top: 0; padding-top: 18rpx; padding-bottom: 20rpx; }
  .logo-section { padding-bottom: 22rpx; }
  .brand-row { width: 246rpx; margin-bottom: 8rpx; }
  .app-name { margin-top: 9rpx; font-size: 29rpx; }
  .app-desc { display: none; }
  .form-section { padding: 18px; }
  .form-heading { margin-bottom: 18rpx; }
  .form-title { font-size: 31rpx; }
  .form-subtitle { display: none; }
  .input-item { margin-bottom: 13rpx; }
  .input-control,.input-field { height: 46px; min-height: 46px; }
  .primary-btn { height: 46px; min-height: 46px; line-height: 46px; }
  .register-row { margin-top: 6rpx; }
}
@media (orientation: landscape) and (max-height: 500px) {
  .login-page { display: block; padding: 12px; }
  .status-bar { display: none; }
  .login-shell { width: min(100%, 920px); min-height: calc(100vh - 24px); min-height: calc(100dvh - 24px); padding: 0; display: grid; grid-template-columns: minmax(250px,.8fr) minmax(390px,1.2fr); align-items: center; gap: 24px; }
  .logo-section { min-height: calc(100vh - 24px); min-height: calc(100dvh - 24px); padding: 20px; }
  .brand-row { width: min(250px,72%); margin-bottom: 8px; }
  .hero-kicker { font-size: 10px; letter-spacing: 3px; }
  .app-name { margin-top: 7px; font-size: 24px; }
  .app-desc { display: block; margin-top: 5px; font-size: 12px; }
  .form-section { max-height: calc(100vh - 24px); max-height: calc(100dvh - 24px); margin: 0; padding: 14px 20px 6px; overflow: hidden; border-radius: 24px; }
  .form-heading { margin-bottom: 5px; }
  .form-kicker { font-size: 10px; }
  .form-title { margin-top: 3px; font-size: 21px; }
  .form-subtitle { display: none; }
  .input-item { margin-bottom: 4px; }
  .input-label { margin-bottom: 2px; font-size: 12px; }
  .input-control,.input-field { height: 44px; min-height: 44px; font-size: 14px; }
  .primary-btn { height: 44px; min-height: 44px; line-height: 44px; margin-top: 3px; font-size: 15px; }
  .register-row { min-height: 34px; margin-top: 0; }
  .register-copy,.link,.forgot-link { font-size: 12px; }
}
</style>
