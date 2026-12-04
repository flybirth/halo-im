import { hideNativeCallMini } from './native-call-mini.js'

let miniView = null
let suppressClickUntil = 0

function closeView(view) {
  if (!view) return
  try { view.hide() } catch {}
  try { view.close() } catch {}
}

export function hideNativeMeetingMini() {
  closeView(miniView)
  miniView = null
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
    console.info('[Meeting] native mini drag is unavailable:', error)
  }
}

function drawMini(view, payload, width) {
  const title = String(payload.title || '会议').slice(0, 10)
  const code = String(payload.code || '')
  const tags = [
    {
      tag: 'rect',
      id: 'background',
      rectStyles: { color: '#FFFFFF', radius: '18px', borderColor: '#E6E8EC', borderWidth: '1px' },
      position: { top: '0px', left: '0px', width: '100%', height: '72px' },
    },
    {
      tag: 'font',
      id: 'title',
      text: title,
      textStyles: { size: '13px', color: '#1C1C1E', weight: 'bold', overflow: 'ellipsis' },
      position: { top: '12px', left: '14px', width: `${width - 70}px`, height: '20px' },
    },
    {
      tag: 'font',
      id: 'code',
      text: code ? `会议号 ${code}` : '会议进行中',
      textStyles: { size: '11px', color: '#8B919A' },
      position: { top: '36px', left: '14px', width: `${width - 70}px`, height: '18px' },
    },
    {
      tag: 'rect',
      id: 'hangup-background',
      rectStyles: { color: '#FF3B30', radius: '12px' },
      position: { top: '16px', left: `${width - 52}px`, width: '36px', height: '36px' },
    },
  ]
  try {
    view.draw(tags)
  } catch (error) {
    try {
      view.drawRect('#FFFFFF', { top: '0px', left: '0px', width: '100%', height: '72px' }, 'background')
    } catch (fallbackError) {
      console.warn('[Meeting] native mini draw failed:', error, fallbackError)
    }
  }
}

export function showNativeMeetingMini({ title = '会议', code = '', onRestore, onHangup } = {}) {
  // #ifdef APP-PLUS
  if (typeof plus === 'undefined' || !plus.nativeObj?.View) return false
  hideNativeCallMini()
  hideNativeMeetingMini()
  try {
    const system = uni.getSystemInfoSync()
    const windowWidth = Number(system.windowWidth || 360)
    const windowHeight = Number(system.windowHeight || system.screenHeight || 720)
    const width = 168
    const height = 72
    const top = Math.max(12, Number(system.statusBarHeight || 0) + 8)
    const left = windowWidth - width - 12
    const payload = { title, code }
    const view = new plus.nativeObj.View(`linkx-meeting-mini-${Date.now()}`, {
      position: 'absolute',
      left: `${left}px`,
      top: `${top}px`,
      width: `${width}px`,
      height: `${height}px`,
      backgroundColor: 'transparent',
    })
    miniView = view
    suppressClickUntil = Date.now() + 800
    drawMini(view, payload, width)
    attachDrag(view, { left, top, width, height, windowWidth, windowHeight, minTop: top })
    view.addEventListener('click', () => {
      if (miniView !== view) return
      if (Date.now() < suppressClickUntil) return
      try { onRestore?.() } catch (error) { console.warn('[Meeting] mini restore failed:', error) }
    }, false)
    view.show()
    return true
  } catch (error) {
    console.warn('[Meeting] native mini creation failed:', error)
    hideNativeMeetingMini()
    return false
  }
  // #endif
  return false
}
