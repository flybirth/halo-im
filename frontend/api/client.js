import { get } from './request.js'
import config from '../config/index.js'
import { installAndroidWgt } from '../services/android-hot-update.js'
import { getInstalledAppVersion } from '../utils/appVersion.js'

const UPDATE_CHECK_INTERVAL_MS = 60000
let lastUpdateCheckAt = 0
let updateCheckPromise = null
let updatePromptVisible = false

export async function checkClientUpdate({ prompt = true, force = false } = {}) {
  // #ifndef APP-PLUS
  return null
  // #endif
  const now = Date.now()
  if (!force && lastUpdateCheckAt > 0 && now - lastUpdateCheckAt < UPDATE_CHECK_INTERVAL_MS) return null
  if (updateCheckPromise) return updateCheckPromise
  updateCheckPromise = Promise.resolve().then(async () => {
    const system = uni.getSystemInfoSync()
    const platform = String(system.platform || '').toLowerCase() === 'ios' ? 'ios' : 'android'
    const current = await getInstalledAppVersion()
    const response = await get('/front/api/client/version', {
      platform,
      build_number: current.versionCode,
      version_name: current.versionName,
    }, { silent: true })
    lastUpdateCheckAt = Date.now()
    const release = response?.data || null
    if (!release?.available || updatePromptVisible) return release
    const force = release.force_update === true || release.force_update === 1 || release.force_update === '1'
    const hasPromptFlag = Object.prototype.hasOwnProperty.call(release, 'prompt_update')
    const serverPrompt = hasPromptFlag
      ? release.prompt_update === true || release.prompt_update === 1 || release.prompt_update === '1'
      : prompt
    if ((!release.update_available && !force && !serverPrompt) || (!force && !serverPrompt) || (!prompt && !force)) return release
    updatePromptVisible = true
    const noticeVersion = String(release.notice_version || release.version_name || '').trim()
    uni.showModal({
      title: force ? `需要安装新版本${noticeVersion ? ` ${noticeVersion}` : ''}` : `发现新版本 ${release.version_name || ''}`.trim(),
      content: String(release.release_notes || (force ? '当前版本已停用，请安装新版本。' : '修复已知问题并优化使用体验')).trim(),
      confirmText: '立即更新', cancelText: '稍后再说', showCancel: !force,
      success: ({ confirm }) => {
        if (!confirm) return
        if (release.update_type === 'wgt') {
          void installAndroidWgt(release).catch((error) => {
            console.warn('[App] WGT update failed:', error)
            uni.showModal({
              title: '更新失败',
              content: String(error?.message || '资源下载或安装失败，请稍后重试'),
              showCancel: false,
            })
          })
          return
        }
        const url = String(release.download_url || '')
        const target = /^https:\/\//i.test(url) ? url : `${config.getBusinessUrl()}${url.startsWith('/') ? url : `/${url}`}`
        // #ifdef APP-PLUS
        plus.runtime.openURL(target)
        // #endif
      },
      complete: () => { updatePromptVisible = false },
    })
    return release
  }).finally(() => {
    updateCheckPromise = null
  })
  return updateCheckPromise
}
