<template>
  <main class="pc-login">
    <section class="pc-login-brand">
      <img class="brand" src="/static/images/linkx-logo.png" alt="LINKX" />
      <div><h1>让沟通<br />自然发生。</h1><p>消息、会议与直播，<br />在一个熟悉的空间里连接。</p></div>
      <span class="brand-caption">LINKING THE WORLD</span>
    </section>
    <section class="pc-login-form">
      <form novalidate :aria-busy="locked" @submit.prevent="submit">
        <button v-if="mode !== 'login'" type="button" class="text-button back-login" :disabled="locked" @click="changeMode('login')">← 返回登录</button>
        <h2 tabindex="-1" ref="heading">{{ titles[mode] }}</h2><p class="intro">{{ intros[mode] }}</p>
        <template v-if="mode === 'login'">
          <label for="pc-account">账号</label>
          <input id="pc-account" v-model="form.account" name="username" autocomplete="username" placeholder="用户名 / 邮箱 / 手机号 / LINKX号" :disabled="locked" />
        </template>
        <template v-else>
          <template v-if="mode === 'register'"><label for="pc-username">用户名</label><input id="pc-username" v-model="form.username" name="username" autocomplete="username" placeholder="设置你的用户名" :disabled="locked" /></template>
          <label for="pc-email">邮箱</label><input id="pc-email" v-model="form.email" name="email" type="email" autocomplete="email" :placeholder="mode === 'recover' ? '请输入账号绑定的邮箱' : '请输入邮箱地址'" :disabled="locked" />
          <label for="pc-code">邮箱验证码</label><div class="pc-code-row"><input id="pc-code" v-model="form.code" name="email-code" inputmode="numeric" autocomplete="one-time-code" maxlength="6" placeholder="6 位验证码" :disabled="locked" /><button type="button" :disabled="locked || countdown > 0" @click="sendCode">{{ sendingCode ? '正在发送…' : countdown ? `${countdown} 秒后重试` : '获取验证码' }}</button></div>
          <template v-if="mode === 'register'"><label for="pc-invitation">邀请码 <span class="optional">（可选）</span></label><input id="pc-invitation" v-model="form.invitationCode" name="invitation-code" autocomplete="off" placeholder="邀请人提供的邀请码" :disabled="locked" /></template>
        </template>
        <div class="password-label"><label for="pc-password">{{ mode === 'recover' ? '新密码' : '密码' }}</label><button v-if="mode === 'login'" type="button" class="text-button" :disabled="locked" @click="changeMode('recover')">忘记密码？</button></div>
        <input id="pc-password" v-model="form.password" name="password" type="password" :autocomplete="mode === 'login' ? 'current-password' : 'new-password'" :placeholder="mode === 'login' ? '请输入密码' : '至少 6 位字符'" :disabled="locked" />
        <template v-if="mode !== 'login'"><label for="pc-confirm-password">确认密码</label><input id="pc-confirm-password" v-model="form.confirmPassword" name="confirm-password" type="password" autocomplete="new-password" placeholder="再次输入密码" :disabled="locked" /></template>
        <p v-if="error" class="pc-error" role="alert">{{ error }}</p>
        <p v-if="feedback" class="pc-auth-feedback" role="status">{{ feedback }}</p>
        <button class="pc-primary pc-login-submit" type="submit" :disabled="locked">{{ busy ? '正在处理…' : restoring ? '正在恢复登录…' : actions[mode] }}</button>
        <p v-if="mode === 'login'" class="register">还没有账号？ <button type="button" class="text-button" :disabled="locked" @click="changeMode('register')">立即注册</button></p>
      </form>
    </section>
  </main>
</template>

<script setup>
import { computed, nextTick, onMounted, onUnmounted, reactive, ref } from 'vue'
import { post } from '@/api/request.js'
import { getClientDeviceID, getIMUserID, getAuthSessionID } from '@/utils/storage.js'
import { getOpenIMPlatformID } from '@/utils/platform.js'
import { authInProgress, startAuthFlow } from '@/composables/useAuthFlow.js'
import { completeAppAuthentication } from '@/services/app-authentication.js'
import { createDesktopAuth, desktopAccountError } from '../services/desktopAuth.js'
const props = defineProps({ restoring: Boolean })
const emit = defineEmits(['authenticated', 'navigate'])
const form = reactive({ account: '', username: '', email: '', code: '', invitationCode: '', password: '', confirmPassword: '' })
const mode = ref('login'), error = ref(''), feedback = ref(''), busy = ref(false), sendingCode = ref(false), heading = ref(null), tick = ref(Date.now())
const titles = { login: '欢迎回来', register: '创建账号', recover: '找回密码' }
const intros = { login: '登录你的 linkx 账号', register: '通过邮箱验证，开启新的连接。', recover: '验证绑定的邮箱后，设置新的登录密码。' }
const actions = { login: '登录', register: '注册并登录', recover: '重置密码' }
const locked = computed(() => busy.value || sendingCode.value || props.restoring)
let disposed = false, epoch = 0, timer
const originalOwner = getIMUserID(), originalSession = getAuthSessionID()
const current = () => !disposed && getIMUserID() === originalOwner && getAuthSessionID() === originalSession
const accountActions = createDesktopAuth({ post, current, scope: () => epoch })
const countdown = computed(() => { void tick.value; return accountActions.remaining(mode.value, form.email) })
function clearSecrets() { form.password = ''; form.confirmPassword = ''; form.code = '' }
async function changeMode(value) {
  if (locked.value || !titles[value]) return
  epoch++; mode.value = value; error.value = ''; feedback.value = ''; clearSecrets()
  await nextTick(); heading.value?.focus()
}
async function sendCode() {
  if (locked.value || authInProgress.value || countdown.value > 0) return
  sendingCode.value = true; error.value = ''; feedback.value = ''
  try {
    const result = await accountActions.sendCode(mode.value, form.email)
    if (current()) { feedback.value = result.message; tick.value = Date.now() }
  } catch (failure) { if (current()) error.value = desktopAccountError(failure, '验证码暂时无法发送，请稍后重试') }
  finally { if (!disposed) sendingCode.value = false }
}
onMounted(() => {
  timer = setInterval(() => { tick.value = Date.now() }, 1000)
  try {
    const signedOut = sessionStorage.getItem('linkx.desktop.signed-out')
    sessionStorage.removeItem('linkx.desktop.signed-out')
    if (signedOut === 'local-only') feedback.value = '已退出此浏览器。网络未能确认服务器会话注销；如担心账号安全，请在其他已登录设备检查账号状态。'
    else if (signedOut === 'confirmed') feedback.value = '已安全退出登录'
  } catch {}
})
onUnmounted(() => { disposed = true; epoch++; clearInterval(timer); clearSecrets() })
async function submit() {
  if (locked.value || authInProgress.value) return
  const submittedMode = mode.value, snapshot = { ...form }
  const task = async () => {
    busy.value = true; error.value = ''
    try {
      const data = await accountActions.submit(submittedMode, snapshot, { platformID: getOpenIMPlatformID(), deviceID: getClientDeviceID() })
      if (!current()) return
      if (submittedMode === 'recover') {
        clearSecrets(); form.account = data.email; mode.value = 'login'; epoch++
        feedback.value = '密码已重置，请使用新密码登录。'
        await nextTick(); heading.value?.focus()
      } else {
        await completeAppAuthentication(data, {
          isCurrentAttempt: ({ authenticated = false } = {}) => !disposed && (authenticated || current()),
          openHome: async () => { if (!disposed) emit('authenticated') },
        })
        clearSecrets()
      }
    } catch (failure) { if (current()) error.value = desktopAccountError(failure, submittedMode === 'register' ? '注册尚未完成；若已提交过，请先尝试登录' : submittedMode === 'recover' ? '密码重置未完成，请检查验证码后重试' : '登录未完成，请检查账号、密码及网络后重试') }
    finally { snapshot.password = ''; snapshot.confirmPassword = ''; snapshot.code = ''; if (!disposed) busy.value = false }
  }
  if (submittedMode === 'recover') await task()
  else await startAuthFlow(`desktop-${submittedMode}`, task).promise
}
</script>

<style scoped>
.pc-login { display: grid; grid-template-columns: minmax(340px, 1fr) minmax(420px, 1fr); min-height: 100vh; min-height: 100dvh; }
.pc-login-brand { background: #f1f5fc; padding: 52px clamp(32px, 6vw, 100px); display: flex; flex-direction: column; align-items: flex-start; justify-content: space-between; gap: 54px; border-right: 1px solid var(--pc-line); }
.brand { width: 164px; height: auto; object-fit: contain; }
.pc-login-brand h1 { font-size: clamp(36px, 4vw, 60px); line-height: 1.35; letter-spacing: -1px; }
.pc-login-brand p { color: var(--pc-muted); font-size: 17px; margin-top: 24px; line-height: 1.9; }
.brand-caption { font-family: var(--linkx-font-display); letter-spacing: 3px; font-size: 12px; color: var(--pc-muted); }
.pc-login-form { display: flex; align-items: center; justify-content: center; padding: 48px 32px; }
form { width: 100%; max-width: 380px; }
h2 { font-size: 28px; margin: 0; font-weight: 600; }
.intro { color: var(--pc-muted); margin: 8px 0 34px; }
label { display: block; margin: 12px 0 9px; font-weight: 500; }
input { display: block; width: 100%; height: 48px; }
.password-label { margin-top: 16px; display: flex; align-items: center; justify-content: space-between; }
.pc-login button.text-button { border: 0; padding: 4px 0; background: transparent; color: var(--pc-blue); min-height: 32px; }
.pc-login .pc-login-submit { width: 100%; min-height: 48px; margin-top: 26px; }
.register { color: var(--pc-muted); text-align: center; padding-top: 18px; }
.pc-login .back-login { margin-bottom: 20px; }.optional { color: var(--pc-muted); font-weight: 400; }
.pc-code-row { display: flex; gap: 10px; }.pc-code-row input { min-width: 0; flex: 1; }.pc-code-row button { flex: 0 0 116px; padding: 8px; font-size: 13px; }
.pc-auth-feedback { color: #236542; background: #eff8f2; padding: 10px 12px; border-radius: 7px; margin-top: 16px; line-height: 1.6; font-size: 13px; }
@media (max-width: 780px) { .pc-login { grid-template-columns: 1fr; } .pc-login-brand { padding: 28px; border: 0; gap: 28px; } .pc-login-brand h1,.pc-login-brand p,.brand-caption { display: none; } .pc-login-form { padding: 20px 28px 50px; align-items: flex-start; } }
</style>
