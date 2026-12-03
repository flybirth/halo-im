function appOnly() {
  // #ifdef APP-PLUS
  return true
  // #endif
  return false
}

function formatBytes(value) {
  const bytes = Number(value || 0)
  if (!Number.isFinite(bytes) || bytes <= 0) return ''
  if (bytes < 1024 * 1024) return `${Math.round(bytes / 1024)}KB`
  return `${(bytes / 1024 / 1024).toFixed(1)}MB`
}

function download(url, filename, onProgress) {
  return new Promise((resolve, reject) => {
    let settled = false
    let timeoutTimer = null
    let lastProgressAt = 0
    let lastProgressPercent = -1
    const reportProgress = (download) => {
      if (typeof onProgress !== 'function' || !download) return
      const downloaded = Number(download.downloadedSize || 0)
      const total = Number(download.totalSize || 0)
      const percent = total > 0 ? Math.min(99, Math.max(0, Math.floor(downloaded * 100 / total))) : -1
      const now = Date.now()
      if (percent === lastProgressPercent && now - lastProgressAt < 500) return
      if (percent < 0 && now - lastProgressAt < 1000) return
      lastProgressAt = now
      lastProgressPercent = percent
      onProgress({ downloaded, total, percent })
    }
    const finish = (error, path = '') => {
      if (settled) return
      settled = true
      if (timeoutTimer) clearTimeout(timeoutTimer)
      if (error) reject(error)
      else resolve(path)
    }
    const task = plus.downloader.createDownload(url, { filename }, (download, status) => {
      if (status === 200 && download?.filename) {
        finish(null, download.filename)
        return
      }
      const detail = download?.message || download?.error || task?.message || ''
      finish(new Error(`WGT 下载失败（HTTP ${status || '未知'}）${detail ? `：${detail}` : ''}`))
    })
    task.addEventListener('statechanged', (download, status) => {
      reportProgress(download)
      if (download?.state !== 4) return
      const httpStatus = Number(status || download?.status || 0)
      if (httpStatus === 200 && download?.filename) {
        finish(null, download.filename)
        return
      }
      const detail = download?.message || download?.error || task?.message || ''
      finish(new Error(`WGT 下载失败（HTTP ${httpStatus || '未知'}）${detail ? `：${detail}` : ''}`))
    })
    timeoutTimer = setTimeout(() => {
      try { task.abort() } catch {}
      finish(new Error('WGT 下载超过 120 秒，请检查网络后重试'))
    }, 120000)
    task.start()
  })
}

function readFile(path) {
  return new Promise((resolve, reject) => {
    plus.io.resolveLocalFileSystemURL(path, (entry) => entry.file(resolve, reject), reject)
  })
}

function digestFile(file) {
  return new Promise((resolve, reject) => {
    if (!globalThis.crypto?.subtle) return reject(new Error('SHA-256 is unavailable on this Android base'))
    const reader = new plus.io.FileReader()
    reader.onerror = () => reject(new Error('Unable to read downloaded WGT'))
    reader.onloadend = async (event) => {
      try {
        const encoded = String(event?.target?.result || '').split(',')[1] || ''
        const binary = atob(encoded)
        const bytes = new Uint8Array(binary.length)
        for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index)
        const digest = await globalThis.crypto.subtle.digest('SHA-256', bytes)
        resolve(Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join(''))
      } catch (error) {
        reject(error)
      }
    }
    reader.readAsDataURL(file)
  })
}

async function verifyWgt(path, release) {
  const expectedSize = Number(release.file_size || 0)
  const expectedSHA = String(release.sha256 || '').trim().toLowerCase()
  if (!expectedSize && !expectedSHA) return
  const file = await readFile(path)
  if (expectedSize && Number(file.size || 0) !== expectedSize) throw new Error('WGT file size mismatch')
  if (expectedSHA && await digestFile(file) !== expectedSHA) throw new Error('WGT SHA-256 mismatch')
}

export async function installAndroidWgt(release = {}) {
  if (!appOnly() || String(release.update_type || '') !== 'wgt') {
    throw new Error('WGT updates are only supported by Android App-Plus')
  }
  const url = String(release.download_url || '')
  if (!/^https:\/\//i.test(url)) throw new Error('WGT download URL must use HTTPS')
  const version = String(release.version_name || Date.now()).replace(/[^0-9A-Za-z._-]/g, '_')
  const filename = `_doc/linkx-update-${version}-${Date.now()}.wgt`
  uni.showLoading({ title: '正在下载更新', mask: true })
  try {
    const path = await download(url, filename, ({ downloaded, percent }) => {
      const title = percent >= 0
        ? `下载更新 ${percent}%`
        : `已下载 ${formatBytes(downloaded) || '0KB'}`
      uni.showLoading({ title, mask: true })
    })
    uni.showLoading({ title: '正在安装更新', mask: true })
    await verifyWgt(path, release)
    await new Promise((resolve, reject) => {
      plus.runtime.install(path, { force: false }, resolve, (error) => reject(new Error(error?.message || 'WGT install failed')))
    })
    uni.hideLoading()
    uni.showToast({ title: '更新完成，正在重启', icon: 'none', duration: 1200 })
    setTimeout(() => plus.runtime.restart(), 1200)
  } catch (error) {
    uni.hideLoading()
    throw error
  }
}
