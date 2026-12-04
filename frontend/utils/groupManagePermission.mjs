export function resolveGroupManageRoleState(roleLevel, groupID, activeGroupID) {
  if (!activeGroupID || !groupID || roleLevel === null || roleLevel === undefined) return 'loading'
  if (groupID !== activeGroupID || Number(roleLevel) < 60) return 'forbidden'
  return 'ready'
}
