// Opt-in REAL SDK/network diagnostic, never a distributable application target.
// Sends new synthetic bytes only from the already logged-in test A to its one
// existing test B conversation. No login or recipient creation. The opt-in
// reliability matrix permits one original-message retry after an induced,
// confirmed offline failure; unknown native outcomes always stop the batch.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

// Diagnostic-only use of the crypto version already present in pubspec.lock.
// No product import, dependency upgrade or network dependency install is needed.
// ignore: depend_on_referenced_packages
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/app_environment.dart';
import 'package:linkx_flutter/core/file_attachment.dart';
import 'package:linkx_flutter/core/file_send_fence.dart';
import 'package:linkx_flutter/core/file_upload_retry_policy.dart';
import 'package:linkx_flutter/core/session_vault.dart';
import 'package:linkx_flutter/im/chat_controller.dart';
import 'package:linkx_flutter/main.dart' as product;

const _origin = 'https://test.linkx.buzz';
// Immutable IDs verified against the dedicated staging account registry.
// Display names can be edited by the separate profile black-box test.
const _senderId = 'user_ec09888ce1786563';
const _recipientId = 'user_e3ad4446be1a8eec';
const _sizes = [1024, 256 * 1024, 1024 * 1024, 8 * 1024 * 1024];
const _rounds = int.fromEnvironment('LINKX_FILE_PROBE_ROUNDS', defaultValue: 1);
const _reliability = bool.fromEnvironment('LINKX_FILE_RELIABILITY_MATRIX');
const _offlineOnly = bool.fromEnvironment('LINKX_FILE_OFFLINE_ONLY');
const _transientRecovery = bool.fromEnvironment(
  'LINKX_FILE_TRANSIENT_RECOVERY',
);
const _matrix = [
  (size: 129, idle: 0, offline: false),
  (size: 235520, idle: 0, offline: false),
  (size: 1024 * 1024, idle: 0, offline: false),
  (size: 235520, idle: 30, offline: false),
  (size: 129, idle: 65, offline: false),
  (size: 235520, idle: 95, offline: false),
  (size: 10 * 1024 * 1024, idle: 0, offline: false),
  (size: 235520, idle: 0, offline: true),
];

Duration _transferDeadline(int size) {
  final mebibytes = (size + 1024 * 1024 - 1) ~/ (1024 * 1024);
  return Duration(seconds: min(20 * 60, 90 + 120 * mebibytes));
}

class _Stop implements Exception {
  const _Stop(this.reason);
  final String reason;
  @override
  String toString() => 'File probe stopped: $reason';
}

void _require(bool condition, String fixedReason) {
  if (!condition) throw _Stop(fixedReason);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('explicit test-only file upload probe', (tester) async {
    final events = <Map<String, Object>>[];
    final fixtureRun = List.generate(
      12,
      (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    var attempts = 0, acknowledgements = 0, failures = 0, hashMatches = 0;
    var inducedFailures = 0, originalMessageRetries = 0;
    var transientRecoveries = 0;
    var stopped = false;
    ChatController? chat;
    Directory? sources;

    void emit(String event, [Map<String, Object> facts = const {}]) {
      // All callers provide fixed labels/numbers. Never accept external text,
      // IDs, names, paths, URLs, tokens, exception messages or SDK responses.
      final row = <String, Object>{'event': event, ...facts};
      events.add(row);
      binding.reportData = {
        'schema': 1,
        'real_sdk': true,
        'test_only': true,
        'attempts': attempts,
        'acknowledgements': acknowledgements,
        'failures': failures,
        'matrix': _reliability,
        'offline_only': _offlineOnly,
        'transient_recovery': _transientRecovery,
        'transient_recoveries': transientRecoveries,
        'fixture_run': fixtureRun,
        'induced_failures': inducedFailures,
        'original_message_retries': originalMessageRetries,
        'hash_matches': hashMatches,
        'stopped': stopped,
        'events': events,
      };
      debugPrintSynchronously('LINKX_FILE_PROBE ${jsonEncode(row)}');
    }

    try {
      _require(
        Platform.isAndroid &&
            const bool.fromEnvironment('LINKX_FILE_UPLOAD_PROBE') &&
            const String.fromEnvironment('LINKX_ENVIRONMENT') == 'test' &&
            const String.fromEnvironment('LINKX_TEST_ORIGIN') == _origin,
        'environment_guard',
      );
      final cases = _reliability
          ? (_offlineOnly
                ? _matrix.where((item) => item.offline).toList()
                : _matrix)
          : _sizes
                .map((size) => (size: size, idle: 0, offline: false))
                .toList();
      final totalBytes =
          cases.fold<int>(0, (sum, item) => sum + item.size) * _rounds;
      _require(
        (!_offlineOnly || _reliability) &&
            (!_transientRecovery || _offlineOnly) &&
            _rounds == 1 &&
            cases.length * _rounds <= 12 &&
            totalBytes <= 30 * 1024 * 1024,
        'batch_limit',
      );

      // Check persisted identity BEFORE product.main can log into OpenIM. In
      // particular, do not reconnect a test B installation or any customer.
      final environment = AppEnvironment.fromDefines();
      final persisted = SessionVault(
        environment.scopedStore(const PlatformSecretStore()),
      );
      await persisted.load().timeout(const Duration(seconds: 15));
      emit('persisted_identity_checked', {
        'complete': persisted.session?.complete == true,
        'dedicated_sender': persisted.session?.userId == _senderId,
        'dedicated_receiver': persisted.session?.userId == _recipientId,
      });
      _require(
        persisted.session?.complete == true &&
            persisted.session?.userId == _senderId,
        'persisted_sender_guard',
      );
      final owner = persisted.session!.userId;

      product.main();
      final startup = Stopwatch()..start();
      AppController? app;
      while (startup.elapsed < const Duration(seconds: 60)) {
        await tester.pump(const Duration(milliseconds: 100));
        final roots = find.byType(product.LinkxApp);
        if (roots.evaluate().length == 1) {
          app = tester.widget<product.LinkxApp>(roots).app;
          if (!app.initializing) break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      _require(app != null && !app.initializing, 'startup_unavailable');
      final activeApp = app!;
      final epoch = activeApp.im.sessionEpoch;
      final generation = activeApp.vault.generation;

      void checkOwner() {
        _require(
          activeApp.authenticated &&
              activeApp.im.ready &&
              activeApp.vault.session?.userId == owner &&
              owner == _senderId &&
              activeApp.im.userId == owner &&
              activeApp.im.sessionEpoch == epoch &&
              activeApp.vault.generation == generation &&
              activeApp.api.origins.environment.isTest &&
              activeApp.api.origins.current?.toString() == _origin &&
              !activeApp.calls.active &&
              !activeApp.meetingActive,
          'active_sender_guard',
        );
      }

      checkOwner();
      await activeApp.im.refreshConversations().timeout(
        const Duration(seconds: 20),
      );
      for (var page = 0; activeApp.im.hasMore && page < 10; page++) {
        checkOwner();
        await activeApp.im
            .refreshConversations(more: true)
            .timeout(const Duration(seconds: 20));
      }
      _require(
        !activeApp.im.hasMore && activeApp.im.lastError == null,
        'conversation_list_incomplete',
      );
      final matches = activeApp.im.conversations
          .where(
            (row) =>
                row.conversationType == 1 &&
                (row.groupID ?? '').isEmpty &&
                row.userID == _recipientId &&
                row.userID != owner,
          )
          .toList();
      _require(matches.length == 1, 'recipient_not_unique');
      final target = matches.single;
      final recipient = target.userID!;

      Future<Message> persistedFile(String id) async {
        checkOwner();
        final found = await activeApp.im.sdk.messageManager
            .findMessageList(
              searchParams: [
                SearchParams(
                  conversationID: target.conversationID,
                  clientMsgIDList: [id],
                ),
              ],
            )
            .timeout(const Duration(seconds: 15));
        checkOwner();
        final rows = (found.findResultItems ?? found.searchResultItems ?? [])
            .where((item) => item.conversationID == target.conversationID)
            .expand((item) => item.messageList ?? <Message>[])
            .where(
              (row) =>
                  row.clientMsgID == id &&
                  row.sendID == owner &&
                  row.recvID == recipient &&
                  row.contentType == 105,
            )
            .toList();
        _require(rows.length == 1, 'native_persisted_file_not_unique');
        return rows.single;
      }

      Future<void> checkRecipient() async {
        checkOwner();
        final current = activeApp.im.conversations
            .where(
              (row) =>
                  row.conversationType == 1 &&
                  (row.groupID ?? '').isEmpty &&
                  row.userID == _recipientId,
            )
            .toList();
        _require(
          current.length == 1 &&
              current.single.userID == recipient &&
              current.single.conversationID == target.conversationID,
          'recipient_changed',
        );
        final users = await activeApp.im.sdk.userManager
            .getUsersInfo(userIDList: [owner, recipient])
            .timeout(const Duration(seconds: 15));
        checkOwner();
        _require(
          users
                      .where(
                        (row) => row.userID == owner && row.userID == _senderId,
                      )
                      .length ==
                  1 &&
              users
                      .where(
                        (row) =>
                            row.userID == recipient &&
                            row.userID == _recipientId,
                      )
                      .length ==
                  1,
          'sdk_identity_guard',
        );
      }

      await checkRecipient();
      emit('guards_passed', {
        'planned_attempts': cases.length * _rounds,
        'planned_bytes': totalBytes,
        'fixture_run': fixtureRun,
      });
      Map<String, Object>? sendFailure;
      chat = ChatController(
        activeApp.im,
        target,
        diagnosticSink: (event) {
          if (event['outcome'] == 'failure') sendFailure = event;
          if (_transientRecovery && event['outcome'] == 'recovering') {
            transientRecoveries++;
            // The product is about to reuse the original message once. The
            // host restores network now; no extra app retry is introduced.
            emit('transient_retry_ready', {'sample': attempts});
          }
          // SendDiagnostics itself accepts only a fixed, bounded fact schema.
          // Copy that schema explicitly; no native object/string is emitted.
          emit('sdk_stage', {
            'sample': attempts,
            for (final key in const [
              'attempt',
              'elapsed_ms',
              'type',
              'code',
              'progress',
              'http_status',
              'automatic_retry',
            ])
              if (event[key] is int) key: event[key]!,
            for (final key in const [
              'stage',
              'outcome',
              'category',
              'reason',
              'http_method',
              'operation',
              'upload_phase',
            ])
              if (_safeFacts.contains(event[key])) key: event[key]!,
            if (event['retry'] is bool) 'retry': event['retry']!,
            if (event['trace_id'] is String &&
                RegExp(r'^lxfs_[a-f0-9]{32}$')
                    .hasMatch(event['trace_id']! as String))
              'trace_id': event['trace_id']!,
          });
        },
      )..visible = false;
      final sender = chat;
      sources = await Directory.systemTemp.createTemp('linkx-file-probe-');
      final preparer = FileAttachmentPreparer.forUser(owner);
      final random = Random.secure();

      for (var round = 0; round < _rounds; round++) {
        for (final scenario in cases) {
          final size = scenario.size;
          await checkRecipient();
          attempts++;
          sendFailure = null;
          emit('sample_start', {
            'sample': attempts,
            'size': size,
            'idle_seconds': scenario.idle,
            'induced_offline': scenario.offline,
            'transfer_deadline_ms': _transferDeadline(size).inMilliseconds,
          });
          final source = File(
            '${sources.path}/LINKX-FILE-QA-$fixtureRun-$attempts.bin',
          );
          await source.create(exclusive: true);
          final output = await source.open(mode: FileMode.write);
          try {
            for (var remaining = size; remaining > 0;) {
              final length = min(remaining, 64 * 1024);
              final bytes = Uint8List.fromList(
                List<int>.generate(
                  length,
                  (_) => random.nextInt(256),
                  growable: false,
                ),
              );
              await output.writeFrom(bytes);
              remaining -= length;
            }
            await output.flush();
          } finally {
            await output.close();
          }
          final prepared = await preparer.prepare(
            _SourceFile(source, size),
            isCancelled: () =>
                !activeApp.authenticated ||
                activeApp.im.userId != owner ||
                activeApp.im.sessionEpoch != epoch,
          );
          final originalHash = await sha256
              .bind(File(prepared.path).openRead())
              .first;
          // Delete only this probe's exact source. The app-owned prepared copy
          // is NEVER discarded, including failed or unknown SDK outcomes.
          await source.delete();
          await checkRecipient();
          if (scenario.idle > 0) {
            emit('idle_started', {
              'sample': attempts,
              'seconds': scenario.idle,
            });
            // No identity API calls between this idle window and send: those
            // would warm the very HTTP connection under investigation.
            for (var second = 0; second < scenario.idle; second++) {
              await Future<void>.delayed(const Duration(seconds: 1));
              checkOwner();
            }
            emit('idle_completed', {'sample': attempts});
          }
          if (scenario.offline) {
            // The host disables only this dedicated emulator's radios after
            // observing this event, then restores them on offline_send_failed.
            emit('offline_ready', {'sample': attempts});
            await _waitNetwork(reachable: false);
            checkOwner();
            emit('offline_confirmed', {'sample': attempts});
          }
          String? queuedId;
          var queued = false;
          final sendClock = Stopwatch()..start();
          final before = sender.items.map((row) => row.clientMsgID).toSet();
          try {
            await sender
                .sendFile(
                  prepared.path,
                  prepared.name,
                  onQueued: () {
                    checkOwner();
                    final rows = sender.items.where(
                      (row) =>
                          row.contentType == 105 &&
                          row.sendID == owner &&
                          row.recvID == recipient &&
                          !before.contains(row.clientMsgID),
                    );
                    _require(rows.length == 1, 'queue_identity_unknown');
                    queuedId = rows.single.clientMsgID;
                    queued = true;
                  },
                )
                .timeout(_transferDeadline(size));
          } catch (error) {
            final unknown =
                error is TimeoutException ||
                sender.sending ||
                sendFailure == null;
            emit(unknown ? 'send_unknown' : 'send_failed', {
              'sample': attempts,
              'size': size,
              'queued': queued,
              'prepared_copy_preserved': true,
            });
            if (error is _Stop) rethrow;
            // A deadline does not cancel native send or prove non-delivery.
            // Stop the entire batch; never resend this or begin another file.
            if (unknown) {
              throw const _Stop('sdk_outcome_unknown');
            }
            checkOwner();
            if (!scenario.offline) {
              failures++;
              throw const _Stop('unexpected_native_failure');
            }
            _require(
              !_transientRecovery,
              'automatic_recovery_did_not_complete',
            );
            _require(
              isTerminalUploadFailureForOfflineProbe(
                error: error,
                failure: sendFailure,
                sending: sender.sending,
                apiOrigin: Uri.parse(_origin),
              ),
              'offline_upload_failure_not_identified',
            );
            // An induced failure may be retried only after the native Future
            // has completed and the exact failed row is still unacknowledged.
            final failedRows = sender.items.where(
              (row) => row.clientMsgID == queuedId,
            );
            _require(
              queued &&
                  failedRows.length == 1 &&
                  sender.failed.contains(queuedId) &&
                  !sender.isPending(failedRows.single) &&
                  failedRows.single.status != 2 &&
                  (failedRows.single.fileElem?.sourceUrl ?? '').isEmpty &&
                  File(prepared.path).existsSync(),
              'offline_failure_not_retryable',
            );
            _require(
              await sha256.bind(File(prepared.path).openRead()).first ==
                  originalHash,
              'offline_file_changed',
            );
            final persisted = await persistedFile(queuedId!);
            final reopened = ChatController(activeApp.im, target)
              ..visible = false
              ..items = [persisted];
            try {
              _require(
                persisted.status == 3 &&
                    !FileSendFence.contains(persisted.localEx) &&
                    reopened.isFailed(persisted) &&
                    !reopened.isUncertain(persisted),
                'native_retry_fence_not_cleared',
              );
              emit('native_failed_state_verified', {
                'sample': attempts,
                'persisted_failed': true,
                'retryable_after_controller_reopen': true,
              });
            } finally {
              reopened.dispose();
            }
            inducedFailures++;
            emit('offline_send_failed', {'sample': attempts});
            await _waitNetwork(reachable: true);
            await checkRecipient();
            final failedRow = failedRows.single;
            _require(
              sender.failed.contains(queuedId) &&
                  !sender.isPending(failedRow) &&
                  failedRow.status != 2 &&
                  (failedRow.fileElem?.sourceUrl ?? '').isEmpty &&
                  await sha256.bind(File(prepared.path).openRead()).first ==
                      originalHash,
              'restored_failure_not_retryable',
            );
            await sender
                .retryFailed(failedRow)
                .timeout(_transferDeadline(size));
            originalMessageRetries++;
            emit('original_message_retried', {'sample': attempts});
          }
          checkOwner();
          final sent = sender.items.where((row) => row.clientMsgID == queuedId);
          _require(
            queued &&
                sent.length == 1 &&
                sent.single.status == 2 &&
                sent.single.sendID == owner &&
                sent.single.recvID == recipient &&
                (sent.single.groupID ?? '').isEmpty,
            'acknowledgement_unknown',
          );
          acknowledgements++;
          emit('send_acknowledged', {
            'sample': attempts,
            'size': size,
            'elapsed_ms': sendClock.elapsedMilliseconds,
            'sender_same_id_single_row': true,
          });
          final persisted = await persistedFile(queuedId!);
          _require(
            persisted.status == 2 && FileSendFence.contains(persisted.localEx),
            'native_ack_fence_not_persisted',
          );
          final reopened = ChatController(activeApp.im, target)
            ..visible = false
            ..items = [persisted];
          try {
            _require(
              !reopened.isUncertain(persisted) && !reopened.isFailed(persisted),
              'native_ack_became_retryable',
            );
            emit('native_ack_state_verified', {
              'sample': attempts,
              'persisted_ack': true,
              'local_fence_persisted': true,
              'ack_wins_after_controller_reopen': true,
            });
          } finally {
            reopened.dispose();
          }

          try {
            final downloaded = await _downloadHash(
              sent.single.fileElem?.sourceUrl ?? '',
              size,
            );
            final matches = downloaded == originalHash;
            if (matches) hashMatches++;
            emit('download_verified', {
              'sample': attempts,
              'size': size,
              'hash_match': matches,
            });
            _require(matches, 'download_hash_mismatch');
          } on _DownloadUnavailable {
            emit('download_not_verified', {'sample': attempts, 'size': size});
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      emit('batch_completed', {
        'attempts': attempts,
        'acknowledgements': acknowledgements,
        'failures': failures,
        'hash_matches': hashMatches,
      });
      _require(failures == 0, 'send_failures_observed');
      _require(hashMatches == attempts, 'download_verification_incomplete');
      if (_reliability) {
        _require(
          _transientRecovery
              ? transientRecoveries == 1 && originalMessageRetries == 0
              : inducedFailures == 1 && originalMessageRetries == 1,
          _transientRecovery
              ? 'automatic_recovery_not_verified'
              : 'offline_recovery_not_verified',
        );
      }
    } catch (error) {
      stopped = true;
      emit('batch_stopped', {
        'reason': error is _Stop
            ? error.reason
            : error is TimeoutException
            ? 'guard_or_preparation_timeout'
            : 'guard_or_preparation_failure',
      });
      // Integration-test failure descriptions are uploaded to the host: never
      // rethrow a native/network exception which may embed a signed URL/token.
      throw const _Stop('see_safe_events');
    } finally {
      chat?.dispose();
      // Non-recursive only. Failure/preparation source files remain if present.
      if (sources != null) {
        try {
          await sources.delete();
        } catch (_) {}
      }
    }
    // The 8-case matrix includes a 10 MiB send/download, idle windows and one
    // terminal offline retry. Its outer limit must exceed their sum so it
    // cannot truncate a still-running native send and invite a duplicate.
  }, timeout: Timeout(Duration(minutes: _reliability ? 110 : 75)));
}

// A Dart watchdog does not cancel native work. A terminal, source-shaped
// upload-control failure is different: the pinned SDK returns BEFORE its chat
// send. Reuse its strict parser, never infer this from a generic timeout label.
// retriesUsed=0 asks only whether this is that failure class; this diagnostic
// does NOT reset or change the product's automatic-recovery budget.
bool isTerminalUploadFailureForOfflineProbe({
  required Object error,
  required Map<String, Object>? failure,
  required bool sending,
  required Uri apiOrigin,
}) =>
    error is PlatformException &&
    !sending &&
    failure?['stage'] == 'sdkSend' &&
    failure?['outcome'] == 'failure' &&
    FileUploadRetryPolicy.allows(
      error: error,
      apiOrigin: apiOrigin,
      retriesUsed: 0,
    );

Future<void> _waitNetwork({required bool reachable}) async {
  final deadline = Stopwatch()..start();
  var consecutive = 0;
  while (deadline.elapsed < const Duration(seconds: 100)) {
    Socket? connection;
    var connected = false;
    try {
      connection = await Socket.connect(
        Uri.parse(_origin).host,
        443,
        timeout: const Duration(seconds: 2),
      );
      connected = true;
    } catch (_) {
      // No exception text, address or native error is emitted.
    } finally {
      connection?.destroy();
    }
    consecutive = connected == reachable ? consecutive + 1 : 0;
    if (consecutive >= 3) return;
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  throw _Stop(
    reachable ? 'network_restore_timeout' : 'network_cut_not_confirmed',
  );
}

const _safeFacts = {
  'create',
  'queue',
  'sdkSend',
  'acknowledge',
  'start',
  'success',
  'failure',
  'recovering',
  'queue_callback',
  'acknowledgement',
  'timeout',
  'local_file',
  'tls',
  'network',
  'response_parse',
  'response_shape',
  'authentication',
  'permission',
  'upload',
  'sdk',
  'state',
  'unknown',
  'connection_reset',
  'connection_refused',
  'broken_pipe',
  'unexpected_eof',
  'dns',
  'network_unreachable',
  'closed_idle_connection',
  'tls_handshake',
  'io_timeout',
  'deadline',
  'client_timeout',
  'response_headers_timeout',
  'request_canceled',
  'connection_aborted',
  'host_unreachable',
  'connection_closed',
  'eof',
  'put',
  'post',
  'get',
  'initiate_multipart_upload',
  'complete_multipart_upload',
  'upload_part',
  'part_limit',
  'auth_sign',
  'initiate',
  'sign',
  'complete',
  'part_put',
};

final class _SourceFile extends PlatformFile {
  _SourceFile(this.file, this.size);
  final File file;
  final int size;
  @override
  String get name => file.uri.pathSegments.last;
  @override
  Uri get uri => file.uri;
  @override
  int lengthSync() => size;
  @override
  Future<int> length() async => size;
  @override
  Future<Uint8List> readAsBytes() => file.readAsBytes();
  @override
  Never get xFile => throw const _Stop('unexpected_picker_path');
  @override
  Stream<Uint8List> readAsByteStream() =>
      file.openRead().map(Uint8List.fromList);
}

class _DownloadUnavailable implements Exception {}

bool _allowedDownload(Uri uri, {bool redirectedFromTestObject = false}) {
  if (uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    return false;
  }
  if (uri.host == 'test.linkx.buzz') return uri.path.startsWith('/object/');
  // This exact bucket was observed in the test server's upload response. Only
  // accept it for downloads when our test /object/ handler actually redirects
  // there; neither a direct arbitrary URL nor another COS bucket is allowed.
  if (uri.host == 'linki-1467009550.cos.ap-guangzhou.myqcloud.com') {
    return redirectedFromTestObject;
  }
  // Existing object store only; no extra cloud resources or permissions.
  const bucket = 'linkx-im-media-prod-2026';
  return uri.host == '$bucket.s3.ap-east-1.amazonaws.com' ||
      uri.host == '$bucket.s3.amazonaws.com' ||
      (uri.host == 's3.ap-east-1.amazonaws.com' &&
          uri.path.startsWith('/$bucket/'));
}

Future<Digest> _downloadHash(String rawUrl, int expectedSize) async {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
      followRedirects: false,
    ),
  );
  // This client never receives app authorization headers/cookies. Redirects
  // are checked manually before sending each request, including signed S3 URLs.
  final cancel = CancelToken();
  Future<Digest> fetch() async {
    var uri = Uri.tryParse(rawUrl);
    var redirectedFromTestObject = false;
    for (var redirect = 0; redirect < 4; redirect++) {
      if (uri == null ||
          !_allowedDownload(
            uri,
            redirectedFromTestObject: redirectedFromTestObject,
          )) {
        throw _DownloadUnavailable();
      }
      final response = await dio.getUri<ResponseBody>(
        uri,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 400,
        ),
        cancelToken: cancel,
      );
      final body = response.data;
      if (body == null) throw _DownloadUnavailable();
      if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        final location = response.headers.value('location');
        await body.stream.listen((_) {}).cancel();
        if (location == null) throw _DownloadUnavailable();
        redirectedFromTestObject =
            uri.host == 'test.linkx.buzz' && uri.path.startsWith('/object/');
        uri = uri.resolve(location);
        continue;
      }
      if (response.statusCode != 200) throw _DownloadUnavailable();
      var count = 0;
      final digest = await sha256
          .bind(
            body.stream.map((bytes) {
              count += bytes.length;
              if (count > expectedSize) throw _DownloadUnavailable();
              return bytes;
            }),
          )
          .first;
      if (count != expectedSize) throw _DownloadUnavailable();
      return digest;
    }
    throw _DownloadUnavailable();
  }

  try {
    // One total deadline also bounds redirect/header time; per-read idle
    // limits remain active, and finally cancels the request on expiration.
    return await fetch().timeout(_transferDeadline(expectedSize));
  } catch (error) {
    if (error is TimeoutException ||
        (error is DioException &&
            const {
              DioExceptionType.connectionTimeout,
              DioExceptionType.sendTimeout,
              DioExceptionType.receiveTimeout,
            }.contains(error.type))) {
      throw const _Stop('download_timeout');
    }
    throw _DownloadUnavailable();
  } finally {
    cancel.cancel();
    dio.close(force: true);
  }
}
