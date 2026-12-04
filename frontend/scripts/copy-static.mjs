import { cpSync, existsSync, mkdirSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import path from 'node:path'

const projectRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const source = path.join(projectRoot, 'static')
const target = path.join(projectRoot, 'dist', 'build', 'h5', 'static')

if (existsSync(source)) {
  mkdirSync(target, { recursive: true })
  cpSync(source, target, { recursive: true })
}
