// startLocalAudio/Video resolve after local capture, not necessarily after
// server-side publication. Subscribe before capture so an early event is kept.
// Only SDK 'started' events may release the CDN mix barrier; never a delay.
export function createLivePublishBarrier(publisher, eventName) {
  const states = new Map()
  let pending = null
  let disposed = false
  const abortError = () => Object.assign(new Error('直播操作已取消'), { name: 'AbortError', liveStartCancelled: true })
  function settle(error) {
    if (!pending) return
    const current = pending
    pending = null
    clearTimeout(current.timer)
    if (error) current.reject(error)
    else current.resolve()
  }
  function inspect() {
    if (!pending) return
    const failed = pending.types.map(type => states.get(type)).find(event => event?.state === 'stopped' && event.reason === 'error')
    if (failed) return settle(Object.assign(new Error('音视频发布失败'), { name: 'Error', code: Number.isSafeInteger(failed.error?.code) ? failed.error.code : undefined }))
    if (pending.types.every(type => states.get(type)?.state === 'started')) settle()
  }
  function onState(event) {
    if (disposed || !['audio', 'video', 'screen'].includes(event?.mediaType)) return
    states.set(event.mediaType, event)
    inspect()
  }
  publisher.on(eventName, onState)
  return {
    wait(types, timeoutMs = 20000) {
      if (disposed) return Promise.reject(abortError())
      if (pending) return Promise.reject(new Error('音视频发布正在确认'))
      if (!Array.isArray(types) || !types.length || types.some(type => !['audio', 'video', 'screen'].includes(type))) return Promise.reject(new TypeError('无效的音视频类型'))
      return new Promise((resolve, reject) => {
        pending = { types, resolve, reject, timer: setTimeout(() => settle(Object.assign(new Error('音视频发布确认超时'), { name: 'TimeoutError' })), timeoutMs) }
        inspect()
      })
    },
    dispose() {
      if (disposed) return
      disposed = true
      publisher.off(eventName, onState)
      settle(abortError())
      states.clear()
    },
  }
}
