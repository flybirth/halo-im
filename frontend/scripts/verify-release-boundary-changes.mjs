import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { existsSync, readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const baseline = JSON.parse(readFileSync(path.join(root, 'scripts/frozen-boundaries.json'), 'utf8'))
const allowlist = JSON.parse(readFileSync(path.join(root, 'scripts/release-hardening-boundary-changes.json'), 'utf8'))
const sha256 = (value) => createHash('sha256').update(value).digest('hex')
const normalize = (value) => value.replace(/\r\n/g, '\n')
const vueScriptHash = (relative) => {
  const source = readFileSync(path.join(root, relative), 'utf8')
  const blocks = [...source.matchAll(/<script(?:\s[^>]*)?>(.*?)<\/script>/gis)].map((match) => match[1])
  return sha256(normalize(blocks.join('\n')))
}

const observedFullChanges = []
for (const [relative, expected] of Object.entries(baseline.fullFiles)) {
  const actual = sha256(readFileSync(path.join(root, relative)))
  if (actual !== expected) observedFullChanges.push(relative)
}
const observedVueChanges = []
for (const [relative, expected] of Object.entries(baseline.vueScriptBlocks)) {
  const actual = vueScriptHash(relative)
  if (actual !== expected) observedVueChanges.push(relative)
}

const deletedFullFiles = baseline.deletedFullFiles || {}
const deletedVueScriptBlocks = baseline.deletedVueScriptBlocks || {}
const reviewedDeletedFullFiles = allowlist.deletedFullFiles || {}
const reviewedDeletedVueScriptBlocks = allowlist.deletedVueScriptBlocks || {}

assert.deepEqual(observedFullChanges.sort(), Object.keys(allowlist.fullFiles).sort(), 'full-file changes must exactly match the reviewed release allowlist')
assert.deepEqual(observedVueChanges.sort(), Object.keys(allowlist.vueScriptBlocks).sort(), 'Vue script changes must exactly match the reviewed release allowlist')
assert.deepEqual(Object.keys(deletedFullFiles).sort(), Object.keys(reviewedDeletedFullFiles).sort(), 'deleted full files must exactly match the reviewed deletion allowlist')
assert.deepEqual(Object.keys(deletedVueScriptBlocks).sort(), Object.keys(reviewedDeletedVueScriptBlocks).sort(), 'deleted Vue scripts must exactly match the reviewed deletion allowlist')

for (const [relative, change] of Object.entries(allowlist.fullFiles)) {
  assert.equal(baseline.fullFiles[relative], change.oldSha256, `recorded old full-file hash must match baseline: ${relative}`)
  assert.equal(sha256(readFileSync(path.join(root, relative))), change.newSha256, `current full-file hash must match reviewed value: ${relative}`)
  assert.ok(change.reason, `release change requires a reason: ${relative}`)
}
for (const [relative, change] of Object.entries(allowlist.vueScriptBlocks)) {
  assert.equal(baseline.vueScriptBlocks[relative], change.oldSha256, `recorded old Vue script hash must match baseline: ${relative}`)
  assert.equal(vueScriptHash(relative), change.newSha256, `current Vue script hash must match reviewed value: ${relative}`)
  assert.ok(change.reason, `release change requires a reason: ${relative}`)
}
for (const [relative, change] of Object.entries(reviewedDeletedFullFiles)) {
  assert.equal(deletedFullFiles[relative], change.oldSha256, `recorded deleted full-file hash must match baseline: ${relative}`)
  assert.equal(existsSync(path.join(root, relative)), false, `reviewed deleted full file must remain absent: ${relative}`)
  assert.ok(change.reason, `release deletion requires a reason: ${relative}`)
}
for (const [relative, change] of Object.entries(reviewedDeletedVueScriptBlocks)) {
  assert.equal(deletedVueScriptBlocks[relative], change.oldSha256, `recorded deleted Vue script hash must match baseline: ${relative}`)
  assert.equal(existsSync(path.join(root, relative)), false, `reviewed deleted Vue file must remain absent: ${relative}`)
  assert.ok(change.reason, `release deletion requires a reason: ${relative}`)
}

console.log(`Release boundary allowlist: PASS (${observedFullChanges.length} full files, ${observedVueChanges.length} Vue scripts, ${Object.keys(deletedFullFiles).length + Object.keys(deletedVueScriptBlocks).length} reviewed deletions)`)
