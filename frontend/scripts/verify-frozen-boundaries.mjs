import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { existsSync, readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const manifest = JSON.parse(readFileSync(path.join(root, 'scripts/frozen-boundaries.json'), 'utf8'))
const sha256 = (value) => createHash('sha256').update(value).digest('hex')
const normalize = (value) => value.replace(/\r\n/g, '\n')

for (const [relative, expected] of Object.entries(manifest.fullFiles)) {
  const actual = sha256(readFileSync(path.join(root, relative)))
  assert.equal(actual, expected, `frozen behavior file changed: ${relative}`)
}

for (const [relative, expected] of Object.entries(manifest.vueScriptBlocks)) {
  const source = readFileSync(path.join(root, relative), 'utf8')
  const blocks = [...source.matchAll(/<script(?:\s[^>]*)?>(.*?)<\/script>/gis)].map((match) => match[1])
  const actual = sha256(normalize(blocks.join('\n')))
  assert.equal(actual, expected, `frozen Vue script block changed: ${relative}`)
}

for (const relative of Object.keys(manifest.deletedFullFiles || {})) {
  assert.equal(existsSync(path.join(root, relative)), false, `retired behavior file returned: ${relative}`)
}

for (const relative of Object.keys(manifest.deletedVueScriptBlocks || {})) {
  assert.equal(existsSync(path.join(root, relative)), false, `retired Vue behavior file returned: ${relative}`)
}

console.log(`Frozen boundaries: PASS (${Object.keys(manifest.fullFiles).length} files, ${Object.keys(manifest.vueScriptBlocks).length} Vue scripts, ${Object.keys(manifest.deletedFullFiles || {}).length + Object.keys(manifest.deletedVueScriptBlocks || {}).length} retired files)`)
