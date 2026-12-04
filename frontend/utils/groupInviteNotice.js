const STORAGE_KEY = 'LinkxPendingGroupInviteNoticesV1'
const KNOWN_GROUPS_PREFIX = 'LinkxKnownJoinedGroupsV1:'
const MAX_PENDING_NOTICES = 20

function readQueue() {
  try {
    const value = uni.getStorageSync(STORAGE_KEY)
    return Array.isArray(value) ? value.filter((item) => item?.groupID) : []
  } catch {
    return []
  }
}

function writeQueue(queue) {
  try { uni.setStorageSync(STORAGE_KEY, queue.slice(-MAX_PENDING_NOTICES)) } catch {}
}

function knownGroupsKey() {
  return KNOWN_GROUPS_PREFIX + String(uni.getStorageSync('IMUserID') || 'anonymous')
}

function readKnownGroups() {
  try {
    const value = uni.getStorageSync(knownGroupsKey())
    return Array.isArray(value) ? value.map(String) : []
  } catch {
    return []
  }
}

function writeKnownGroups(groupIDs) {
  try { uni.setStorageSync(knownGroupsKey(), [...new Set(groupIDs.map(String).filter(Boolean))]) } catch {}
}

export function enqueueGroupInviteNotice(group) {
  const data = group?.data || group || {}
  const groupID = String(data.groupID || '').trim()
  if (!groupID) return null
  const notice = {
    groupID,
    groupName: String(data.groupName || data.name || '新群聊'),
    faceURL: String(data.faceURL || ''),
    createdAt: Date.now(),
  }
  const queue = readQueue().filter((item) => item.groupID !== groupID)
  queue.push(notice)
  writeQueue(queue)
  writeKnownGroups([...readKnownGroups(), groupID])
  try { uni.$emit('linkx:group-invited', notice) } catch {}
  return notice
}

export function detectJoinedGroupInvites(groups = []) {
  const normalized = groups
    .map((group) => group?.groupInfo || group)
    .filter((group) => group?.groupID)
  const currentIDs = normalized.map((group) => String(group.groupID))
  const knownIDs = readKnownGroups()
  if (knownIDs.length === 0) {
    writeKnownGroups(currentIDs)
    return []
  }
  const known = new Set(knownIDs)
  const additions = normalized.filter((group) => !known.has(String(group.groupID)))
  additions.forEach(enqueueGroupInviteNotice)
  writeKnownGroups(currentIDs)
  return additions
}

export function getLatestGroupInviteNotice() {
  const queue = readQueue()
  return queue.length > 0 ? queue[queue.length - 1] : null
}

export function dismissGroupInviteNotice(groupID) {
  const target = String(groupID || '')
  writeQueue(readQueue().filter((item) => item.groupID !== target))
}
