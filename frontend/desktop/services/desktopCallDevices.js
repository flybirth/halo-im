const kinds = ['audioinput', 'videoinput', 'audiooutput']
const label = { audioinput: '麦克风', videoinput: '摄像头', audiooutput: '音频输出' }

export function createDesktopCallDevices({ context, mediaDevices, tencent, outputSupported, commit = () => {} }) {
  let busy = false
  const capabilities = () => {
    const ctx = context(), devices = mediaDevices()
    const ready = Boolean(ctx && !ctx.native && ctx.connected && ctx.owner && ctx.owner === ctx.sdkOwner && ctx.client)
    const enumerate = ready && typeof devices?.enumerateDevices === 'function'
    const trtc = ctx?.provider === 'tencent'
    const switchActive = typeof ctx?.client?.switchActiveDevice === 'function'
    return {
      enumerate,
      audioinput: enumerate && (trtc ? typeof ctx.client.updateLocalAudio === 'function' : switchActive),
      videoinput: enumerate && ctx.video && (trtc ? typeof ctx.client.updateLocalVideo === 'function' : switchActive),
      audiooutput: enumerate && outputSupported() && (trtc ? typeof tencent()?.setCurrentSpeaker === 'function' : switchActive),
    }
  }
  function guard(initial, current) {
    const next = context()
    if (!current() || !initial || !next || next.native || !next.connected || !next.visible || !initial.owner
      || next.owner !== initial.owner || next.sdkOwner !== initial.owner || next.session !== initial.session
      || next.call !== initial.call || next.provider !== initial.provider || next.client !== initial.client) {
      throw new Error('通话或账号已改变，设备操作已停止')
    }
  }
  async function list(current = () => true) {
    const initial = { ...context() }; guard(initial, current)
    if (!capabilities().enumerate) throw new Error('当前浏览器暂不支持设备选择')
    const rows = await mediaDevices().enumerateDevices(); guard(initial, current)
    if (!Array.isArray(rows)) throw new Error('设备列表未能加载，请重试')
    const capabilitiesNow = capabilities(), seen = new Set(), count = {}
    return rows.filter(row => row && kinds.includes(row.kind) && capabilitiesNow[row.kind] && typeof row.deviceId === 'string' && row.deviceId && !seen.has(`${row.kind}:${row.deviceId}`) && seen.add(`${row.kind}:${row.deviceId}`))
      .map(row => ({ kind: row.kind, id: row.deviceId, label: String(row.label || `${label[row.kind]} ${count[row.kind] = (count[row.kind] || 0) + 1}`) }))
  }
  async function select(kind, id, current = () => true) {
    if (busy) throw new Error('上一项设备切换尚未完成')
    const initial = { ...context() }; guard(initial, current)
    if (!kinds.includes(kind) || !capabilities()[kind]) throw new Error('当前浏览器暂不支持此设备切换')
    if (kind === 'videoinput' && !initial.cameraEnabled) throw new Error('请先开启摄像头，再选择设备')
    busy = true
    try {
      const rows = await list(current); guard(initial, current)
      const selected = rows.find(row => row.kind === kind && row.id === id)
      if (!selected) throw new Error('该设备已断开，请刷新设备列表')
      if (kind === 'videoinput' && !context().cameraEnabled) throw new Error('请先开启摄像头，再选择设备')
      const client = initial.client
      if (initial.provider === 'tencent') {
        // TRTC v5 methods resolve void on success and reject on failure. Never
        // replace these calls with a cosmetic selection or a guessed sink ID.
        if (kind === 'audioinput') await client.updateLocalAudio({ option: { microphoneId: id } })
        else if (kind === 'videoinput') await client.updateLocalVideo({ option: { cameraId: id } })
        else await tencent().setCurrentSpeaker(id)
      } else {
        const switched = await client.switchActiveDevice(kind, id)
        if (switched !== true) throw new Error('设备切换未成功，请重试')
      }
      guard(initial, current)
      commit(kind, id, selected)
      return selected
    } finally { busy = false }
  }
  return { capabilities, list, select }
}

export function desktopDeviceError(error) {
  const message = String(error?.message || '')
  if (/^(通话或账号已改变|上一项设备切换|当前浏览器暂不支持|请先开启摄像头|该设备已断开|设备切换未成功|设备列表未能加载)/.test(message)) return message
  if (/NotAllowed|Permission|Security/i.test(String(error?.name || ''))) return '浏览器未允许切换该设备，请检查设备权限'
  if (/NotFound|Overconstrained/i.test(String(error?.name || ''))) return '该设备不可用，请刷新后重新选择'
  return '设备切换失败，请检查连接后重试'
}
