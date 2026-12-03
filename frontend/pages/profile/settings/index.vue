<template>
  <view class="page-container reference-subpage">
    <NavBar title="设置" />
    <scroll-view class="settings-scroll" scroll-y>
      <view class="settings-content">
        <view class="settings-group">
          <text class="settings-group-title">账户与隐私</text>
          <view class="settings-card">
            <view class="setting-row" @click="showChangePassword = true">
              <view class="setting-icon"><image src="/static/icons/reference-lock-blue.png" mode="aspectFit" /></view>
              <view class="setting-copy"><text class="setting-name">登录密码</text><text class="setting-note">定期更换密码，保护账户安全</text></view>
              <text class="setting-action">修改</text>
            </view>
            <view class="setting-row" @click="goPrivacy">
              <view class="setting-icon"><image src="/static/icons/reference-shield-blue.png" mode="aspectFit" /></view>
              <view class="setting-copy"><text class="setting-name">隐私管理</text><text class="setting-note">在线状态与个人信息范围</text></view>
              <image class="setting-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
          </view>
        </view>

        <!-- #ifdef APP-PLUS -->
        <view v-if="androidBackgroundSupported" class="settings-group">
          <text class="settings-group-title">消息后台运行</text>
          <view class="settings-card">
            <view class="setting-row">
              <view class="setting-icon"><image src="/static/icons/reference-shield-blue.png" mode="aspectFit" /></view>
              <view class="setting-copy"><text class="setting-name">后台消息服务</text><text class="setting-note">{{ androidConnectionText }}</text></view>
              <text v-if="keepAliveStatus.enabled" class="setting-action" @click.stop="reconnectAndroidConnection">重连</text>
              <switch color="#2563eb" :checked="keepAliveStatus.enabled" @change="toggleKeepAlive" />
            </view>
            <view class="setting-row" @click="goAndroidAutoStartSettings">
              <view class="setting-icon"><image src="/static/icons/reference-lock-blue.png" mode="aspectFit" /></view>
              <view class="setting-copy"><text class="setting-name">自启动管理</text><text class="setting-note">允许 LINKX 自启动、关联启动和后台运行</text></view>
              <image class="setting-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
            <view class="setting-row" @click="goAndroidBatterySettings">
              <view class="setting-icon"><image src="/static/icons/reference-shield-blue.png" mode="aspectFit" /></view>
              <view class="setting-copy"><text class="setting-name">电池优化</text><text class="setting-note">{{ keepAliveStatus.batteryOptimized ? '建议设为不允许优化' : '已允许后台持续运行' }}</text></view>
              <image class="setting-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
            <view class="setting-row">
              <view class="setting-icon"><image src="/static/icons/reference-shield-blue.png" mode="aspectFit" /></view>
              <view class="setting-copy"><text class="setting-name">通知运行诊断</text><text class="setting-note">{{ androidNotificationDiagnosticText }}</text></view>
            </view>
            <view class="setting-row" @click="goAndroidMessageNotificationSettings">
              <view class="setting-icon"><image src="/static/icons/reference-shield-blue.png" mode="aspectFit" /></view>
              <view class="setting-copy"><text class="setting-name">消息通知设置</text><text class="setting-note">设置聊天消息的悬浮、锁屏、声音和振动提醒</text></view>
              <image class="setting-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
            <view class="setting-row" @click="goAndroidCallNotificationSettings">
              <view class="setting-icon"><image src="/static/icons/reference-phone-call-blue.png" mode="aspectFit" /></view>
              <view class="setting-copy"><text class="setting-name">来电通知设置</text><text class="setting-note">设置语音和视频来电的悬浮、锁屏及全屏提醒</text></view>
              <image class="setting-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
          </view>
        </view>
        <!-- #endif -->

        <view class="settings-group">
          <text class="settings-group-title">存储管理</text>
          <view class="settings-card">
            <!-- #ifdef APP-PLUS -->
            <view class="setting-row" @click="confirmClearAttachmentCache">
              <view class="setting-icon"><image src="/static/icons/reference-trash-2.png" mode="aspectFit" /></view>
              <view class="setting-copy"><text class="setting-name">聊天附件缓存</text><text class="setting-note">{{ attachmentCacheText }}</text></view>
              <text class="setting-action">清理</text>
            </view>
            <!-- #endif -->
            <view class="setting-row danger-row" @click="clearCache">
              <view class="setting-icon danger"><image src="/static/icons/reference-trash-red.png" mode="aspectFit" /></view>
              <view class="setting-copy"><text class="setting-name">清除本地数据</text><text class="setting-note">退出登录并清理这台设备的缓存</text></view>
              <image class="setting-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
          </view>
        </view>

        <view class="settings-group account-actions-group">
          <text class="settings-group-title">账号操作</text>
          <button class="logout-button" @click="handleLogout">退出当前账号</button>
        </view>

        <view class="app-version-block" @click="handleVersionTap">
          <text class="app-version">版本 {{ appVersionName }}</text>
          <text v-if="showApiOrigin" class="app-api-origin" selectable>{{ apiOriginText }}</text>
        </view>
      </view>
    </scroll-view>

    <view v-if="showChangePassword" class="password-mask" @click.self="showChangePassword = false">
      <view class="password-dialog" role="dialog" aria-modal="true" aria-label="修改密码">
        <view class="password-heading">
          <view><text class="password-title">修改密码</text><text class="password-desc">修改后请使用新密码重新登录</text></view>
          <button class="password-close" aria-label="关闭" @click="showChangePassword = false"><image src="/static/icons/reference-x-grey.png" mode="aspectFit" /></button>
        </view>
        <view class="password-fields">
          <view class="password-field"><text class="password-label">当前密码</text><input v-model="oldPassword" class="password-input" type="password" placeholder="请输入当前密码" /></view>
          <view class="password-field"><text class="password-label">新密码</text><input v-model="newPassword" class="password-input" type="password" placeholder="至少 6 位字符" /></view>
        </view>
        <view class="password-actions">
          <button class="password-button is-cancel" :disabled="changingPassword" @click="showChangePassword = false">取消</button>
          <button class="password-button is-confirm" :loading="changingPassword" :disabled="changingPassword || !oldPassword || newPassword.length < 6" @click="doChangePassword">{{ changingPassword ? '提交中' : '确认修改' }}</button>
        </view>
      </view>
    </view>
  </view>
</template>

<script setup>
import { computed, ref } from 'vue'
import { onShow } from '@dcloudio/uni-app'
import { getBundledAppVersionName, getInstalledAppVersion } from '../../../utils/appVersion.js'
import config from '../../../config/index.js'
import { changePassword } from '../../../api/user.js'
import { logout as logoutBusiness } from '../../../api/auth.js'
import { logoutSDK } from '../../../composables/useIMSDK.js'
import { unbindAndroidPushClient, unbindVoIPPushClient } from '../../../services/push.js'
import { clearClientStorage } from '../../../utils/storage.js'
import { clearAttachmentCache, getAttachmentCacheStats } from '../../../utils/attachmentCache.js'
import { useUserStore } from '../../../store/user.js'
import { useConversationStore } from '../../../store/conversation.js'
import { useContactStore } from '../../../store/contact.js'
import { useMessageStore } from '../../../store/message.js'
// #ifdef H5
import { DESKTOP_ENTRY, wantsDesktopClient } from '../../../desktop/navigation.js'
// #endif
import NavBar from '../../../components/NavBar/index.vue'
import {
  getAndroidKeepAliveStatus,
  isAndroidAppRuntime,
  openAndroidAutoStartSettings,
  openAndroidBatterySettings,
  openAndroidCallNotificationSettings,
  openAndroidMessageNotificationSettings,
  reconnectAndroidPush,
  setAndroidKeepAliveEnabled,
  stopAndroidKeepAlive,
} from '../../../services/android-keepalive.js'

const showChangePassword = ref(false)
const oldPassword = ref('')
const newPassword = ref('')
const changingPassword = ref(false)
const VERSION_TAP_COUNT = 5
const VERSION_TAP_WINDOW_MS = 1500
const appVersionName = ref(getBundledAppVersionName())
const showApiOrigin = ref(false)
const apiOriginText = ref('')
let versionTapCount = 0
let lastVersionTapAt = 0
const attachmentCacheText = ref('正在计算占用空间')
const androidBackgroundSupported = isAndroidAppRuntime()
const keepAliveStatus = ref(getAndroidKeepAliveStatus())
const connectionStateLabels = {
  connected: '已连接，消息和来电通道正常',
  connecting: '正在连接消息和来电通道',
  authenticating: '正在验证消息和来电通道',
  reconnecting: '连接异常，正在自动重连',
  unauthorized: '连接凭证已失效，重新打开应用后将自动刷新',
  disconnected: '连接已断开，请点击重连',
  disabled: '已关闭，退到后台后可能收不到消息',
  unavailable: '当前设备不支持后台消息服务',
}
const androidConnectionText = computed(() => connectionStateLabels[keepAliveStatus.value.connectionState] || '连接状态未知，请点击重连')
const androidNotificationDiagnosticText = computed(() => {
  const diagnostics = keepAliveStatus.value.diagnostics || {}
  const notifications = diagnostics.notifications_enabled === false ? '系统通知已关闭' : '系统通知已开启'
  const importance = Number(diagnostics.message_channel_importance || 0)
  const channel = importance >= 4 ? '消息横幅级别正常' : `消息横幅级别异常（${importance}）`
  const results = {
    notification_posted: '最近事件已发布系统通知',
    foreground_suppressed: '最近事件被判定为前台消息',
    duplicate: '最近事件为重复消息',
    call_ended: '最近事件为通话结束',
  }
  const recent = results[diagnostics.last_event_result] || '暂未收到原生推送事件'
  return `${notifications} · ${channel} · ${recent}`
})

onShow(() => {
  refreshAttachmentCacheSize()
  keepAliveStatus.value = getAndroidKeepAliveStatus()
  refreshAppVersionName()
  showApiOrigin.value = false
  versionTapCount = 0
  lastVersionTapAt = 0
})

function refreshAppVersionName() {
  void getInstalledAppVersion().then(({ versionName }) => {
    if (versionName) appVersionName.value = versionName
  })
}

function currentApiOrigin() {
  const business = String(config.getBusinessUrl?.() || config.BUSINESS_URL || '').trim()
  if (business) return business.replace(/\/$/, '')
  try {
    if (typeof window !== 'undefined' && window.location?.origin) {
      return String(window.location.origin).replace(/\/$/, '')
    }
  } catch {}
  return ''
}

function handleVersionTap() {
  if (showApiOrigin.value) return
  const now = Date.now()
  if (now - lastVersionTapAt > VERSION_TAP_WINDOW_MS) versionTapCount = 0
  lastVersionTapAt = now
  versionTapCount += 1
  if (versionTapCount < VERSION_TAP_COUNT) return
  versionTapCount = 0
  void revealApiOrigin()
}

async function revealApiOrigin() {
  try { await config.initializeRuntimeOrigin?.() } catch {}
  apiOriginText.value = currentApiOrigin() || '无法获取当前接口域名'
  showApiOrigin.value = true
}

async function doChangePassword() {
  if (!oldPassword.value || newPassword.value.length < 6 || changingPassword.value) return uni.showToast({ title: '请填写旧密码和至少6位新密码', icon: 'none' })
  changingPassword.value = true
  try {
    await changePassword({ old_password: oldPassword.value, new_password: newPassword.value })
    uni.showToast({ title: '密码修改成功', icon: 'success' })
    showChangePassword.value = false
    oldPassword.value = ''
    newPassword.value = ''
  } catch (error) {
    uni.showToast({ title: error?.message || '密码修改失败', icon: 'none' })
  } finally { changingPassword.value = false }
}

function goPrivacy() { uni.navigateTo({ url: '/pages/profile/privacy/index' }) }

async function toggleKeepAlive(event) {
  const enabled = Boolean(event?.detail?.value)
  await setAndroidKeepAliveEnabled(enabled)
  keepAliveStatus.value = getAndroidKeepAliveStatus()
  uni.showToast({
    title: keepAliveStatus.value.enabled ? '后台消息服务已开启' : '后台消息服务已关闭',
    icon: 'none',
  })
}

function goAndroidAutoStartSettings() {
  if (!openAndroidAutoStartSettings()) uni.showToast({ title: '无法打开系统自启动设置', icon: 'none' })
}

function reconnectAndroidConnection() {
  const started = reconnectAndroidPush()
  keepAliveStatus.value = getAndroidKeepAliveStatus()
  if (started) setTimeout(() => { keepAliveStatus.value = getAndroidKeepAliveStatus() }, 1000)
  uni.showToast({ title: started ? '正在重新连接' : '无法重新连接，请确认服务已开启', icon: 'none' })
}

function goAndroidBatterySettings() {
  if (!openAndroidBatterySettings()) uni.showToast({ title: '无法打开系统电池设置', icon: 'none' })
}

function goAndroidMessageNotificationSettings() {
  if (!openAndroidMessageNotificationSettings()) uni.showToast({ title: '无法打开消息通知设置', icon: 'none' })
}

function goAndroidCallNotificationSettings() {
  if (!openAndroidCallNotificationSettings()) uni.showToast({ title: '无法打开来电通知设置', icon: 'none' })
}

function refreshAttachmentCacheSize() {
  const { totalBytes, fileCount } = getAttachmentCacheStats()
  attachmentCacheText.value = fileCount > 0
    ? `已缓存 ${fileCount} 个附件，占用 ${formatBytes(totalBytes)}`
    : '暂无已缓存附件'
}

function confirmClearAttachmentCache() {
  uni.showModal({
    title: '清理聊天附件',
    content: '将删除本机缓存的图片、语音、视频和文件，聊天记录不会删除，需要时可重新下载。',
    success: async (res) => {
      if (!res.confirm) return
      uni.showLoading({ title: '正在清理', mask: true })
      try {
        await clearAttachmentCache()
        refreshAttachmentCacheSize()
        uni.showToast({ title: '缓存已清理', icon: 'success' })
      } catch (error) {
        uni.showToast({ title: '缓存清理失败', icon: 'none' })
      } finally {
        uni.hideLoading()
      }
    },
  })
}

function formatBytes(bytes) {
  const value = Math.max(0, Number(bytes || 0))
  if (value < 1024) return `${value} B`
  if (value < 1024 * 1024) return `${(value / 1024).toFixed(1)} KB`
  if (value < 1024 * 1024 * 1024) return `${(value / 1024 / 1024).toFixed(1)} MB`
  return `${(value / 1024 / 1024 / 1024).toFixed(1)} GB`
}

function clearCache() {
  uni.showModal({ title: '提示', content: '确定清除本地缓存吗？登录状态也会被清除。', success: (res) => res.confirm && performLogout({ clearAttachments: true }) })
}

function handleLogout() {
  uni.showModal({ title: '退出登录', content: '确定退出当前账号吗？', success: (res) => res.confirm && performLogout() })
}

async function performLogout({ clearAttachments = false } = {}) {
  await Promise.allSettled([unbindAndroidPushClient(), unbindVoIPPushClient()])
  await logoutBusiness().catch(() => null)
  await logoutSDK().catch(() => null)
  stopAndroidKeepAlive()
  if (clearAttachments) await clearAttachmentCache().catch(() => null)
  clearClientStorage()
  useUserStore().resetUserState()
  useConversationStore().resetConversationState()
  useMessageStore().resetMessageState()
  useContactStore().resetContactState()
  let loginUrl = '/pages/login/index'
  // #ifdef H5
  if (wantsDesktopClient()) loginUrl = DESKTOP_ENTRY
  // #endif
  uni.reLaunch({ url: loginUrl })
}
</script>

<style scoped>
.reference-subpage { overflow:hidden; background:linear-gradient(180deg,#ebf3ff 0,#f4f8fd 42%,#f7fafc 100%); }
.settings-scroll { flex:1; min-height:0; box-sizing:border-box; }
.setting-name,.setting-note,.password-title,.password-desc,.password-label { display:block; }
.settings-content { padding:16px 16px calc(24px + env(safe-area-inset-bottom)); display:flex; flex-direction:column; gap:18px; box-sizing:border-box; }
.settings-group { display:flex; flex-direction:column; gap:8px; }
.settings-group-title { padding-left:6px; color:#64748b; font-size:12px; font-weight:600; line-height:18px; letter-spacing:.06em; }
.settings-card { padding:12px; border:1px solid #f1f5f9; border-radius:24px; background:#fff; box-shadow:0 12px 28px -16px rgba(15,23,42,.18); box-sizing:border-box; }
.setting-row { display:flex; min-height:68px; margin-bottom:12px; padding:12px; align-items:center; border-radius:16px; background:#f8fafc; box-sizing:border-box; transition:background-color .15s ease,transform .15s ease; }
.setting-row:last-child { margin-bottom:0; }
.setting-row:active { transform:scale(.99); background:#f1f5f9; }
.setting-icon { display:flex; width:40px; height:40px; margin-right:12px; align-items:center; justify-content:center; flex:0 0 40px; border-radius:14px; background:#eff6ff; }
.setting-icon.danger { background:#fff1f2; }
.setting-icon image { display:block; width:20px; height:20px; }
.setting-copy { flex:1; min-width:0; }
.setting-name { color:#1e293b; font-size:13px; font-weight:600; line-height:18px; }
.setting-note { margin-top:2px; color:#94a3b8; font-size:11px; line-height:16px; }
.setting-action { margin-left:12px; color:#2563eb; font-size:12px; font-weight:600; }
.setting-chevron { display:block; width:16px; height:16px; margin-left:12px; }
.logout-button { width:100%; height:48px; min-height:48px; margin:0; border:1px solid #fecdd3; border-radius:18px; color:#e11d48; background:#fff1f2; box-sizing:border-box; font-size:13px; font-weight:600; line-height:46px; }
.app-version-block { display:flex; padding:8px 12px 4px; flex-direction:column; align-items:center; gap:4px; }
.app-version { padding:0; color:#94a3b8; font-size:11px; line-height:16px; text-align:center; }
.app-api-origin { max-width:100%; padding:0 8px; color:#64748b; font-size:11px; line-height:16px; text-align:center; word-break:break-all; }
.logout-button::after,.password-close::after,.password-button::after { border:0; }
.password-mask { position:fixed; z-index:50; inset:0; padding:16px; display:flex; align-items:center; justify-content:center; box-sizing:border-box; background:rgba(0,0,0,.4); backdrop-filter:blur(2px); -webkit-backdrop-filter:blur(2px); animation:reference-settings-mask-in .15s ease-out both; }
.password-dialog { width:100%; max-width:352px; padding:24px; border:1px solid #f1f5f9; border-radius:32px; background:#fff; box-shadow:0 25px 50px -12px rgba(15,23,42,.32); box-sizing:border-box; animation:reference-settings-dialog-in .15s ease-out both; }
.password-heading { display:flex; margin-bottom:20px; align-items:flex-start; justify-content:space-between; }
.password-title { color:#0f172a; font-size:16px; font-weight:600; line-height:24px; }
.password-desc { margin-top:2px; color:#94a3b8; font-size:12px; line-height:18px; }
.password-close { display:flex; width:28px; height:28px; min-width:28px; min-height:28px; margin:0; padding:4px; align-items:center; justify-content:center; border:0; border-radius:50%; background:transparent; }
.password-close image { width:20px; height:20px; }
.password-field { margin-bottom:14px; }
.password-field:last-child { margin-bottom:0; }
.password-label { margin-bottom:6px; color:#475569; font-size:12px; font-weight:500; line-height:16px; }
.password-input { display:flex; width:100%; height:42px; padding:0 14px; align-items:center; border:1px solid #e2e8f0; border-radius:12px; color:#1e293b; background:#f8fafc; box-sizing:border-box; font-size:14px; line-height:20px; }
.password-input:focus-within { border-color:#60a5fa; background:#fff; box-shadow:0 0 0 3px rgba(59,130,246,.12); }
.password-actions { display:grid; margin-top:20px; grid-template-columns:repeat(2,minmax(0,1fr)); gap:8px; }
.password-button { height:40px; min-height:40px; margin:0; padding:10px 0; border:0; border-radius:12px; box-sizing:border-box; font-size:14px; line-height:20px; }
.password-button.is-cancel { color:#475569; background:#f1f5f9; font-weight:500; }
.password-button.is-confirm { color:#fff; background:#2563eb; box-shadow:0 4px 8px rgba(37,99,235,.20); font-weight:600; }
.password-button[disabled] { opacity:.55; }
.password-button.is-confirm[disabled] { color:#fff; background:#93c5fd; box-shadow:none; opacity:1; }
@keyframes reference-settings-mask-in { from { opacity:0; } }
@keyframes reference-settings-dialog-in { from { opacity:0; transform:scale(.95); } to { opacity:1; transform:scale(1); } }
@media (orientation:landscape) and (max-height:500px) { .settings-content { padding:8px 24px 16px; display:grid; grid-template-columns:repeat(2,minmax(0,1fr)); gap:10px 14px; }.settings-group { gap:5px; }.settings-card { padding:8px; display:grid; grid-template-columns:repeat(2,minmax(0,1fr)); gap:8px; border-radius:20px; }.setting-row { min-height:58px; margin:0; padding:8px; }.account-actions-group { align-self:end; }.logout-button { width:100%; margin:0; }.password-dialog { padding:18px 20px; } }
</style>
