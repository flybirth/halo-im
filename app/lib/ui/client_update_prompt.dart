import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_version.dart';
import '../core/business_api.dart';
import '../core/client_update.dart';

Future<ClientUpdateDecision?> fetchClientUpdate(
  BusinessApi api, {
  required bool ios,
}) async {
  final data = await api.request(
    'GET',
    '/front/api/client/version',
    {
      'platform': ios ? 'ios' : 'android',
      'build_number': AppVersion.build,
      'version_name': AppVersion.name,
    },
    authenticated: false,
  );
  if (data is! Map) return null;
  return ClientUpdateDecision.fromRelease(Map<String, dynamic>.from(data));
}

Future<void> showClientUpdateDialog(
  BuildContext context,
  ClientUpdateDecision decision,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: !decision.force,
    builder: (context) => PopScope(
      canPop: !decision.force,
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text(decision.title),
        content: Text(decision.message),
        actions: [
          if (!decision.force)
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('稍后再说'),
            ),
          FilledButton(
            onPressed: decision.installUri == null
                ? null
                : () => launchUrl(
                    decision.installUri!,
                    mode: LaunchMode.externalApplication,
                  ),
            child: Text(decision.installUri == null ? '请联系客服获取安装包' : '立即更新'),
          ),
        ],
      ),
    ),
  );
}
