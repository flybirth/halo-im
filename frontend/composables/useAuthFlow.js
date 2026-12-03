import { readonly, ref } from 'vue'

const authInProgressState = ref(false)
const authSourceState = ref('')
let activeAuthPromise = null

export const authInProgress = readonly(authInProgressState)
export const authSource = readonly(authSourceState)

export function startAuthFlow(source, task) {
  if (activeAuthPromise) {
    return { started: false, promise: activeAuthPromise }
  }

  authInProgressState.value = true
  authSourceState.value = source

  const promise = Promise.resolve()
    .then(task)
    .finally(() => {
      if (activeAuthPromise !== promise) return
      activeAuthPromise = null
      authInProgressState.value = false
      authSourceState.value = ''
    })

  activeAuthPromise = promise
  return { started: true, promise }
}
