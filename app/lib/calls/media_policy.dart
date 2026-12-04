import '../core/api_error.dart';
import '../core/business_api.dart';
import '../im/social_service.dart';

bool approvedCn2(Json value, {int minimumEpoch = 2}) =>
    value['mediaProvider'] == 'cn2' &&
    value['cn2FallbackApproved'] == true &&
    intValue(value['mediaEpoch']) >= minimumEpoch &&
    '${value['mediaNode'] ?? ''}'.isNotEmpty &&
    '${value['token'] ?? value['callerToken'] ?? ''}'.isNotEmpty &&
    validMediaServer('${value['serverURL'] ?? ''}');

bool validMediaServer(String value) {
  final uri = Uri.tryParse(value);
  return uri?.scheme == 'wss' && uri!.host.isNotEmpty && uri.userInfo.isEmpty;
}

// Match the existing backend/old client gate. Packet loss, 502, ordinary
// enter-room failures and user-signature errors must NOT change provider.
/// Tencent local-audio device failures. The room is still up.
/// Speaker -1321/-1322/-1323 and mic -1302 happen when CallKit already owns
/// the iOS audio session. They must not end the call.
bool localAudioDeviceError(int? code) =>
    code == -1302 || code == -1321 || code == -1322 || code == -1323;

bool regionUnavailable(Object error) =>
    error is ApiError && error.code == -100038 ||
    RegExp(
      r'services are not available in your region|services? (?:is|are) unavailable in (?:the )?(?:current|your) region',
      caseSensitive: false,
    ).hasMatch('$error');
