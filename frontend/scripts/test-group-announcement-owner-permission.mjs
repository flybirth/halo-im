import assert from 'node:assert/strict'
import { canCurrentUserManageGroup, isCurrentGroupOwner } from '../utils/groupRole.mjs'

const ownerGroup = { groupID: 'group_fixture', ownerUserID: 'owner_fixture' }
assert.equal(isCurrentGroupOwner(ownerGroup, null, 'owner_fixture'), true, 'the authoritative group owner must remain recognized while member role data refreshes')
assert.equal(canCurrentUserManageGroup(ownerGroup, { roleLevel: 20 }, 'owner_fixture'), true, 'an owner must be able to edit announcements even with stale ordinary-member role data')
assert.equal(canCurrentUserManageGroup(ownerGroup, { roleLevel: 60 }, 'admin_fixture'), true, 'administrators must retain announcement editing permission')
assert.equal(canCurrentUserManageGroup(ownerGroup, { roleLevel: 20 }, 'member_fixture'), false, 'ordinary members must not edit announcements')

console.log('Group announcement owner permission tests: PASS')
