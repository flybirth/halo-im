export function isCurrentGroupOwner(group, member, currentUserID) {
  const userID = String(currentUserID || '')
  if (!userID) return Number(member?.roleLevel || 0) === 100
  return String(group?.ownerUserID || '') === userID || Number(member?.roleLevel || 0) === 100
}

export function canCurrentUserManageGroup(group, member, currentUserID) {
  return isCurrentGroupOwner(group, member, currentUserID) || Number(member?.roleLevel || 0) >= 60
}
