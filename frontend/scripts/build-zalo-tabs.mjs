import fs from 'fs'
import path from 'path'
import sharp from 'sharp'

const outDir = '/Users/juno/im_hb/frontend/static/icons'
const size = 96

const icons = {
  message: {
    idle: `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 96 96">
      <path d="M24 27.5c0-4.7 3.8-8.5 8.5-8.5h31c4.7 0 8.5 3.8 8.5 8.5v27c0 4.7-3.8 8.5-8.5 8.5H47.2L33 70.8c-1.4 1.1-3.4-.1-3.2-1.9l1.1-7.4H32.5c-4.7 0-8.5-3.8-8.5-8.5z" fill="none" stroke="#8A8A8A" stroke-width="5.2" stroke-linejoin="round"/>
    </svg>`,
    active: `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 96 96">
      <path d="M24 27.5c0-4.7 3.8-8.5 8.5-8.5h31c4.7 0 8.5 3.8 8.5 8.5v27c0 4.7-3.8 8.5-8.5 8.5H47.2L33 70.8c-1.4 1.1-3.4-.1-3.2-1.9l1.1-7.4H32.5c-4.7 0-8.5-3.8-8.5-8.5z" fill="#0090FC"/>
    </svg>`,
  },
  contacts: {
    idle: `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 96 96">
      <circle cx="39" cy="34" r="11.5" fill="none" stroke="#8A8A8A" stroke-width="5.2"/>
      <path d="M21 70.5c1.8-12.4 10.2-18.5 18-18.5s16.2 6.1 18 18.5" fill="none" stroke="#8A8A8A" stroke-width="5.2" stroke-linecap="round"/>
      <circle cx="61.5" cy="32.5" r="8.5" fill="none" stroke="#8A8A8A" stroke-width="5.2"/>
      <path d="M58 54.2c6.4 1.2 12.6 6.2 14.6 16.3" fill="none" stroke="#8A8A8A" stroke-width="5.2" stroke-linecap="round"/>
    </svg>`,
    active: `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 96 96">
      <circle cx="39" cy="34" r="12" fill="#0090FC"/>
      <path d="M20.5 72c1.6-13.8 10.8-21 18.5-21s16.9 7.2 18.5 21z" fill="#0090FC"/>
      <circle cx="62" cy="32" r="9" fill="#0090FC"/>
      <path d="M57.2 53.4C64.2 55 71.4 60.6 73.8 72H57.8c-.4-7.2-2.6-13.2-6.6-17.4z" fill="#0090FC"/>
    </svg>`,
  },
  discover: {
    idle: `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 96 96">
      <circle cx="48" cy="48" r="26" fill="none" stroke="#8A8A8A" stroke-width="5.2"/>
      <path d="M39.2 56.8l4.6-17.4 17.4-4.6-4.6 17.4z" fill="none" stroke="#8A8A8A" stroke-width="5.2" stroke-linejoin="round"/>
      <circle cx="48" cy="48" r="3.2" fill="#8A8A8A"/>
    </svg>`,
    active: `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 96 96">
      <circle cx="48" cy="48" r="28" fill="#0090FC"/>
      <path d="M38.6 57.4l5.1-19.2 19.2-5.1-5.1 19.2z" fill="#fff"/>
      <circle cx="48" cy="48" r="3.4" fill="#0090FC"/>
    </svg>`,
  },
  profile: {
    idle: `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 96 96">
      <circle cx="48" cy="34" r="12.5" fill="none" stroke="#8A8A8A" stroke-width="5.2"/>
      <path d="M24 72.5c2.2-14.6 12.4-21.5 24-21.5s21.8 6.9 24 21.5" fill="none" stroke="#8A8A8A" stroke-width="5.2" stroke-linecap="round"/>
    </svg>`,
    active: `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 96 96">
      <circle cx="48" cy="34" r="13" fill="#0090FC"/>
      <path d="M23 73c2.4-15.8 13.4-23.5 25-23.5S70.6 57.2 73 73z" fill="#0090FC"/>
    </svg>`,
  },
}

const files = {
  message: ['reference-tab-message.png', 'reference-tab-message-active.png'],
  contacts: ['reference-tab-contacts.png', 'reference-tab-contacts-active.png'],
  discover: ['reference-tab-discover.png', 'reference-tab-discover-active.png'],
  profile: ['reference-tab-profile.png', 'reference-tab-profile-active.png'],
}

for (const [key, names] of Object.entries(files)) {
  await sharp(Buffer.from(icons[key].idle)).png().toFile(path.join(outDir, names[0]))
  await sharp(Buffer.from(icons[key].active)).png().toFile(path.join(outDir, names[1]))
}

console.log('wrote tab icons', Object.values(files).flat().join(', '))
