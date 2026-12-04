import assert from 'node:assert/strict'
import { hasProjectFeature, projectFeatures } from '../utils/projectFeatures.js'
import { DESKTOP_SECTIONS, desktopSection, desktopShortcut, visibleDesktopSections } from '../desktop/navigation.js'

assert.deepEqual(projectFeatures(null), { video_call: false, meeting: false, live: false })
assert.deepEqual(projectFeatures({}), { video_call: false, meeting: false, live: false })
assert.equal(hasProjectFeature({ features: { video_call: true, meeting: 0, live: 1 } }, 'video_call'), true)
assert.equal(hasProjectFeature({ features: { video_call: true, meeting: 0, live: 1 } }, 'meeting'), false)
assert.equal(hasProjectFeature({ features: { live: true } }, 'live'), true)

const licensed = visibleDesktopSections({ meeting: true, live: true })
assert.deepEqual(licensed.map(item => item.id), DESKTOP_SECTIONS.map(item => item.id))
assert.deepEqual(visibleDesktopSections({}).map(item => item.id), ['messages', 'contacts', 'discover', 'favorites', 'account'])
assert.equal(desktopSection('meetings', {}), 'messages')
assert.equal(desktopSection('live', { live: true }), 'live')
assert.equal(desktopShortcut({ altKey: true, key: '3', target: { tagName: 'DIV' } }, {}), '')
assert.equal(desktopShortcut({ altKey: true, key: '3', target: { tagName: 'DIV' } }, { meeting: true }), 'meetings')
assert.equal(desktopShortcut({ altKey: true, key: '1', target: { tagName: 'DIV' } }, {}), 'messages')

console.log('project feature frontend checks passed')
