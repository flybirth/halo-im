import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const browser = fs.readFileSync(path.join(root, 'pages/discover/browser/index.vue'), 'utf8')
const discover = fs.readFileSync(path.join(root, 'pages/discover/index/index.vue'), 'utf8')
const article = fs.readFileSync(path.join(root, 'pages/discover/article/index.vue'), 'utf8')

assert.match(browser, /statusBarHeight \|\| systemInfo\?\.safeArea\?\.top/)
assert.match(browser, /--browser-status-bar-height/)
assert.match(browser, /:webview-styles="webviewStyles"/)
assert.match(browser, /top: `\$\{statusBarHeight \+ 60\}px`/)
assert.doesNotMatch(discover, /--browser-status-bar-height/)
assert.doesNotMatch(article, /--browser-status-bar-height/)

console.log('browser status bar isolation contract passed')
