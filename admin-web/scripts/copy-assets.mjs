import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(import.meta.dirname, '../..')
const destination = path.join(root, 'admin-web/public/static')
fs.mkdirSync(destination, { recursive: true })
fs.cpSync(path.join(root, 'frontend/static/fonts'), path.join(destination, 'fonts'), { recursive: true })
// The generated font styles live in styles/, not static/fonts/. Include them
// with admin-local font URLs so the separate admin hostname can load them too.
for (const filename of ['noto-sans-sc.css', 'chakra-petch.css']) {
  const css = fs.readFileSync(path.join(root, 'frontend/styles', filename), 'utf8')
  fs.writeFileSync(path.join(destination, 'fonts', filename), css.replaceAll('/static/fonts/', './'))
}
fs.mkdirSync(path.join(destination, 'images'), { recursive: true })
fs.copyFileSync(path.join(root, 'frontend/static/images/linkx-mark-vector.svg'), path.join(destination, 'images/linkx-mark-vector.svg'))
