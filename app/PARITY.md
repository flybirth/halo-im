# App-only Flutter migration checklist

Source: `../pages.json`, `../api`, `../composables`, `../store`, and native
`../uni_modules`. Old client and business/third-party contracts are unchanged
for this migration. The user separately authorized test-server TRTC runtime
configuration on 2026-10-19; production configuration was not changed.
This ledger tracks implementation separately from acceptance.
`[ ]` means not fully accepted, even if some code already exists.

This mobile-only publication does not include the pending PC/legacy-client
changes or the local cross-client inventory tooling and snapshot that depend on
them. The legacy counts/results below are historical local evidence, not a
fresh clean-checkout compatibility result. Cross-client validation remains
**OPEN** until the matching client sources and checks are published separately
and the required real-device scenarios pass.

## 1. Startup, account, and connectivity

- [ ] Existing S3 route document, cache, availability selection, media URL rewriting,
  disconnect recovery, foreground/background changes, invalid document handling.
- [ ] Login, email registration/code, invitation code, reset password, logout.
- [ ] Secure credential persistence, refresh single-flight, IM token renewal,
  account switching, kickout, proper phone/tablet platform identity.
- [ ] Official brand, bundled fonts, keyboard/safe areas, accessibility text sizes,
  empty/loading/error/retry states; no Flutter/default/placeholder branding.

## 2. Conversations and messages

- [ ] Conversation paging/search, unread/badge, timestamp/mention/draft preview,
  pin, mute, draft, remove conversation; selection/bulk-read/bulk-delete with
  confirmation and partial-failure preservation (verified in shipped legacy UI).
- [ ] Text, image, camera, audio recording/playback, video capture/playback, files,
  emoji and old custom stickers, mentions and existing custom cards. Preserve
  received location/merged/user cards; do not infer new send features from SDK support.
- [ ] History pagination, jump to message, search/filter, quote, forward,
  copy, revoke (including authorized group moderation), delete. Multi-selection
  is not assumed merely because the SDK supports it; verify shipped old UI first.
- [ ] Favorites and reporting; single/group receipts and sender identity.
- [ ] Deduplication/order, optimistic sending, progress, retry without duplicate
  delivery, offline catch-up, deleted/revoked/late messages.
- [ ] Preserve official customer-service restrictions and group mute policy.

## 3. Contacts and groups

- [ ] Friend list/search, add/request reason, incoming/outgoing requests,
  accept/reject, detail, remark, delete, block/unblock, blacklist.
- [ ] Group-origin profile/friend privacy; masked account identifiers; fail closed
  while permissions are missing or loading.
- [ ] Joined groups, create, contact selection, group card, six-character invite code,
  resolve/join, approval, expiry and rejected requests.
- [ ] Group detail, members/paging/search, announcements, name, own nickname,
  join policy, member discovery/friend-add policy, administrator assignment.
- [ ] Member invites/removal, individual/all mute, ownership transfer, leave,
  dissolve; owner/admin/member checks and destructive confirmation.

## 4. Profile and content

- [ ] Profile/avatar upload, nickname, signature, gender, birthday.
- [ ] Password/privacy, notification preferences, account information,
  version compatibility (never install legacy WGT updates); legacy five-tap
  version diagnostics show only the selected origin, with no routing mutation.
- [ ] Current-account attachment cache cleanup (preserve unfinished sends),
  logout-and-clear local app copies/history; never delete original media or IM database.
- [ ] Invite information/code/stats/trend/records, favorites/search/source/delete,
  help/feedback/report, configured legal/help content.
- [ ] Discovery ads/apps/articles and full article page, embedded browser,
  URL safety/navigation/back/share/copy.

## 5. One-to-one calls

- [ ] Unchanged initiate/respond/token/status/signal/end/fallback contracts.
- [ ] Outgoing/incoming/accept/reject/cancel/busy/timeout/remote hangup,
  repeated/out-of-order signaling, duration and call records.
- [ ] Native TRTC local/remote views, remote track subscription/rebinding,
  camera/microphone permissions, mute/speaker/camera switch/video availability.
- [ ] Audio-session interruption/recovery, Bluetooth/headset, app lifecycle,
  minimized call, network reconnect; existing provider fallback semantics.
- [ ] Old Android ↔ Flutter Android ↔ old iOS ↔ Flutter iOS interoperability,
  including caller/callee roles and overseas/domestic one-way video regression.

## 6. Meetings and live

- [ ] Meeting access application/status, create/join/schedule/update/cancel/start,
  my rooms and history, password/code validation.
- [ ] Meeting participants/rename, discussion, owner controls/mute/kick/end/leave,
  native media and authorized screen-share ownership/revocation.
- [ ] Live list/entry/watch/status, chat, full-screen, playback recovery.
- [ ] Preserve shipped App capability restrictions and host approval lifecycle;
  no automatic permission grant or media capture before authorization/user action.
- [ ] Live/meeting invite cards stay compatible with old custom message payloads.
- [ ] Before joining: appointment details, full invitation copy with feedback,
  explicit invitation paste/code recognition, friends without existing chats and
  joined-group invitations, recipient confirmation and old/new card entry.
- [ ] Discussion alongside persistent media, portrait/landscape and keyboard
  layouts, unread markers, preserved drafts and visible core meeting controls.

## 7. Native notifications and release

- [ ] Existing push bind/unbind/presence contracts, APNs ordinary messages,
  PushKit/CallKit only for calls; entitlement/topic correctness.
- [ ] Android existing self-hosted WSS service, notification channel/permission,
  foreground service, heartbeat, ACK/replay, duplicate suppression.
- [ ] Notification routing after auth/SDK readiness: foreground/background,
  locked, cold start, logout, account switching, expired call rejection.
- [ ] Local unit/widget/contract tests, real native SDK integration, UI screenshots,
  Android build/install, iOS build/sign/install, old/new regression matrix.

## Quality gates across all features (0.3.8)

These are shared release requirements, not a claim that untested OS/device
combinations or unknown risks have been eliminated. A mock, source check, APK
build and actual device run are different evidence levels; record them separately.

| Dimension | Local regression evidence | Required device acceptance |
| --- | --- | --- |
| Old/new compatibility | Legacy 39-page, 103-HTTP, 61-SDK inventory; unchanged message/provider fields | Both sender/receiver roles, every attachment type, old/new Android and iOS |
| OS compatibility | API24 fallback for notification settings and thumbnail path validation; native source guards | Android 7 and current Android on real devices; iOS 15 and current iOS on Mac-built app |
| Files and media | Provider stream bounds, cancellation/late results, pending-copy ownership, nonempty/90 MiB media validation | Local files, iCloud/third-party providers, expired/cloud-only files, decoder formats |
| Interruption safety | Account/session epochs, process-loss notice without auto-send, media cover/background/call handling | Process reclamation, lock/unlock, incoming calls, Bluetooth/headset, network transitions |
| Notifications | Login-switch races, old binding/status isolation, permission/channel/silent checks | Real delivery foreground/background/locked/reboot, vendor power limits, original APNs signing |
| UI and accessibility | Chinese feedback, no-op prevention, duplicate-action guards, 320px/large-text/keyboard layouts | Touch/scroll responsiveness on low-end devices, TalkBack/VoiceOver, font/display scaling |
| Data safety | Confirmations scoped to original account; cleanup confined to generated copies; drafts/failed sends retained | Upgrade without data loss; exit/relogin and user-controlled storage cleanup |

Run `flutter analyze`, all `flutter test` cases and all `tool/check_*.mjs`
checks for each candidate. The separate cross-client inventory check remains
an **OPEN release gate**: it requires the matching PC/legacy changes and tooling
that are not included in this publication. Passing the mobile-only checks does
not waive it. See `README.md` for current clean-checkout commands and the manual
Codemagic `main` / `linkx-ios-compile-check` workflow; that workflow verifies only
native compilation, not an IPA or runtime behavior. Build both ARM64
and x64 test APKs from this source. No release label may imply iOS acceptance without
Xcode signing/device evidence, or verified smoothness without a real measurement.

## External acceptance constraints

- 0.3.13 meeting/live UI reorganizes agenda/history, invitation choices, host
  preparation and same-screen discussion without changing contracts or providers.
  546 portable tests passed (one Windows symlink-permission skip); 38 native
  source checks and legacy inventory passed. Golden fixtures cover 320px, large
  text, keyboard, landscape and stable media elements, not actual media delivery.
  Live cloud configuration/real streaming and physical-device acceptance remain open.
- 0.3.12 sender-side emulator/native SDK meeting invitation succeeded after
  replacing an invalid forward-of-unsent-custom-message path. Copy feedback,
  explicit paste recognition and card-to-join-form entry were exercised without
  joining media. User separately authorized correcting the test-only backend's
  three schedule routes to use complete matching. All 20 real-framework matcher
  checks passed; public HTTPS create/update/cancel verified the same meeting ID
  and persistent cancellation. Installed Android app cancellation also passed.
  Production backend, APIs, schema and media were not changed; this is not full
  cross-platform scheduling/media acceptance.
- 0.3.12 uses a separate Android test application ID and scoped credentials,
  fixed to the approved test origin; production sessions/routes/push data are
  not imported. Initial test-emulator file smoke returned first-send ACK for
  three fresh synthetic files (495/67200/266000 bytes). This does not establish
  recipient downloads or resolve the old production-path failure. Live cloud
  reconfiguration and real streaming are deferred at the user's request; no
  fixture/player mock is real live-media acceptance. Existing third-party
  storage configuration may be shared despite isolated app/backend identity.
- 0.3.11 reproduced first-send file failure in the authorized dedicated test
  emulator conversation: 4/5 first sends succeeded, one 235520-byte file failed
  at 2026-10-19 13:33:35.935 HKT with native SDK generic code 10005 and a
  network-like exception category. This is not yet a root-cause fix. Bounded
  development-only diagnostics omit payloads, account/message IDs, paths,
  exception text and URLs. Persisted failed messages retain their retry action
  after restart, and successful synchronization must invalidate stale retries.
  Server/upload-path evidence and recipient-device verification remain required.
- 0.3.10 adds local push cleanup before logout network work, unauthenticated
  startup cleanup, native-stop failure barriers and iOS late-callback isolation.
  Ordinary APNs remains a shared user/platform token slot with no device-scoped
  unbind under the unchanged backend. Old payloads lack a trustworthy recipient;
  a previous account's notification delivered after the new login cannot be
  fully identified by device delivery time. OpenIM logout may also clear that
  shared slot; native core behavior after kickout is not verified. Require two
  real iPhones and server delivery evidence before accepting this boundary.
- 0.3.9 authorized emulator send smoke: text and synthetic video succeeded;
  a 129-byte file failed initially and succeeded with the original message retry.
  The initial SDK error detail was not retained, so its cause remains unconfirmed.
  Sender ACK/unread UI is not receiver-device or lock-screen notification acceptance.
  If it recurs, capture a bounded safe error category/code, never raw tokens or URLs.
- Current Flutter builds warn that `flutter_webrtc` and `livekit_client` still
  apply the Kotlin Gradle plugin. Both APK targets build with this workstation's
  SDK; a future Flutter/toolchain upgrade requires Built-in Kotlin-compatible
  plugin versions plus full call/meeting regression, not an untested upgrade.
- Windows cannot perform Xcode signing/iOS device acceptance. No connected
  Android device is currently available. Neither is a reason to stop writing and
  testing the remaining portable implementation.
- User decision (2026-10-19): iOS new/old on **different iPhones**, both using
  `linkx.im.main` and the original Apple team/APNs configuration. Android retains
  its separate preview package. This does not alter the backend's same-platform
  session/kickout rules. iOS distribution signing still requires Mac/Xcode.
- Do not label inventory, mocks, compilation, or fixture screenshots as device
  acceptance. Do not mark all items complete while any required function remains.
