const MAX_FILE_SIZE = 90 * 1024 * 1024

export function invokeIOS(object, method, ...args) {
  try {
    return plus.ios.invoke(object, method, ...args)
  } catch {
    return undefined
  }
}

function callIOSGetter(object, selector, property) {
  if (!object) return null
  const invoked = invokeIOS(object, selector)
  if (invoked) return invoked
  try {
    const value = object[property]
    return typeof value === 'function' ? value.call(object) : value
  } catch {
    return null
  }
}

export function pickNativeFile() {
  if (typeof plus === 'undefined') return Promise.reject(new Error('当前设备暂不支持系统文件选择器'))
  if (plus.os?.name === 'Android' && plus.android) return pickAndroidFile()
  if (plus.os?.name === 'iOS' && plus.ios) return pickIOSFile()
  return Promise.reject(new Error('当前设备暂不支持系统文件选择器'))
}

function pickAndroidFile() {
  return new Promise((resolve, reject) => {
    let activity
    let previousActivityResult
    const requestCode = 62000 + Math.floor(Math.random() * 2000)

    try {
      activity = plus.android.runtimeMainActivity()
      plus.android.importClass(activity)
      const Intent = plus.android.importClass('android.content.Intent')
      const Activity = plus.android.importClass('android.app.Activity')
      previousActivityResult = activity.onActivityResult

      activity.onActivityResult = (receivedCode, resultCode, data) => {
        if (receivedCode !== requestCode) {
          previousActivityResult?.call?.(activity, receivedCode, resultCode, data)
          return
        }

        if (resultCode !== Activity.RESULT_OK || !data) {
          const error = new Error('已取消选择文件')
          error.cancelled = true
          reject(error)
          return
        }

        try {
          resolve(copyAndroidDocumentToCache(activity, data.getData(), MAX_FILE_SIZE))
        } catch (error) {
          reject(error)
        }
      }

      const intent = new Intent(Intent.ACTION_OPEN_DOCUMENT)
      intent.addCategory(Intent.CATEGORY_OPENABLE)
      intent.setType('*/*')
      intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
      activity.startActivityForResult(Intent.createChooser(intent, '选择文件'), requestCode)
    } catch (error) {
      reject(error)
    }
  })
}

function pickIOSFile() {
  try {
    const plugin = uni.requireNativePlugin?.('Tuoyun-OpenIMSDK-OUIFilePicker')
    if (plugin && typeof plugin.pick === 'function') return pickIOSFileWithOpenIMPlugin(plugin)
  } catch {}
  return pickIOSFileWithSystemPicker()
}

function pickIOSFileWithOpenIMPlugin(plugin) {
  return new Promise((resolve, reject) => {
    let settled = false
    const rejectOnce = (error) => {
      if (settled) return
      settled = true
      reject(error)
    }
    const resolvePickedPath = (path, metadata = {}) => {
      if (settled) return
      if (!path) {
        rejectOnce(new Error('未取得文件地址'))
        return
      }
      readLocalPickedFile(path, metadata.name)
        .then((selected) => {
          if (settled) return
          settled = true
          resolve({
            ...selected,
            name: metadata.name || selected.name,
            type: metadata.type || selected.type,
          })
        })
        .catch(() => {
          if (settled) return
          settled = true
          resolve({
            path,
            name: metadata.name || fileNameFromPath(path),
            size: Number(metadata.size || 0),
            type: metadata.type || '',
          })
        })
    }

    try {
      plugin.pick((result) => {
        const parsed = normalizePluginPickerResult(result)
        if (parsed.cancelled) {
          const error = new Error('已取消选择文件')
          error.cancelled = true
          rejectOnce(error)
          return
        }
        if (parsed.error) {
          rejectOnce(new Error(parsed.error))
          return
        }
        resolvePickedPath(parsed.path, parsed)
      })
    } catch (error) {
      rejectOnce(error)
    }
  })
}

function pickIOSFileWithSystemPicker() {
  return new Promise((resolve, reject) => {
    let picker = null
    let delegate = null
    let settled = false

    const release = () => {
      try { picker?.setDelegate(null) } catch {}
      try { if (delegate) plus.ios.deleteObject(delegate) } catch {}
      delegate = null
      picker = null
    }
    const rejectOnce = (error) => {
      if (settled) return
      settled = true
      release()
      reject(error)
    }
    const resolveURL = (url) => {
      if (settled || !url) return rejectOnce(new Error('未取得文件地址'))
      let securityScoped = false
      try {
        plus.ios.importClass(url)
        securityScoped = Boolean(url.startAccessingSecurityScopedResource?.())
      } catch {}
      copyIOSDocumentToCache(url, MAX_FILE_SIZE)
        .then((selected) => {
          try { if (securityScoped) url.stopAccessingSecurityScopedResource?.() } catch {}
          if (settled) return
          settled = true
          release()
          resolve(selected)
        })
        .catch((error) => {
          try { if (securityScoped) url.stopAccessingSecurityScopedResource?.() } catch {}
          rejectOnce(error)
        })
    }

    try {
      const UIDocumentPickerViewController = plus.ios.importClass('UIDocumentPickerViewController')
      const UIApplication = plus.ios.importClass('UIApplication')
      picker = new UIDocumentPickerViewController()
      const initializedPicker = invokeIOS(picker, 'initWithDocumentTypes:inMode:', ['public.item'], 0)
      if (initializedPicker) picker = initializedPicker
      delegate = plus.ios.implements('UIDocumentPickerDelegate', {
        'documentPicker:didPickDocumentsAtURLs:': (_controller, urls) => {
          let url = null
          try {
            plus.ios.importClass(urls)
            url = urls.objectAtIndex(0)
          } catch {}
          resolveURL(url)
        },
        'documentPicker:didPickDocumentAtURL:': (_controller, url) => resolveURL(url),
        'documentPickerWasCancelled:': () => {
          const error = new Error('已取消选择文件')
          error.cancelled = true
          rejectOnce(error)
        },
      })
      picker.setDelegate(delegate)
      const application = UIApplication.sharedApplication()
      const keyWindow = callIOSGetter(application, 'keyWindow', 'keyWindow')
      let rootController = callIOSGetter(keyWindow, 'rootViewController', 'rootViewController')
      let presentedController = callIOSGetter(rootController, 'presentedViewController', 'presentedViewController')
      while (presentedController) {
        rootController = presentedController
        presentedController = callIOSGetter(rootController, 'presentedViewController', 'presentedViewController')
      }
      if (!rootController) throw new Error('无法打开系统文件选择器')
      invokeIOS(rootController, 'presentViewController:animated:completion:', picker, true, null)
    } catch (error) {
      rejectOnce(error)
    }
  })
}

function readLocalPickedFile(path, pickedName = '') {
  return new Promise((resolve, reject) => {
    plus.io.resolveLocalFileSystemURL(normalizeIOSLocalPath(path), (entry) => {
      entry.file((file) => {
        const size = Number(file?.size || 0)
        if (size > MAX_FILE_SIZE) {
          reject(new Error('文件不能超过90MB'))
          return
        }
        resolve({
          path: entry.toLocalURL?.() || entry.fullPath || path,
          name: pickedName || entry.name || fileNameFromPath(path),
          size,
          type: file?.type || '',
        })
      }, reject)
    }, reject)
  })
}

function copyIOSDocumentToCache(url, maxSize) {
  return new Promise((resolve, reject) => {
    let sourceURL = ''
    let originalName = ''
    try {
      plus.ios.importClass(url)
      sourceURL = String(url.absoluteString?.() || '')
      originalName = String(url.lastPathComponent?.() || '')
    } catch (error) {
      reject(error)
      return
    }
    if (!sourceURL) {
      reject(new Error('未取得文件地址'))
      return
    }
    plus.io.resolveLocalFileSystemURL(sourceURL, (sourceEntry) => {
      sourceEntry.file((file) => {
        const size = Number(file?.size || 0)
        if (size > maxSize) {
          reject(new Error('文件不能超过90MB'))
          return
        }
        plus.io.requestFileSystem(plus.io.PRIVATE_DOC, (fileSystem) => {
          fileSystem.root.getDirectory('linkx-native-picker', { create: true }, (directory) => {
            const safeName = sanitizeFileName(originalName || sourceEntry.name || `attachment_${Date.now()}`)
            const targetName = `linkx_${Date.now()}_${safeName}`
            sourceEntry.copyTo(directory, targetName, (targetEntry) => {
              resolve({
                path: targetEntry.toLocalURL?.() || targetEntry.fullPath || '',
                name: originalName || safeName,
                size,
                type: file?.type || '',
              })
            }, reject)
          }, reject)
        }, reject)
      }, reject)
    }, reject)
  })
}

function copyAndroidDocumentToCache(activity, uri, maxSize) {
  if (!uri) throw new Error('未取得文件地址')

  const resolver = activity.getContentResolver()
  plus.android.importClass(resolver)
  const metadata = readAndroidDocumentMetadata(resolver, uri)
  if (metadata.size > maxSize) throw new Error('文件不能超过90MB')

  const File = plus.android.importClass('java.io.File')
  const FileOutputStream = plus.android.importClass('java.io.FileOutputStream')
  const Channels = plus.android.importClass('java.nio.channels.Channels')
  const safeName = sanitizeFileName(metadata.name || `attachment_${Date.now()}`)
  const target = new File(activity.getCacheDir(), `linkx_${Date.now()}_${safeName}`)
  const inputStream = resolver.openInputStream(uri)
  if (!inputStream) throw new Error('无法读取所选文件')

  let inputChannel
  let outputStream
  let outputChannel
  try {
    inputChannel = Channels.newChannel(inputStream)
    outputStream = new FileOutputStream(target)
    outputChannel = outputStream.getChannel()
    plus.android.importClass(inputChannel)
    plus.android.importClass(outputChannel)
    outputChannel.transferFrom(inputChannel, 0, maxSize + 1)
  } finally {
    try { outputChannel?.close() } catch {}
    try { outputStream?.close() } catch {}
    try { inputChannel?.close() } catch {}
    try { inputStream.close() } catch {}
  }

  plus.android.importClass(target)
  const actualSize = Number(target.length() || 0)
  if (actualSize > maxSize) {
    try { target.delete() } catch {}
    throw new Error('文件不能超过90MB')
  }

  return {
    path: String(target.getAbsolutePath()),
    name: metadata.name || safeName,
    size: actualSize,
    type: String(resolver.getType(uri) || ''),
  }
}

export async function prepareNativeVideoForOpenIM(videoPath, metadata = {}) {
  if (typeof plus === 'undefined' || plus.os?.name !== 'iOS' || !plus.ios) {
    return { videoPath, snapshotPath: metadata.snapshotPath || '' }
  }
  const preparedVideoPath = await copyIOSVideoToCacheIfNeeded(videoPath, metadata.name)
  let snapshotPath = metadata.snapshotPath || ''
  if (snapshotPath && !await isReadableIOSLocalFile(snapshotPath)) snapshotPath = ''
  return { videoPath: preparedVideoPath, snapshotPath }
}

export function createNativeVideoSnapshot(videoPath) {
  if (typeof plus === 'undefined') return Promise.reject(new Error('当前设备不支持生成视频封面'))
  if (plus.os?.name === 'iOS' && plus.ios) return createIOSVideoSnapshot(videoPath)
  if (plus.os?.name !== 'Android' || !plus.android) {
    return Promise.reject(new Error('当前设备不支持生成视频封面'))
  }

  return new Promise((resolve, reject) => {
    let retriever
    let bitmap
    let outputStream
    try {
      const MediaMetadataRetriever = plus.android.importClass('android.media.MediaMetadataRetriever')
      const Bitmap = plus.android.importClass('android.graphics.Bitmap')
      const File = plus.android.importClass('java.io.File')
      const FileOutputStream = plus.android.importClass('java.io.FileOutputStream')
      const source = normalizeAndroidFilePath(videoPath)
      retriever = new MediaMetadataRetriever()
      plus.android.importClass(retriever)
      retriever.setDataSource(source)
      bitmap = retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
      if (!bitmap) throw new Error('无法读取视频画面')
      plus.android.importClass(bitmap)
      const target = new File(plus.android.runtimeMainActivity().getCacheDir(), `linkx_video_${Date.now()}.jpg`)
      outputStream = new FileOutputStream(target)
      if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 82, outputStream)) {
        throw new Error('视频封面生成失败')
      }
      outputStream.flush()
      plus.android.importClass(target)
      resolve(String(target.getAbsolutePath()))
    } catch (error) {
      reject(error)
    } finally {
      try { outputStream?.close() } catch {}
      try { bitmap?.recycle() } catch {}
      try { retriever?.release() } catch {}
    }
  })
}

async function createIOSVideoSnapshot(videoPath) {
  try {
    const pluginSnapshot = await withTimeout(createIOSVideoSnapshotWithOpenIMPlugin(videoPath), 1200)
    if (await isReadableIOSLocalFile(pluginSnapshot)) return pluginSnapshot
  } catch (error) {
    console.warn('[NativeFilePicker] iOS OpenIM video snapshot failed:', error)
  }

  try {
    const LinkxMediaTool = plus.ios.importClass('LinkxMediaTool')
    const snapshotPath = invokeIOS(LinkxMediaTool, 'createVideoSnapshot:', normalizeIOSLocalPath(videoPath))
    if (await isReadableIOSLocalFile(snapshotPath)) return String(snapshotPath)
  } catch (error) {
    console.warn('[NativeFilePicker] iOS video first-frame snapshot failed:', error)
  }

  // OpenIM iOS requires a non-empty snapshotPath for video messages. If native
  // first-frame generation cannot read this temporary asset, keep sending working.
  return resolveIOSPackagedVideoIcon()
}

async function copyIOSVideoToCacheIfNeeded(videoPath, fileName = '') {
  const normalized = normalizeIOSLocalPath(videoPath)
  try {
    const LinkxMediaTool = plus.ios.importClass('LinkxMediaTool')
    const prepared = invokeIOS(LinkxMediaTool, 'prepareVideoForOpenIM:fileName:', normalized, fileName || fileNameFromPath(normalized))
    if (await isReadableIOSLocalFile(prepared)) return String(prepared)
  } catch (error) {
    console.warn('[NativeFilePicker] iOS video native preparation failed:', error)
  }

  if (/^\//.test(normalized) && await isReadableIOSLocalFile(normalized)) return normalized
  return new Promise((resolve) => {
    plus.io.resolveLocalFileSystemURL(normalized, (sourceEntry) => {
      plus.io.requestFileSystem(plus.io.PRIVATE_DOC, (fileSystem) => {
        fileSystem.root.getDirectory('linkx-native-video', { create: true }, (directory) => {
          const safeName = sanitizeFileName(fileName || sourceEntry.name || `video_${Date.now()}.mp4`)
          const targetName = `linkx_video_${Date.now()}_${safeName}`
          sourceEntry.copyTo(directory, targetName, (targetEntry) => {
            resolve(normalizeIOSLocalPath(targetEntry.toLocalURL?.() || targetEntry.fullPath || normalized))
          }, () => resolve(normalized))
        }, () => resolve(normalized))
      }, () => resolve(normalized))
    }, () => resolve(normalized))
  })
}

function createIOSVideoSnapshotWithOpenIMPlugin(videoPath) {
  return new Promise((resolve, reject) => {
    let plugin = null
    try {
      plugin = uni.requireNativePlugin?.('Tuoyun-OpenIMSDK-OUIFilePicker')
    } catch (error) {
      reject(error)
      return
    }
    if (!plugin || typeof plugin.getVideoAttributes !== 'function') {
      reject(new Error('OpenIM 文件选择器不支持视频封面'))
      return
    }
    try {
      plugin.getVideoAttributes(normalizeIOSLocalPath(videoPath), (result) => {
        const parsed = normalizePluginVideoAttributesResult(result)
        parsed.error ? reject(new Error(parsed.error)) : resolve(parsed.path)
      })
    } catch (error) {
      reject(error)
    }
  })
}

function resolveIOSPackagedVideoIcon() {
  return new Promise((resolve, reject) => {
    plus.io.resolveLocalFileSystemURL('/static/icons/video.png', (entry) => {
      resolve(entry.fullPath || entry.toLocalURL?.() || '')
    }, () => {
      plus.io.resolveLocalFileSystemURL('_www/static/icons/video.png', (entry) => {
        resolve(entry.fullPath || entry.toLocalURL?.() || '')
      }, reject)
    })
  })
}

function withTimeout(promise, timeout = 1200) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('视频封面生成超时')), timeout)
    promise.then((value) => {
      clearTimeout(timer)
      resolve(value)
    }).catch((error) => {
      clearTimeout(timer)
      reject(error)
    })
  })
}

function isReadableIOSLocalFile(path) {
  return new Promise((resolve) => {
    if (!path) {
      resolve(false)
      return
    }
    plus.io.resolveLocalFileSystemURL(normalizeIOSLocalPath(path), () => resolve(true), () => resolve(false))
  })
}

function normalizeIOSLocalPath(path) {
  let value = String(path || '')
  if (/^file:\/\//i.test(value)) {
    try { value = decodeURI(value) } catch {}
  }
  if (/^\/?_(?:doc|documents|downloads)\//i.test(value) && plus.io) {
    try { value = plus.io.convertLocalFileSystemURL(value.replace(/^\//, '')) } catch {}
  }
  return value
}

function normalizePluginVideoAttributesResult(result) {
  let value = result
  if (typeof value === 'string') {
    try { value = JSON.parse(value) } catch { return { path: value } }
  }
  if (!value || typeof value !== 'object') return { path: String(value || '') }
  const errMsg = String(value.errMsg || value.message || '')
  if (Number(value.errCode || 0) !== 0 && errMsg) return { error: errMsg }
  const data = typeof value.data === 'string' ? (() => { try { return JSON.parse(value.data) } catch { return value.data } })() : value.data
  if (typeof data === 'string') return { ...value, path: data }
  const source = data && typeof data === 'object' ? { ...value, ...data } : value
  return {
    ...source,
    path: source.thumbPath || source.snapshotPath || source.coverPath || source.path || source.url || '',
  }
}

function normalizePluginPickerResult(result) {
  let value = result
  if (typeof value === 'string') {
    try { value = JSON.parse(value) } catch { return { path: value } }
  }
  if (Array.isArray(value)) value = value[0]
  if (!value || typeof value !== 'object') return { path: String(value || '') }
  const errMsg = String(value.errMsg || value.message || '')
  if (value.cancelled || /cancel|取消/i.test(errMsg)) return { cancelled: true }
  if (Number(value.errCode || 0) !== 0 && errMsg) return { error: errMsg }
  const data = typeof value.data === 'string' ? (() => { try { return JSON.parse(value.data) } catch { return value.data } })() : value.data
  if (typeof data === 'string') return { ...value, path: data }
  const source = data && typeof data === 'object' ? { ...value, ...data } : value
  return {
    ...source,
    path: source.path || source.filePath || source.fileURL || source.url || source.localPath || '',
    name: source.name || source.fileName || '',
    size: Number(source.size || source.fileSize || 0),
    type: source.type || source.mimeType || '',
  }
}

function fileNameFromPath(path) {
  const clean = String(path || '').split(/[?#]/)[0]
  try { return decodeURIComponent(clean.split('/').filter(Boolean).pop() || '') } catch {}
  return clean.split('/').filter(Boolean).pop() || '文件'
}

function normalizeAndroidFilePath(path) {
  let value = String(path || '').replace(/^file:\/\//, '')
  if (/^\/?_(?:doc|documents|downloads)\//i.test(value) && plus.io) {
    value = plus.io.convertLocalFileSystemURL(value.replace(/^\//, ''))
  }
  return value
}

function readAndroidDocumentMetadata(resolver, uri) {
  let cursor = null
  try {
    cursor = resolver.query(uri, null, null, null, null)
    if (!cursor) return { name: '', size: 0 }
    plus.android.importClass(cursor)
    if (!cursor.moveToFirst()) return { name: '', size: 0 }
    const nameIndex = cursor.getColumnIndex('_display_name')
    const sizeIndex = cursor.getColumnIndex('_size')
    return {
      name: nameIndex >= 0 ? String(cursor.getString(nameIndex) || '') : '',
      size: sizeIndex >= 0 ? Number(cursor.getLong(sizeIndex) || 0) : 0,
    }
  } finally {
    try { cursor?.close() } catch {}
  }
}

function sanitizeFileName(value) {
  const normalized = String(value || '').replace(/[\\/:*?"<>|\u0000-\u001f]/g, '_').trim()
  return normalized.slice(0, 120) || 'attachment'
}
