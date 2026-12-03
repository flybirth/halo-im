import { createSSRApp } from 'vue'
import { createPinia } from 'pinia'
import App from './App.vue'
// #ifdef H5
import { resolveBrowserEntry } from './desktop/navigation.js'

const browserEntry = resolveBrowserEntry(window)
if (browserEntry) window.history.replaceState(window.history.state, '', '#' + browserEntry)
// #endif

// Keep the H5 entry bundle fingerprint changing when a staging deployment
// repairs a previously cached static response at the CDN edge.
const LINKX_H5_ENTRY_VERSION = '2026-10-01-live-fix'

export function createApp() {
  const app = createSSRApp(App)
  app.config.globalProperties.$linkxBuildVersion = LINKX_H5_ENTRY_VERSION
  const pinia = createPinia()
  app.use(pinia)
  // #ifdef APP-PLUS
  app.config.errorHandler = (error, _instance, info) => {
    const message = String(error?.message || error?.errMsg || error || 'unknown error')
    const record = {
      time: new Date().toISOString(),
      info: String(info || ''),
      message: message.slice(0, 500),
      stack: String(error?.stack || '').slice(0, 2000),
    }
    try { uni.setStorageSync('LastAppRuntimeError', record) } catch {}
    console.error(`[AppRuntimeError] ${JSON.stringify(record)}`)
    if (/render|component update/i.test(record.info)) {
      uni.showModal({
        title: '页面显示异常',
        content: `错误信息：${record.message.slice(0, 120)}`,
        showCancel: false,
        confirmText: '返回',
        complete: () => uni.navigateBack({ fail: () => {} }),
      })
    }
  }
  // #endif
  return { app }
}
