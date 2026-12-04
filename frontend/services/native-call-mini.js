// App-level audio/fallback call mini window. NativeObj.View stays above every
// WebView while the media session remains owned by the global call store.
// Connected Android video uses the real TRTC mini renderer instead.

let miniView = null
let miniPayload = null
let suppressClickUntil = 0

function isAppRuntime() {
  // #ifdef APP-PLUS
  return true
  // #endif
  return false
}

function closeView(view) {
  if (!view) return
  try { view.hide() } catch {}
  try { view.close() } catch {}
}

export function hideNativeCallMini() {
  closeView(miniView)
  miniView = null
  miniPayload = null
  suppressClickUntil = 0
}

function eventPoint(event = {}) {
  return {
    x: Number(event.screenX ?? event.pageX ?? event.clientX ?? 0),
    y: Number(event.screenY ?? event.pageY ?? event.clientY ?? 0),
  }
}

function clamp(value, min, max) {
  return Math.min(Math.max(value, min), Math.max(min, max))
}

function attachDrag(view, metrics) {
  let drag = null
  const applyPosition = (left, top) => {
    metrics.left = clamp(left, 8, metrics.windowWidth - metrics.width - 8)
    metrics.top = clamp(top, metrics.minTop, metrics.windowHeight - metrics.height - 8)
    try { view.setStyle({ left: `${metrics.left}px`, top: `${metrics.top}px` }) } catch {}
  }
  try {
    view.addEventListener('touchstart', (event) => {
      const point = eventPoint(event)
      drag = { x: point.x, y: point.y, left: metrics.left, top: metrics.top, moved: false }
    }, false)
    view.addEventListener('touchmove', (event) => {
      if (!drag) return
      const point = eventPoint(event)
      const dx = point.x - drag.x
      const dy = point.y - drag.y
      if (Math.abs(dx) > 5 || Math.abs(dy) > 5) drag.moved = true
      applyPosition(drag.left + dx, drag.top + dy)
    }, false)
    view.addEventListener('touchend', () => {
      if (!drag) return
      if (drag.moved) {
        suppressClickUntil = Date.now() + 300
        const left = metrics.left + metrics.width / 2 < metrics.windowWidth / 2
          ? 8
          : metrics.windowWidth - metrics.width - 8
        applyPosition(left, metrics.top)
      }
      drag = null
    }, false)
  } catch (error) {
    console.info('[Call] native mini drag is unavailable in this base:', error)
  }
}

function drawMini(view, payload, width) {
  const callIcon = payload.video
    ? '_www/static/icons/reference-video.png'
    : '_www/static/icons/reference-phone.png'
  const tags = [
    {
      tag: 'rect',
      id: 'background',
      rectStyles: { color: 'rgba(10,24,52,0.98)', radius: '18px', borderColor: 'rgba(255,255,255,0.18)', borderWidth: '1px' },
      position: { top: '0px', left: '0px', width: '100%', height: '84px' },
    },
    {
      tag: 'img',
      id: 'call-icon',
      src: callIcon,
      position: { top: '18px', left: '14px', width: '48px', height: '48px' },
    },
    {
      tag: 'rect',
      id: 'active-indicator',
      rectStyles: { color: '#22C55E', radius: '5px', borderColor: '#0A1834', borderWidth: '2px' },
      position: { top: '54px', left: '52px', width: '10px', height: '10px' },
    },
    {
      tag: 'rect',
      id: 'hangup-background',
      rectStyles: { color: '#FF2D55', radius: '14px' },
      position: { top: '21px', left: `${width - 56}px`, width: '42px', height: '42px' },
    },
    {
      tag: 'img',
      id: 'hangup-icon',
      src: '_www/static/icons/reference-phone-hangup-white.png',
      position: { top: '31px', left: `${width - 46}px`, width: '22px', height: '22px' },
    },
  ]
  try {
    view.draw(tags)
  } catch (error) {
    // Older Android bases may not support one of the optional draw styles;
    // retain a touchable solid card rather than failing the mini action.
    try {
      view.drawRect('#0A1834', { top: '0px', left: '0px', width: '100%', height: '84px' }, 'background')
    } catch (fallbackError) {
      console.warn('[Call] native mini draw failed:', error, fallbackError)
    }
  }
}

export function showNativeCallMini({ name = '', video = false, status = '', onRestore, onHangup } = {}) {
  // #ifdef APP-PLUS
  if (!isAppRuntime() || typeof plus === 'undefined' || !plus.nativeObj?.View) return false
  hideNativeCallMini()
  try {
    const system = uni.getSystemInfoSync()
    const windowWidth = Number(system.windowWidth || 360)
    const windowHeight = Number(system.windowHeight || system.screenHeight || 720)
    const width = 132
    const height = 84
    const top = Math.max(12, Number(system.statusBarHeight || 0) + 8)
    const left = windowWidth - width - 12
    const payload = { name, video: Boolean(video), status }
    const view = new plus.nativeObj.View(`linkx-call-mini-${Date.now()}`, {
      position: 'absolute',
      left: `${left}px`,
      top: `${top}px`,
      width: `${width}px`,
      height: `${height}px`,
      backgroundColor: 'transparent',
    })
    miniView = view
    miniPayload = payload
    drawMini(view, payload, width)
    attachDrag(view, { left, top, width, height, windowWidth, windowHeight, minTop: top })
    view.addEventListener('click', (event) => {
      if (miniView !== view) return
      if (Date.now() < suppressClickUntil) return
      const x = Number(event?.clientX || 0)
      if (x >= width - 68) {
        hideNativeCallMini()
        try { onHangup?.() } catch (error) { console.warn('[Call] native mini hangup failed:', error) }
        return
      }
      hideNativeCallMini()
      try { onRestore?.() } catch (error) { console.warn('[Call] native mini restore failed:', error) }
    }, false)
    view.show()
    return true
  } catch (error) {
    console.warn('[Call] native mini creation failed:', error)
    hideNativeCallMini()
    return false
  }
  // #endif
  return false
}

export function updateNativeCallMini({ name, video, status } = {}) {
  // #ifdef APP-PLUS
  if (!miniView || !miniPayload || !isAppRuntime()) return
  if (name !== undefined) miniPayload.name = name
  if (video !== undefined) miniPayload.video = Boolean(video)
  if (status !== undefined) miniPayload.status = status
  try {
    const system = uni.getSystemInfoSync()
    const windowWidth = Number(system.windowWidth || 360)
    const width = 132
    drawMini(miniView, miniPayload, width)
  } catch (error) {
    console.warn('[Call] native mini update failed:', error)
  }
  // #endif
}
