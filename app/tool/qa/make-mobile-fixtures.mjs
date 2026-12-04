import { mkdirSync, writeFileSync } from 'node:fs'
import { randomBytes, createHash } from 'node:crypto'
import { fileURLToPath } from 'node:url'
import path from 'node:path'

const output = fileURLToPath(new URL('../../build/qa-20261020/fixtures/', import.meta.url))
mkdirSync(output, { recursive: true })
const run = `20261020-${Date.now()}`
const profile = process.argv[2] || 'small'
if (!['small', 'large'].includes(profile)) throw new Error('UNKNOWN_FIXTURE_PROFILE')
const sizes = profile === 'large' ? [1048576, 10485760] : [1024, 262144]
const files = sizes.map(bytes => {
  const name = `LINKX-QA-${run}-${bytes}.bin`
  const location = path.join(output, name)
  const content = randomBytes(bytes)
  writeFileSync(location, content, { flag: 'wx' })
  return { name, bytes, sha256: createHash('sha256').update(content).digest('hex'), path: location }
})
const manifest = { run, text: `LINKX-QA-${run}`, files }
const destination = path.join(output, `${run}.json`)
writeFileSync(destination, JSON.stringify(manifest, null, 2), { flag: 'wx' })
console.log(JSON.stringify({ manifest: destination, run, files: files.length, syntheticOnly: true }))
