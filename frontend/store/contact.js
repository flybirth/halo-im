import { defineStore } from 'pinia'
import { ref } from 'vue'
import {
  getFriendList as sdkGetFriendList,
  getBlackList as sdkGetBlackList,
  getJoinedGroupList as sdkGetJoinedGroupList,
  getFriendApplicationListAsRecipient as sdkGetFriendApplicationListAsRecipient,
  getFriendApplicationListAsApplicant as sdkGetFriendApplicationListAsApplicant,
  getGroupApplicationListAsRecipient as sdkGetGroupApplicationListAsRecipient,
  getGroupApplicationListAsApplicant as sdkGetGroupApplicationListAsApplicant,
  getLoginUserIDSync,
} from '@/composables/useIMSDK.js'
import { getAuthSessionID, getIMUserID, getHiddenCustomerServiceUserIDs } from '../utils/storage.js'
import { updateContactApplicationBadge } from '../utils/appBadge.js'

export const useContactStore = defineStore('contact', () => {
  const friendList = ref([])
  const blackList = ref([])
  const groupList = ref([])
  const recvFriendApplications = ref([])
  const sentFriendApplications = ref([])
  const recvGroupApplications = ref([])
  const sentGroupApplications = ref([])
  const resolvedGroupApplicationResults = new Map()
  let contactEpoch = 0
  let contactIdentity = ''
  const requests = new Map()

  function capture(resource) {
    const owner = String(getIMUserID() || '')
    const session = String(getAuthSessionID() || '')
    const identity = `${owner}|${session}`
    if (contactIdentity && contactIdentity !== identity) resetContactState()
    contactIdentity = identity
    const epoch = contactEpoch
    const requestID = (requests.get(resource) || 0) + 1
    requests.set(resource, requestID)
    return () => Boolean(owner) && owner === String(getIMUserID() || '')
      && session === String(getAuthSessionID() || '') && owner === String(getLoginUserIDSync() || '')
      && epoch === contactEpoch && requestID === requests.get(resource)
  }
  function invalidate(resource) { requests.set(resource, (requests.get(resource) || 0) + 1) }
  function snapshot(response) {
    if (response?.errCode !== undefined && Number(response.errCode) !== 0) throw new Error('CONTACT_SNAPSHOT_FAILED')
    const data = response?.data ?? response
    if (!Array.isArray(data) || data.some((item) => !item || typeof item !== 'object')) throw new Error('CONTACT_SNAPSHOT_INVALID')
    return data
  }

  // === 好友 ===
  async function getFriendList() {
    const current = capture('friends')
    if (!current()) return
    try {
      const res = await sdkGetFriendList()
      if (!current()) return
      const data = snapshot(res)
      friendList.value = data.map((item) => item.friendInfo || item).filter((item) => !isCustomerServiceFriend(item))
    } catch {}
  }

  function pushNewFriend(friend) {
    invalidate('friends')
    if (isCustomerServiceFriend(friend)) return
    const idx = friendList.value.findIndex(
      (f) => f.friendUserID === friend.friendUserID || f.userID === friend.userID
    )
    if (idx === -1) {
      friendList.value = [...friendList.value, friend]
    }
  }

  function isCustomerServiceFriend(friend) {
    const userID = friend?.friendUserID || friend?.userID || ''
    return userID !== '' && getHiddenCustomerServiceUserIDs().includes(userID)
  }

  function removeFriend(userID) {
    invalidate('friends')
    friendList.value = friendList.value.filter(
      (f) => f.friendUserID !== userID && f.userID !== userID
    )
  }

  function updateFriendInfo(friend) {
    invalidate('friends')
    const idx = friendList.value.findIndex(
      (f) => f.friendUserID === friend.friendUserID || f.userID === friend.userID
    )
    if (idx > -1) {
      friendList.value[idx] = { ...friendList.value[idx], ...friend }
      friendList.value = [...friendList.value]
    }
  }

  // === 黑名单 ===
  async function getBlackList() {
    const current = capture('blacklist')
    if (!current()) return
    try {
      const res = await sdkGetBlackList()
      if (!current()) return
      blackList.value = snapshot(res)
    } catch {}
  }

  function pushBlack(black) {
    invalidate('blacklist')
    const exists = blackList.value.find((b) => b.userID === black.userID)
    if (!exists) {
      blackList.value = [...blackList.value, black]
    }
  }

  function removeBlack(userID) {
    invalidate('blacklist')
    blackList.value = blackList.value.filter((b) => b.userID !== userID)
  }

  // === 群组 ===
  async function getGroupList() {
    const current = capture('groups')
    if (!current()) return
    try {
      const res = await sdkGetJoinedGroupList()
      if (!current()) return
      groupList.value = snapshot(res)
    } catch {}
  }

  function pushGroup(group) {
    invalidate('groups')
    const idx = groupList.value.findIndex((g) => g.groupID === group.groupID)
    if (idx === -1) {
      groupList.value = [...groupList.value, group]
    }
  }

  function removeGroup(groupID) {
    invalidate('groups')
    groupList.value = groupList.value.filter((g) => g.groupID !== groupID)
  }

  function updateGroupInfo(group) {
    invalidate('groups')
    const idx = groupList.value.findIndex((g) => g.groupID === group.groupID)
    if (idx > -1) {
      groupList.value[idx] = { ...groupList.value[idx], ...group }
      groupList.value = [...groupList.value]
    }
  }

  // === 好友申请 ===
  async function getFriendApplicationList() {
    const current = capture('friendApplications')
    if (!current()) return
    const [recvRes, sentRes] = await Promise.all([
      sdkGetFriendApplicationListAsRecipient(), sdkGetFriendApplicationListAsApplicant(),
    ])
    if (!current()) return
    const recvData = snapshot(recvRes); const sentData = snapshot(sentRes)
    recvFriendApplications.value = recvData
    sentFriendApplications.value = sentData
    syncApplicationBadge()
  }

  function pushFriendApplication(app, direction = 'received') {
    invalidate('friendApplications')
    const target = direction === 'sent' ? sentFriendApplications : recvFriendApplications
    upsertApplication(target, app, (item) => `${item.fromUserID || ''}_${item.toUserID || ''}`)
    syncApplicationBadge()
  }

  function removeFriendApplication(userID) {
    invalidate('friendApplications')
    recvFriendApplications.value = recvFriendApplications.value.filter(
      (app) => app.fromUserID !== userID
    )
    syncApplicationBadge()
  }

  // === 群申请 ===
  async function getGroupApplicationList() {
    const current = capture('groupApplications')
    if (!current()) return
    const [recvRes, sentRes] = await Promise.all([
      sdkGetGroupApplicationListAsRecipient(),
      sdkGetGroupApplicationListAsApplicant(),
    ])
    if (!current()) return
    const recvData = snapshot(recvRes)
    const sentData = snapshot(sentRes)
    recvGroupApplications.value = mergeReceivedGroupApplications(recvData)
    sentGroupApplications.value = sentData
    syncApplicationBadge()
    return {
      received: recvGroupApplications.value,
      sent: sentGroupApplications.value,
    }
  }

  function pushGroupApplication(app, direction = 'received') {
    invalidate('groupApplications')
    const target = direction === 'sent' ? sentGroupApplications : recvGroupApplications
    if (direction === 'received' && Number(app?.handleResult) !== 0) {
      resolvedGroupApplicationResults.set(applicationIdentity(app), Number(app.handleResult))
    }
    upsertApplication(target, app, applicationIdentity)
    syncApplicationBadge()
  }

  function applicationIdentity(item) {
    const requestID = item?.requestID || item?.requestId || item?.uuid || item?.id || ''
    if (requestID) return String(requestID)
    const requestTime = item?.reqTime || item?.createTime || 0
    return `${item?.groupID || ''}_${item?.userID || ''}_${requestTime}`
  }

  function mergeReceivedGroupApplications(applications) {
    return applications.map((application) => {
      const identity = applicationIdentity(application)
      const remoteResult = Number(application?.handleResult || 0)
      if (remoteResult !== 0) {
        resolvedGroupApplicationResults.set(identity, remoteResult)
        return application
      }
      const localResult = resolvedGroupApplicationResults.get(identity)
      return localResult ? { ...application, handleResult: localResult } : application
    })
  }

  function resolveGroupApplication(app, handleResult) {
    invalidate('groupApplications')
    const identity = applicationIdentity(app)
    resolvedGroupApplicationResults.set(identity, Number(handleResult))
    const index = recvGroupApplications.value.findIndex((item) => applicationIdentity(item) === identity)
    if (index < 0) return
    const updated = {
      ...recvGroupApplications.value[index],
      handleResult: Number(handleResult),
    }
    recvGroupApplications.value = [
      updated,
      ...recvGroupApplications.value.filter((_, itemIndex) => itemIndex !== index),
    ]
    syncApplicationBadge()
  }

  function syncApplicationBadge() {
    const pendingFriendCount = recvFriendApplications.value.filter((item) => Number(item?.handleResult) === 0).length
    const pendingGroupCount = recvGroupApplications.value.filter((item) => Number(item?.handleResult) === 0).length
    updateContactApplicationBadge(pendingFriendCount + pendingGroupCount)
  }

  function upsertApplication(target, app, keyBuilder) {
    if (!app || typeof app !== 'object') return
    const key = keyBuilder(app)
    const idx = target.value.findIndex((item) => keyBuilder(item) === key)
    if (idx === -1) {
      target.value = [app, ...target.value]
      return
    }
    const updated = { ...target.value[idx], ...app }
    target.value = [updated, ...target.value.filter((_, index) => index !== idx)]
  }

  // === 初始化所有联系人数据 ===
  async function initContactData() {
    await Promise.allSettled([
      getFriendList(),
      getBlackList(),
      getGroupList(),
      getFriendApplicationList(),
      getGroupApplicationList(),
    ])
  }

  function resetContactState() {
    contactEpoch += 1
    contactIdentity = ''
    requests.clear()
    friendList.value = []
    blackList.value = []
    groupList.value = []
    recvFriendApplications.value = []
    sentFriendApplications.value = []
    recvGroupApplications.value = []
    sentGroupApplications.value = []
    resolvedGroupApplicationResults.clear()
    updateContactApplicationBadge(0)
  }

  return {
    friendList,
    blackList,
    groupList,
    recvFriendApplications,
    sentFriendApplications,
    recvGroupApplications,
    sentGroupApplications,
    getFriendList,
    pushNewFriend,
    removeFriend,
    updateFriendInfo,
    getBlackList,
    pushBlack,
    removeBlack,
    getGroupList,
    pushGroup,
    removeGroup,
    updateGroupInfo,
    getFriendApplicationList,
    pushFriendApplication,
    removeFriendApplication,
    getGroupApplicationList,
    pushGroupApplication,
    applicationIdentity,
    resolveGroupApplication,
    initContactData,
    resetContactState,
  }
})
