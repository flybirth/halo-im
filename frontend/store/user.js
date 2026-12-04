import { defineStore } from 'pinia'
import { ref } from 'vue'
import { getProfile } from '../api/user.js'
import { getSelfUserInfo as sdkGetSelfUserInfo, getLoginUserIDSync } from '@/composables/useIMSDK.js'
import { getAuthSessionID, getIMUserID } from '../utils/storage.js'

export const useUserStore = defineStore('user', () => {
  const selfInfo = ref({})
  const isSyncing = ref(true)
  const syncProgress = ref(0)
  let profileEpoch = 0
  let profileRequest = 0
  let profileIdentity = ''

  async function getSelfInfo() {
    const owner = String(getIMUserID() || '')
    const session = String(getAuthSessionID() || '')
    if (!owner) return
    const identity = `${owner}|${session}`
    if (profileIdentity && profileIdentity !== identity) resetUserState()
    profileIdentity = identity
    const epoch = profileEpoch
    const requestID = ++profileRequest
    const current = () => epoch === profileEpoch && requestID === profileRequest
      && owner === String(getIMUserID() || '') && session === String(getAuthSessionID() || '')
    const cached = selfInfo.value?.userID === owner ? { ...selfInfo.value } : { userID: owner }
    const [imResult, profileResult] = await Promise.allSettled([
      String(getLoginUserIDSync() || '') === owner ? sdkGetSelfUserInfo() : Promise.reject(new Error('IM_SESSION_NOT_READY')),
      getProfile(),
    ])
    if (!current()) return
    const imInfo = imResult.status === 'fulfilled' ? imResult.value : null
    const imData = imInfo?.data || imInfo
    const sdkMatches = String(getLoginUserIDSync() || '') === owner && (!imInfo?.errCode || Number(imInfo.errCode) === 0)
      && imData && !Array.isArray(imData) && String(imData.userID || '') === owner
    const data = { ...cached, ...(sdkMatches ? imData : {}) }
    const businessResult = profileResult.status === 'fulfilled' ? profileResult.value : null
    const candidate = businessResult?.data
    const profile = businessResult?.code === 0 && candidate && !Array.isArray(candidate)
      && (!candidate.user_id || String(candidate.user_id) === owner) ? candidate : null
    if (profile) {
      Object.assign(data, {
        nickname: profile.nickname,
        faceURL: profile.avatar,
        email: profile.email,
        phone: profile.phone,
        status: profile.status,
        registration_no: profile.registration_no,
        registration_no_masked: profile.registration_no_masked,
        invite_code: profile.invite_code,
        gender: profile.gender,
        signature: profile.signature,
        birthday: profile.birthday,
        privacy: profile.privacy,
        avatar: profile.avatar,
        features: profile.features && typeof profile.features === 'object' ? profile.features : { video_call: false, meeting: false, live: false },
      })
    }
    selfInfo.value = data
  }

  function resetUserState() {
    profileEpoch += 1
    profileRequest += 1
    profileIdentity = ''
    selfInfo.value = {}
    isSyncing.value = false
    syncProgress.value = 0
  }

  return {
    selfInfo,
    isSyncing,
    syncProgress,
    getSelfInfo,
    resetUserState,
  }
})
