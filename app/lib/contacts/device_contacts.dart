import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:permission_handler/permission_handler.dart';

class DeviceContact {
  const DeviceContact({required this.name, required this.phones});
  final String name;
  final List<String> phones;

  Map<String, dynamic> toJson() => {'name': name, 'phones': phones};
}

class DeviceContactsSnapshot {
  const DeviceContactsSnapshot({
    required this.granted,
    required this.status,
    this.contacts = const [],
  });
  final bool granted;
  final String status;
  final List<DeviceContact> contacts;

  Map<String, dynamic> toJson() => {
    'granted': granted,
    'status': status,
    'contacts': [for (final contact in contacts) contact.toJson()],
  };
}

const deviceContactsLimit = 1500;

List<DeviceContact> normalizeDeviceContacts(
  Iterable<DeviceContact> source, {
  int limit = deviceContactsLimit,
}) {
  final seen = <String>{};
  final contacts = <DeviceContact>[];
  for (final contact in source) {
    final phones = <String>[];
    for (final raw in contact.phones) {
      final phone = raw.trim();
      if (phone.isEmpty) continue;
      final key = phone.replaceAll(RegExp(r'\s+'), '');
      if (key.isEmpty || !seen.add('${contact.name.trim()}|$key')) continue;
      phones.add(phone);
    }
    if (phones.isEmpty) continue;
    final name = contact.name.trim();
    contacts.add(
      DeviceContact(name: name.isEmpty ? phones.first : name, phones: phones),
    );
    if (contacts.length >= limit) break;
  }
  contacts.sort(
    (left, right) =>
        left.name.toLowerCase().compareTo(right.name.toLowerCase()),
  );
  return contacts;
}

class DeviceContactsBook {
  DeviceContactsBook({
    Future<PermissionStatus> Function()? requestPermission,
    Future<List<DeviceContact>> Function()? readContacts,
    Future<bool> Function()? openSettings,
  }) : _requestPermission = requestPermission ?? Permission.contacts.request,
       _readContacts = readContacts ?? _pluginContacts,
       _openSettings = openSettings ?? openAppSettings;

  final Future<PermissionStatus> Function() _requestPermission;
  final Future<List<DeviceContact>> Function() _readContacts;
  final Future<bool> Function() _openSettings;

  Future<DeviceContactsSnapshot> load() async {
    final status = await _requestPermission();
    final granted = status.isGranted || status.isLimited;
    if (!granted) {
      return DeviceContactsSnapshot(granted: false, status: status.name);
    }
    return DeviceContactsSnapshot(
      granted: true,
      status: status.name,
      contacts: await _readContacts(),
    );
  }

  Future<bool> openSystemSettings() => _openSettings();
}

Future<List<DeviceContact>> _pluginContacts() async {
  final rows = await FlutterContacts.getContacts(withProperties: true);
  return normalizeDeviceContacts([
    for (final row in rows)
      DeviceContact(
        name: row.displayName,
        phones: [for (final phone in row.phones) phone.number],
      ),
  ]);
}
