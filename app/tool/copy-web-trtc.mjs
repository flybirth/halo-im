import { createHash } from 'node:crypto'
import { copyFileSync, existsSync, mkdtempSync, readFileSync, realpathSync, rmSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const app = fileURLToPath(new URL('../', import.meta.url))
const dist = path.join(app, 'build', 'web')
if (!existsSync(path.join(dist, 'main.dart.js'))) throw new Error('Build Flutter Web first')
const sdk = {
  version: '5.20.1',
  integrity: 'sha512-/bEBFdJKt0I37aXuMSMVs5gPwelm8UWZJmh+YvXwPz2Ny7vdoD3wo6DgCPMRokdt/S97+r5JEnYU3CcM11Mtbg==',
}
const tempRoot = realpathSync(tmpdir())
const temp = mkdtempSync(path.join(tempRoot, 'halo-trtc-'))
try {
  const npm = process.platform === 'win32' ? 'cmd.exe' : 'npm'
  const args = process.platform === 'win32' ? ['/d', '/c', 'npm'] : []
  const [archive] = JSON.parse(execFileSync(npm, [...args, 'pack', `trtc-sdk-v5@${sdk.version}`, '--json'], { cwd: temp }))
  const filename = path.join(temp, path.basename(archive.filename))
  const integrity = 'sha512-' + createHash('sha512').update(readFileSync(filename)).digest('base64')
  if (integrity !== sdk.integrity) throw new Error('TRTC Web SDK integrity mismatch')
  execFileSync('tar', ['-xzf', filename, 'package/trtc.js'], { cwd: temp })
  copyFileSync(path.join(temp, 'package', 'trtc.js'), path.join(dist, 'trtc.js'))
} finally {
  if (path.dirname(temp) === tempRoot) rmSync(temp, { recursive: true, force: true })
}
