import assert from 'node:assert/strict'
import { resolveGroupManageRoleState } from '../utils/groupManagePermission.mjs'

const groupID = 'group_fixture'
const refreshSequence = [
  resolveGroupManageRoleState(100, groupID, groupID),
  resolveGroupManageRoleState(null, groupID, groupID),
  resolveGroupManageRoleState(100, groupID, groupID),
]

assert.deepEqual(refreshSequence, ['ready', 'loading', 'ready'], 'an owner role refresh must recover after its temporary empty state')
assert.equal(resolveGroupManageRoleState(60, groupID, groupID), 'ready', 'administrators must retain group management access')
assert.equal(resolveGroupManageRoleState(20, groupID, groupID), 'forbidden', 'confirmed ordinary members must lose group management access')
assert.equal(resolveGroupManageRoleState(100, 'other_group', groupID), 'forbidden', 'a role from another group must fail closed')

console.log('Group management role refresh tests: PASS')
