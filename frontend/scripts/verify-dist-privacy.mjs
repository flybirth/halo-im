import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'

const root = process.cwd()
const dist = path.join(root, 'dist/build/h5')
const indexFile = path.join(dist, 'index.html')
assert.ok(fs.existsSync(indexFile), 'production index.html is missing')

const files = []
const visit = (directory) => {
  for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
    const absolute = path.join(directory, entry.name)
    if (entry.isDirectory()) visit(absolute)
    else files.push(absolute)
  }
}
visit(dist)

const jsFiles = files.filter((file) => file.endsWith('.js'))
assert.ok(jsFiles.length > 0, 'production JavaScript is missing')
const javascript = jsFiles.map((file) => fs.readFileSync(file, 'utf8')).join('\n')
const html = fs.readFileSync(indexFile, 'utf8')

assert.equal(
  (javascript.match(/console\s*\.\s*(?:log|warn|error|debug|info)\s*\(/gi) || []).length,
  0,
  'production JavaScript must not contain direct console calls',
)
assert.equal(
  (javascript.match(/(?<![\w$])debugger\s*;/g) || []).length,
  0,
  'production JavaScript must not contain debugger statements',
)

const forbiddenTestMarkers = [
  '快捷测试',
  'testAccounts',
  'testAccountPassword',
  'loginWithTestAccount',
  'activeTestAccount',
  'test-account-',
]
for (const marker of forbiddenTestMarkers) {
  assert.ok(!javascript.includes(marker), `production JavaScript contains forbidden test shortcut marker: ${marker}`)
  assert.ok(!html.includes(marker), `production HTML contains forbidden test shortcut marker: ${marker}`)
}

const forbiddenArtifacts = files.filter((file) => {
  const relative = path.relative(dist, file).replaceAll('\\', '/').toLowerCase()
  return relative.endsWith('.map')
    || relative.endsWith('.pem')
    || relative.endsWith('.key')
    || relative.endsWith('.env')
    || relative.includes('/.env')
})
assert.deepEqual(forbiddenArtifacts, [], 'production dist contains source maps or sensitive files')
assert.ok(!javascript.includes('sourceMappingURL='), 'production JavaScript must not reference source maps')
assert.match(html, /<title>LINKX<\/title>/, 'production title must be LINKX')
assert.match(html, /viewport-fit=cover/, 'production viewport must support safe areas')

console.log(`Production dist privacy: PASS (${files.length} files, ${jsFiles.length} JavaScript files)`)
