import manifest from '../manifest.json'

export function getBundledAppVersionName() {
  return String(manifest.versionName || '').trim()
}

export function getBundledAppVersionCode() {
  return Number(manifest.versionCode || 0)
}

export function getInstalledAppVersion() {
  return new Promise((resolve) => {
    const fallback = {
      versionName: getBundledAppVersionName(),
      versionCode: getBundledAppVersionCode(),
    }
    // #ifdef APP-PLUS
    try {
      plus.runtime.getProperty(plus.runtime.appid, (info) => resolve({
        // plus.runtime.version is the App-Plus runtime version, not this
        // application's version. Only widgetInfo reflects an installed WGT.
        versionName: String(info?.version || fallback.versionName).trim(),
        versionCode: Number(info?.versionCode || fallback.versionCode || 0),
      }))
      return
    } catch {}
    // #endif
    resolve(fallback)
  })
}
