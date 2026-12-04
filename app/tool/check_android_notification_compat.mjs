// Static guardrails, not a substitute for Android version/device verification.
// APIs: https://developer.android.com/reference/android/provider/Settings
// https://developer.android.com/reference/android/app/NotificationManager
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const read = name => readFileSync(new URL(
  `../android/app/src/main/kotlin/buzz/linkx/linkx_flutter/${name}.kt`, import.meta.url,
), 'utf8');
const activity = read('MainActivity');
const push = read('LinkxPush');

test('Android 7 and missing OEM notification settings fall back to app details', () => {
  const settings = activity.slice(activity.indexOf('private fun openNotificationSettings()'), activity.indexOf('override fun onDestroy()'));
  assert.match(settings, /if \(Build\.VERSION\.SDK_INT >= 26\)/);
  assert.match(settings, /Settings\.ACTION_APP_NOTIFICATION_SETTINGS/);
  assert.match(settings, /catch \(_: android\.content\.ActivityNotFoundException\)/);
  assert.match(settings, /Settings\.ACTION_APPLICATION_DETAILS_SETTINGS/);
  assert.match(settings, /Uri\.parse\("package:\$packageName"\)/);
});

test('blocked app or channel cannot trigger an invisible background ringtone', () => {
  const events = push.slice(push.indexOf('private fun handleEvent('), push.indexOf('private fun startRingtone()'));
  const ringtone = events.indexOf('startRingtone()');
  assert.ok(events.indexOf('!notifications.areNotificationsEnabled()') < ringtone);
  assert.match(events, /getNotificationChannel\(channelId\)\?\.importance == NotificationManager\.IMPORTANCE_NONE\) return/);
  assert.ok(events.indexOf('IMPORTANCE_NONE') < ringtone);
});

test('background custom ringtone respects silent, vibration and quiet channels', () => {
  const ring = push.slice(push.indexOf('private fun startRingtone()'), push.indexOf('private fun cancelCall()'));
  assert.match(ring, /ringerMode != AudioManager\.RINGER_MODE_NORMAL\) return/);
  assert.match(ring, /Build\.VERSION\.SDK_INT >= 26/);
  assert.match(ring, /< NotificationManager\.IMPORTANCE_DEFAULT\) return/);
  assert.ok(ring.indexOf('RINGER_MODE_NORMAL') < ring.indexOf('MediaPlayer()'));
});

test('ringtone starts only after notification posting succeeds', () => {
  const events = push.slice(push.indexOf('private fun handleEvent('), push.indexOf('private fun startRingtone()'));
  assert.ok(events.indexOf('notifications.notify(') < events.indexOf('startRingtone()'));
  assert.match(events, /catch \(_: SecurityException\) \{\s+if \(isCall\) cancelCall\(\)/);
});

test('failed native ringtone initialization can release the allocated player', () => {
  const ring = push.slice(push.indexOf('private fun startRingtone()'), push.indexOf('private fun cancelCall()'));
  const foreground = read('LinkxCallAudio');
  assert.ok(ring.indexOf('ringtone = player') < ring.lastIndexOf('prepare()'));
  assert.match(ring, /catch \(_: Exception\) \{ ringtone\?\.release\(\)/);
  assert.ok(foreground.indexOf('player = media') < foreground.indexOf('prepare()'));
  assert.match(foreground, /catch \(_: Exception\) \{ player\?\.release\(\)/);
});

test('video thumbnail directory validation works on API24 without weakening path confinement', () => {
  assert.doesNotMatch(activity, /destination\.toPath\(/);
  assert.match(activity, /val destination = File\(directory\)\.canonicalFile/);
  assert.match(activity, /val appRoot = File\(applicationInfo\.dataDir\)\.canonicalFile/);
  assert.match(activity, /require\(destination\.path\.startsWith\(appRoot\.path \+ File\.separator\)\)/);
});

test('system permission and channel switches are reported separately without mutation', () => {
  const status = push.slice(push.indexOf('fun status(context:'), push.indexOf('class LinkxPushService'));
  assert.match(status, /val allowed = manager\.areNotificationsEnabled\(\)/);
  assert.match(status, /Build\.VERSION\.SDK_INT >= 26/);
  assert.match(status, /getNotificationChannel\(id\)\?\.importance != NotificationManager\.IMPORTANCE_NONE/);
  assert.match(status, /"notification_permission" to allowed/);
  assert.match(status, /"message_channel_enabled" to channelEnabled\("linkx_messages"\)/);
  assert.match(status, /"call_channel_enabled" to channelEnabled\("linkx_calls"\)/);
  assert.doesNotMatch(status, /createNotificationChannel|deleteNotificationChannel|requestPermissions/);
});

test('native thumbnail allocation and release cannot escape the worker error boundary', () => {
  const worker = activity.slice(activity.indexOf('mediaWorker.execute'), activity.indexOf('private fun openNotificationSettings'));
  assert.ok(worker.indexOf('try {') < worker.indexOf('MediaMetadataRetriever()'));
  assert.match(worker, /Build\.VERSION\.SDK_INT >= 27 && width > 0 && height > 0/);
  assert.match(worker, /getScaledFrameAtTime/);
  assert.match(worker, /catch \(_: OutOfMemoryError\)/);
  assert.match(worker, /try \{ retriever\?\.release\(\) \} catch \(_: Exception\)/);
});

test('notification channel creation failure follows guarded foreground promotion', () => {
  const create = push.slice(push.indexOf('override fun onCreate()'), push.indexOf('private fun createChannels()'));
  const promotion = push.slice(push.indexOf('private fun promoteForeground('), push.indexOf('private fun stopConnection('));
  assert.doesNotMatch(create, /createNotificationChannel/);
  assert.ok(promotion.indexOf('try {') < promotion.indexOf('createChannels()'));
  assert.ok(promotion.indexOf('createChannels()') < promotion.indexOf('startForeground('));
  assert.match(promotion, /catch \(_: Exception\) \{\s+stopConnection\(startId\)/);
});

test('iOS settings returns actual platform completion instead of assumed success', () => {
  const ios = readFileSync(new URL('../ios/Runner/LinkxNotifications.swift', import.meta.url), 'utf8');
  const settings = ios.slice(ios.indexOf('case "settings":'), ios.indexOf('case "stop":'));
  assert.match(settings, /UIApplication\.shared\.open\(url, options: \[:\]\) \{ opened in/);
  assert.match(settings, /if opened \{ result\(nil\) \}/);
  assert.match(settings, /else \{ result\(FlutterError\(code: "settings_unavailable"/);
});
