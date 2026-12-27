import 'dart:convert';
import 'dart:io';

import 'package:allium/core/identity.dart';
import 'package:allium/core/model.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

void main() {
  late Directory root, content;
  late File privateFile, oldFile;
  late String id, legacy;
  final stores = <CardStore>[];
  CardStore create({Protect protect = protectIdentity}) {
    final store = CardStore(
      content,
      id,
      privateFile: privateFile,
      protect: protect,
    );
    stores.add(store);
    return store;
  }

  setUp(() async {
    await Directory('.tmp').create(recursive: true);
    root = await Directory('.tmp').createTemp('identity-');
    content = await Directory('${root.path}/content').create();
    privateFile = File('${root.path}/private/identity.v2');
    oldFile = File('${content.path}/config.json');
    id = const Uuid().v4();
    legacy = jsonEncode({
      id: {
        'key': 'legacy-secret',
        'peers': [
          {'address': 'http://127.0.0.1:1', 'key': 'never-import'},
        ],
        'mode': 'syncthing',
        'folder': 'Selected',
        'notifications': false,
        'port': 9527,
      },
    });
  });
  tearDown(() async {
    for (final store in stores) {
      await store.close();
    }
    stores.clear();
    await root.delete(recursive: true);
  });

  test('clean install, normal upgrades and unpair retain identity; no trust rollback', () async {
    final first = create();
    await first.open();
    expect(first.config.needsPairing, isFalse);
    final pin = first.identity.pin;
    final peer = Peer('127.0.0.1:12345', 'k' * 32, pin: 'a' * 64);
    first.config.peers.add(peer);
    await first.saveConfig();
    final persisted = await privateFile.readAsBytes();
    if (Platform.isWindows) {
      final raw = latin1.decode(persisted);
      expect(raw, isNot(contains(peer.key)));
      expect(raw, isNot(contains('PRIVATE KEY')));
      final modified = await privateFile.readAsBytes();
      modified[modified.length - 1] ^= 1;
      await expectLater(protectIdentity(modified, false), throwsStateError);
    }
    for (var upgrade = 0; upgrade < 2; upgrade++) {
      await oldFile.writeAsString(legacy);
      final reopened = create();
      await reopened.open();
      expect(reopened.identity.pin, pin);
      expect(reopened.config.peers.single.toJson(), peer.toJson());
      expect(reopened.config.needsPairing, isFalse);
      expect(await privateFile.readAsBytes(), persisted);
      if (upgrade == 1) {
        reopened.config.peers.clear();
        await reopened.saveConfig();
      }
    }
    await oldFile.writeAsString(legacy);
    final last = create();
    await last.open();
    expect(last.config.peers, isEmpty);
    expect(last.identity.pin, pin);
    await privateFile.delete();
    await expectLater(create().open(), throwsStateError);
    expect(await privateFile.exists(), isFalse);
  });

  test('failed writes, failed verification and crash after commit preserve legacy data until recovery', () async {
    await oldFile.writeAsString(legacy);
    await expectLater(
      create(protect: (_, _) async => throw StateError('unavailable')).open(),
      throwsStateError,
    );
    expect(await oldFile.readAsString(), legacy);
    expect(await privateFile.exists(), isFalse);
    await expectLater(
      create(protect: (bytes, seal) async => seal ? bytes : utf8.encode('bad'))
          .open(),
      throwsStateError,
    );
    expect(await privateFile.exists(), isFalse);
    expect(await oldFile.readAsString(), legacy);
    var opens = 0;
    final interrupted = create(
      protect: (bytes, seal) async {
        if (!seal && ++opens == 2) throw StateError('interrupted');
        return protectIdentity(bytes, seal);
      },
    );
    await expectLater(interrupted.open(), throwsStateError);
    expect(await oldFile.readAsString(), legacy);
    expect(await privateFile.exists(), isTrue);
    final resumed = create();
    await resumed.open();
    expect(resumed.identity.pin, interrupted.identity.pin);
    expect(resumed.config.needsPairing, isTrue);
    expect(resumed.config.peers, isEmpty);
    expect(resumed.config.folder, 'Selected');
    expect(resumed.config.notifications, isFalse);
    expect(await oldFile.readAsString(), isNot(contains('secret')));
  });

  test('migration keeps cards and attachments and never republishes folder credentials', () async {
    final seed = create();
    await seed.open();
    await seed.addText('keep this');
    final file = await File('${root.path}/example.txt')
        .writeAsString('original bytes');
    final card = await seed.addAttachment(file);
    await privateFile.delete();
    await oldFile.writeAsString(legacy);
    final migrated = create();
    await migrated.open();
    expect(migrated.cards.any((c) => c.text == 'keep this'), isTrue);
    expect(
      await migrated.attachmentFile(card.file!).readAsString(),
      'original bytes',
    );
    await expectLater(
      syncFolder(migrated, DirectorySyncFolder(root)),
      throwsFormatException,
    );
    await expectLater(
      syncFolder(migrated, DirectorySyncFolder(privateFile.parent)),
      throwsFormatException,
    );
    final shared = Directory('${root.path}/shared');
    final folder = DirectorySyncFolder(shared);
    for (var i = 0; i < 2; i++) {
      await folder.write('config.json', utf8.encode(legacy));
      await syncFolder(migrated, folder);
      expect(await folder.read('config.json'), isNull);
      expect(migrated.config.peers, isEmpty);
      await for (final entry in shared.list(recursive: true)) {
        if (entry is! File) continue;
        expect(entry.path, matches(RegExp(r'[/\\](cards|files|images)[/\\]')));
        final text = await entry.readAsString();
        for (final secret in [
          'legacy-secret',
          'never-import',
          'Selected',
          'PRIVATE KEY',
          migrated.identity.pin,
        ]) {
          expect(text, isNot(contains(secret)));
        }
      }
    }
  });

  test('release manifest disables plaintext and backup', () async {
    final xml = await File('android/app/src/main/AndroidManifest.xml')
        .readAsString();
    expect(xml, contains('android:usesCleartextTraffic="false"'));
    expect(xml, contains('android:allowBackup="false"'));
  });
}
