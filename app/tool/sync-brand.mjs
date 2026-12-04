// Mechanically resize the existing official brand; no new logo or external asset.
import { createRequire } from 'node:module';
import { readFile, copyFile, mkdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const legacy = path.dirname(root);
const require = createRequire(path.join(legacy, 'package.json'));
const sharp = require('sharp');
const source = path.join(legacy, 'static/images/linkx-app-icon.png');
for (const sound of ['linkx-call.wav', 'linkx-message.wav']) {
  await copyFile(path.join(legacy, 'nativeResources/ios/Resources', sound), path.join(root, 'ios/Runner', sound));
}
await mkdir(path.join(root, 'android/app/src/main/res/raw'), { recursive: true });
await copyFile(path.join(legacy, 'uni_modules/Linkx-KeepAlive/utssdk/app-android/res/raw/linkx_call_ringtone.wav'), path.join(root, 'android/app/src/main/res/raw/linkx_call_ringtone.wav'));
await copyFile(path.join(legacy, 'static/images/linkx-logo.png'), path.join(root, 'assets/brand/linkx-logo.png'));
for (const [density, size] of Object.entries({ mdpi: 48, hdpi: 72, xhdpi: 96, xxhdpi: 144, xxxhdpi: 192 })) {
  await sharp(source).resize(size, size).flatten({ background: '#ffffff' }).png()
    .toFile(path.join(root, `android/app/src/main/res/mipmap-${density}/ic_launcher.png`));
}
const ios = path.join(root, 'ios/Runner/Assets.xcassets/AppIcon.appiconset');
const contents = JSON.parse(await readFile(path.join(ios, 'Contents.json'), 'utf8'));
for (const icon of contents.images) {
  const size = Math.round(parseFloat(icon.size) * parseFloat(icon.scale));
  await sharp(source).resize(size, size).flatten({ background: '#ffffff' }).png().toFile(path.join(ios, icon.filename));
}
console.log('Official LINKX logo and Android/iOS launcher icons synchronized.');
