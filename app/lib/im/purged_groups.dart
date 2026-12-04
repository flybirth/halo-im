import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../core/session_vault.dart';

/// A left or kicked group the user removed from the inbox.
/// New messages must not bring that conversation back until they rejoin.
bool departedGroupStaysHidden({
  required String? groupId,
  required Set<String> purged,
  required bool memberAgain,
}) {
  final id = groupId ?? '';
  if (id.isEmpty || memberAgain) return false;
  return purged.contains(id);
}

String purgedGroupFileName(String userId) {
  final buffer = StringBuffer();
  for (final unit in userId.codeUnits) {
    buffer.write(unit.toRadixString(16).padLeft(4, '0'));
  }
  return '$buffer.json';
}

class PurgedGroupIds {
  PurgedGroupIds({Future<Directory> Function()? directory})
    : _directory = directory;

  final Future<Directory> Function()? _directory;
  final Map<String, Set<String>> _memory = {};
  final Map<String, Future<void>> _tails = {};

  Future<T> _locked<T>(String userId, Future<T> Function() action) {
    final gate = Future<void>.sync(() {});
    final previous = _tails[userId] ?? gate;
    final result = previous.catchError((Object _) {}).then((_) => action());
    _tails[userId] = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<Set<String>> read(String userId) {
    if (userId.isEmpty) return Future<Set<String>>.value({});
    return _locked(userId, () async {
      await _load(userId);
      return Set<String>.of(_memory[userId]!);
    });
  }

  Future<void> _load(String userId) async {
    if (_memory.containsKey(userId)) return;
    final raw = kIsWeb
        ? await const PlatformSecretStore().read(
            'halo_purged_${purgedGroupFileName(userId)}',
          )
        : await _readFile(userId);
    if (raw == null) {
      _memory[userId] = {};
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      final ids = <String>{};
      if (decoded is List) {
        for (final item in decoded) {
          if (item is String && item.isNotEmpty && item.length <= 128) {
            ids.add(item);
          }
        }
      }
      _memory[userId] = ids;
    } catch (_) {
      _memory[userId] = {};
    }
  }

  Future<String?> _readFile(String userId) async {
    final file = await _file(userId);
    return await file.exists() ? file.readAsString() : null;
  }

  Future<void> add(String userId, String groupId) {
    if (userId.isEmpty || groupId.isEmpty) return Future<void>.value();
    return _locked(userId, () async {
      await _load(userId);
      final next = Set<String>.of(_memory[userId]!)..add(groupId);
      await _write(userId, next);
      _memory[userId] = next;
    });
  }

  Future<void> remove(String userId, String groupId) {
    if (userId.isEmpty || groupId.isEmpty) return Future<void>.value();
    return _locked(userId, () async {
      await _load(userId);
      final current = _memory[userId]!;
      if (!current.contains(groupId)) return;
      final next = Set<String>.of(current)..remove(groupId);
      await _write(userId, next);
      _memory[userId] = next;
    });
  }

  Future<Directory> _root() async {
    final base = await (_directory ?? getApplicationDocumentsDirectory)();
    final dir = Directory(
      '${base.path}${Platform.pathSeparator}linkx-purged-groups',
    );
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File> _file(String userId) async {
    final root = await _root();
    return File(
      '${root.path}${Platform.pathSeparator}${purgedGroupFileName(userId)}',
    );
  }

  Future<void> _write(String userId, Set<String> ids) async {
    final list = ids.toList()..sort();
    if (kIsWeb) {
      await const PlatformSecretStore().write(
        'halo_purged_${purgedGroupFileName(userId)}',
        jsonEncode(list),
      );
      return;
    }
    final file = await _file(userId);
    final part = File('${file.path}.part');
    await part.writeAsString(jsonEncode(list), flush: true);
    try {
      // rename replaces the destination in place. Deleting it first would
      // drop the saved list if the process dies before the new name lands.
      await part.rename(file.path);
    } catch (_) {
      if (await part.exists()) {
        try {
          await part.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }
}
