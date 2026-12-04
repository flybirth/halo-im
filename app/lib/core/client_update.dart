/// What the phone should do with `/front/api/client/version`.
/// Android and iOS share this decision. The server already compared versions.
class ClientUpdateDecision {
  const ClientUpdateDecision({
    required this.force,
    required this.prompt,
    required this.versionName,
    required this.notes,
    required this.url,
  });

  final bool force;
  final bool prompt;
  final String versionName;
  final String notes;
  final String url;

  bool get visible => force || prompt;

  String get title {
    final version = versionName.isEmpty ? '' : ' $versionName';
    return force ? '需要安装新版本$version' : '发现新版本$version';
  }

  String get message {
    if (notes.isNotEmpty) return notes;
    return force ? '当前版本已停用，请安装新版本。' : '发现新版本，建议更新后继续使用。';
  }

  Uri? get installUri {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    return uri;
  }

  factory ClientUpdateDecision.fromRelease(Map<String, dynamic> release) {
    bool flag(Object? value) => value == true || value == 1 || value == '1';
    final force = flag(release['force_update']);
    final wgt = '${release['update_type'] ?? ''}' == 'wgt';
    return ClientUpdateDecision(
      force: force,
      prompt: !force && flag(release['prompt_update']),
      versionName:
          '${release['notice_version'] ?? release['version_name'] ?? ''}'
              .trim(),
      notes: '${release['release_notes'] ?? ''}'.trim(),
      // A uni-app hot-update package cannot be installed by this client.
      url: wgt ? '' : '${release['download_url'] ?? ''}'.trim(),
    );
  }
}
