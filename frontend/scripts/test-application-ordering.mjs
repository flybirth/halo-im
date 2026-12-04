import assert from 'node:assert/strict'
import { applicationTimestamp, compareApplications } from '../utils/application.mjs'

const oldUserCreationTime = 1723881600000
const latestRequestTime = 1787198580000
const earlierRequestTimeSeconds = 1787198400

const latestPending = { userID: '6', createTime: oldUserCreationTime, reqTime: latestRequestTime, handleResult: 0 }
const earlierPending = { userID: '5', createTime: oldUserCreationTime, reqTime: earlierRequestTimeSeconds, handleResult: 0 }
const newerResolved = { userID: '7', createTime: 1787198700000, reqTime: 1787198700000, handleResult: -1 }

assert.equal(applicationTimestamp(latestPending, 'group'), latestRequestTime, 'group applications must display their request time, not the applicant account creation time')
assert.equal(applicationTimestamp(earlierPending, 'group'), earlierRequestTimeSeconds * 1000, 'group request timestamps must normalize seconds to milliseconds')
assert.deepEqual(
  [earlierPending, newerResolved, latestPending].sort((left, right) => compareApplications(left, right, 'group')).map((item) => item.userID),
  ['6', '5', '7'],
  'pending applications must come first, with each status ordered newest first',
)

console.log('Application time and ordering tests: PASS')
