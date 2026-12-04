import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/contacts/device_contacts.dart';
import 'package:permission_handler/permission_handler.dart';

void main() {
  test('drops empty and duplicate numbers then sorts names', () {
    final contacts = normalizeDeviceContacts([
      const DeviceContact(
        name: ' 乙 ',
        phones: [' 13800000001 ', '13800000001', ''],
      ),
      const DeviceContact(name: '甲', phones: ['13800000000']),
      const DeviceContact(name: '空', phones: ['  ']),
      const DeviceContact(name: '', phones: ['13900000000']),
    ]);
    expect(contacts.map((contact) => contact.name).toList(), [
      '13900000000',
      '乙',
      '甲',
    ]);
    expect(contacts[1].phones, ['13800000001']);
  });

  test('caps the snapshot', () {
    final contacts = normalizeDeviceContacts([
      for (var i = 0; i < 20; i++) DeviceContact(name: 'n$i', phones: ['1$i']),
    ], limit: 5);
    expect(contacts, hasLength(5));
  });

  test('load returns a granted snapshot', () async {
    final book = DeviceContactsBook(
      requestPermission: () async => PermissionStatus.granted,
      readContacts: () async => const [
        DeviceContact(name: '甲', phones: ['13800000000']),
      ],
    );
    final snapshot = await book.load();
    expect(snapshot.granted, isTrue);
    expect(snapshot.status, 'granted');
    expect(snapshot.contacts.single.phones, ['13800000000']);
    expect(snapshot.toJson()['contacts'], [
      {
        'name': '甲',
        'phones': ['13800000000'],
      },
    ]);
  });

  test('load skips read when denied', () async {
    var read = false;
    final book = DeviceContactsBook(
      requestPermission: () async => PermissionStatus.denied,
      readContacts: () async {
        read = true;
        return const [];
      },
    );
    final snapshot = await book.load();
    expect(snapshot.granted, isFalse);
    expect(snapshot.status, 'denied');
    expect(snapshot.contacts, isEmpty);
    expect(read, isFalse);
  });

  test('limited iOS access still reads contacts', () async {
    final book = DeviceContactsBook(
      requestPermission: () async => PermissionStatus.limited,
      readContacts: () async => const [
        DeviceContact(name: '甲', phones: ['1']),
      ],
    );
    final snapshot = await book.load();
    expect(snapshot.granted, isTrue);
    expect(snapshot.status, 'limited');
    expect(snapshot.contacts, hasLength(1));
  });

  test('openSystemSettings uses the injected opener', () async {
    var opened = 0;
    final book = DeviceContactsBook(
      requestPermission: () async => PermissionStatus.denied,
      readContacts: () async => const [],
      openSettings: () async {
        opened += 1;
        return true;
      },
    );
    expect(await book.openSystemSettings(), isTrue);
    expect(opened, 1);
  });
}
