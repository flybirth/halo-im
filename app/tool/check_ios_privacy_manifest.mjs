// Source guard only: no signed-archive inspection, SDK privacy audit or store
// acceptance is implied. Own UserDefaults reasons are defined by Apple:
// https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const project = read('ios/Runner.xcodeproj/project.pbxproj');
const runner = read('ios/Runner/PrivacyInfo.xcprivacy');
const extension = read('ios/ScreenShare/PrivacyInfo.xcprivacy');
const object = id => {
  const matches = [...project.matchAll(new RegExp(`^\\s*${id}(?: /\\*[^\\n]*?\\*/)? = \\{(\\s*isa = [\\s\\S]*?)\\};`, 'gm'))];
  assert.equal(matches.length, 1, `${id} must have exactly one object definition`);
  return matches[0][1];
};
const values = (xml, tag) => [...xml.matchAll(new RegExp(`<${tag}>([^<]+)</${tag}>`, 'g'))].map(match => match[1]);

test('Runner declares only its app-local and App Group UserDefaults reasons', () => {
  assert.deepEqual(values(runner, 'string'), [
    'NSPrivacyAccessedAPICategoryUserDefaults', 'CA92.1', '1C8F.1',
  ]);
  for (const source of ['LinkxNotifications.swift', 'LinkxCallKit.swift']) {
    assert.match(read(`ios/Runner/${source}`), /UserDefaults\.standard/);
  }
  assert.match(read('ios/Runner/LinkxScreenShare.swift'), /UserDefaults\(suiteName: self\.group\)/);
});

test('ScreenShare declares only the App Group UserDefaults reason it uses', () => {
  assert.deepEqual(values(extension, 'string'), [
    'NSPrivacyAccessedAPICategoryUserDefaults', '1C8F.1',
  ]);
  const handler = read('ios/ScreenShare/SampleHandler.swift');
  assert.match(handler, /UserDefaults\(suiteName: group\)/);
  assert.doesNotMatch(handler, /UserDefaults\.standard/);
});

test('required-reason entries do not fabricate tracking or collection declarations', () => {
  for (const manifest of [runner, extension]) {
    assert.match(manifest, /<plist version="1\.0">\s*<dict>/);
    assert.deepEqual(values(manifest, 'key'), [
      'NSPrivacyAccessedAPITypes', 'NSPrivacyAccessedAPIType', 'NSPrivacyAccessedAPITypeReasons',
    ]);
    assert.doesNotMatch(manifest, /<key>NSPrivacy(?:Tracking|TrackingDomains|CollectedDataTypes)<\/key>/);
  }
});

for (const target of [
  { name: 'Runner', target: '97C146ED1CF9000F007C117D', group: '97C146F01CF9000F007C117D', resources: '97C146EC1CF9000F007C117D', file: 'AD0000000000000000000011', build: 'AD0000000000000000000001', other: 'AD0000000000000000000002' },
  { name: 'ScreenShare', target: 'AF0000000000000000000040', group: 'AF0000000000000000000020', resources: 'AF0000000000000000000034', file: 'AD0000000000000000000012', build: 'AD0000000000000000000002', other: 'AD0000000000000000000001' },
]) {
  test(`${target.name} bundles its own manifest in its own Resources phase`, () => {
    assert.match(object(target.target), new RegExp(`buildPhases = \\([\\s\\S]*?${target.resources}`));
    const resources = object(target.resources);
    assert.match(resources, /isa = PBXResourcesBuildPhase;/);
    assert.match(resources, new RegExp(`files = \\([\\s\\S]*?${target.build}`));
    assert.ok(!resources.includes(target.other), 'must not copy the other target manifest');
    assert.match(object(target.build), new RegExp(`fileRef = ${target.file};`));
    const group = object(target.group);
    assert.match(group, new RegExp(`children = \\([\\s\\S]*?${target.file}`));
    assert.match(group, new RegExp(`path = ${target.name};`));
    assert.match(object(target.file), /path = PrivacyInfo\.xcprivacy; sourceTree = "<group>";/);
  });
}

test('app and extension entitlements keep the same declared App Group', () => {
  for (const path of ['Runner/Runner.entitlements', 'ScreenShare/ScreenShare.entitlements']) {
    assert.match(read(`ios/${path}`), /<key>com\.apple\.security\.application-groups<\/key>\s*<array><string>group\.top\.haloim\.app<\/string><\/array>/);
  }
});
