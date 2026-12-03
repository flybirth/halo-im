// #ifdef H5
import TRTC from 'trtc-sdk-v5'
// #endif

let webTRTC = null
// #ifdef H5
webTRTC = TRTC
// #endif

export default webTRTC

// App-Plus uses an IIFE build, so a normal dynamic import would ask Vite for
// an extra chunk. Keep the import opaque to the bundler for the iOS experiment.
export async function loadWebTRTC() {
  if (webTRTC) return webTRTC
  if (typeof document === 'undefined') throw new Error('当前页面没有 WebView DOM')
  const load = new Function('return import("trtc-sdk-v5")')
  const module = await load()
  return module.default || module
}
