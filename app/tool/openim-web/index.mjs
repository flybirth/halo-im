import { CbEvents, getSDK, LoginStatus } from '@openim/client-sdk'
import { createBridge } from './bridge.mjs'

globalThis.haloOpenIMRequest = createBridge({
  makeSdk: getSDK,
  events: CbEvents,
  loggedOut: LoginStatus.Logout,
  storage: {
    getItem: key => {
      try { return globalThis.localStorage.getItem(key) } catch (_) { return null }
    },
    setItem: (key, value) => globalThis.localStorage.setItem(key, value),
    removeItem: key => globalThis.localStorage.removeItem(key),
  },
  emit: event => globalThis.haloOpenIMEvent?.(JSON.stringify(event)),
})
