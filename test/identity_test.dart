import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:allium/controller.dart';
import 'package:allium/core/identity.dart';
import 'package:allium/core/model.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/sync.dart';
import 'package:allium/platform.dart';
import 'package:allium/ui/app.dart' show userMessage;
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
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
        'key': 'legacy-secret' * 3,
        'peers': [
          {'address': 'http://127.0.0.1:1', 'key': 'never-import' * 3},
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

  test(
    'Stop and immediate restart cannot resume a stale SAF cleanup',
    () async {
      final store = create();
      await store.open();
      final entered = Completer<void>(), resume = Completer<void>();
      var generation = 10;
      final removed = <int>[];
      messenger.setMockMethodCallHandler(native, (call) async {
        final ticket = call.arguments['generation'] as int;
        if (call.method == 'list') return <String>[];
        if (call.method == 'read') {
          if (ticket == 10) {
            entered.complete();
            await resume.future;
          }
          return utf8.encode(legacy);
        }
        if (call.method == 'removeLegacyConfig') {
          if (ticket != generation) {
            throw PlatformException(code: 'folder_cancelled');
          }
          removed.add(ticket);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(native, null));
      AndroidSyncFolder folder(int ticket) =>
          AndroidSyncFolder('content://test/tree/isolated', ticket);
      final stale = syncFolder(
        store,
        folder(10),
        cancelled: () => generation != 10,
      );
      await entered.future;
      generation = 12;
      resume.complete();
      await stale;
      await expectLater(
        syncFolder(store, folder(11)),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'folder_cancelled',
          ),
        ),
      );
      await syncFolder(store, folder(12));
      expect(removed, [12]);
    },
  );

  test('SAF cleanup is scoped, follows publication, retries old writers and never deletes unrelated data', () async {
    await oldFile.writeAsString(legacy);
    final store = create();
    await store.open();
    final pin = store.identity.pin;
    final docs = <String, Uint8List>{
      'config.json': utf8.encode(legacy),
      'other.json': utf8.encode('untouched'),
    };
    final folder = AndroidSyncFolder('content://test/tree/isolated', 42);
    var attempts = 0;
    var failRead = false, failDelete = false, replaced = false;
    messenger.setMockMethodCallHandler(native, (call) async {
      final args = call.arguments as Map;
      expect(args['tree'], folder.tree);
      expect(args['generation'], 42);
      final path = args['path'] as String?;
      switch (call.method) {
        case 'list':
          return <String>[];
        case 'read':
          if (failRead && path == 'config.json') {
            throw PlatformException(code: 'files');
          }
          return docs[path];
        case 'write':
          expect(path, startsWith('cards/'));
          docs[path!] = args['bytes'];
          return null;
        case 'pruneAttachments':
          return null;
        case 'removeLegacyConfig':
          attempts++;
          expect(args.keys, unorderedEquals(['tree', 'generation', 'digest']));
          expect(docs.keys.any((name) => name.startsWith('cards/')), isTrue);
          if (failDelete) throw PlatformException(code: 'files');
          if (replaced) docs['config.json'] = utf8.encode('replacement');
          if (sha256.convert(docs['config.json']!).toString() ==
              Digest(args['digest']).toString()) {
            docs.remove('config.json');
          }
          return null;
        default:
          fail('Unexpected SAF operation: ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(native, null));
    final first = await store.addText('first');
    await syncFolder(store, folder);
    expect(docs['cards/${first.id}.json'], isNotNull);
    expect(docs.containsKey('config.json'), isFalse);
    for (final foreign in [
      'not json',
      jsonEncode({
        id: {'key': 'k' * 32, 'peers': []},
      }),
      jsonEncode({...jsonDecode(legacy), 'extra': 1}),
      jsonEncode({
        id: {...jsonDecode(legacy)[id], 'unrelated': 'keep'},
      }),
    ]) {
      docs['config.json'] = utf8.encode(foreign);
      await syncFolder(store, folder);
      expect(utf8.decode(docs['config.json']!), foreign);
    }
    expect(attempts, 1);
    docs['config.json'] = utf8.encode(legacy);
    replaced = true;
    await syncFolder(store, folder);
    expect(utf8.decode(docs['config.json']!), 'replacement');
    replaced = false;
    docs['config.json'] = utf8.encode(legacy);
    for (final read in [true, false]) {
      failRead = read;
      failDelete = !read;
      final card = await store.addText(
        'published despite cleanup failure $read',
      );
      await expectLater(syncFolder(store, folder), throwsFormatException);
      expect(docs['cards/${card.id}.json'], isNotNull);
      expect(utf8.decode(docs['config.json']!), legacy);
    }
    failDelete = false;
    await syncFolder(store, folder);
    expect(docs.containsKey('config.json'), isFalse);
    docs['config.json'] = utf8.encode(legacy);
    await syncFolder(store, folder);
    expect(docs.containsKey('config.json'), isFalse);
    expect(utf8.decode(docs['other.json']!), 'untouched');
    expect(store.identity.pin, pin);
    expect(store.config.peers, isEmpty);
  });

  test('failed revocation remains visible and durable until a verified retry commits', () async {
    var reject = false;
    final store = create(
      protect: (bytes, seal) async {
        if (reject && seal) throw FileSystemException('write failed');
        return protectIdentity(bytes, seal);
      },
    );
    await store.open();
    final target = Peer('127.0.0.1:1234', 'x' * 32, pin: 'b' * 64);
    final other = Peer('127.0.0.1:1235', 'y' * 32, pin: 'c' * 64);
    store.config.peers.addAll([target, other]);
    await store.saveConfig();
    final before = await privateFile.readAsBytes();
    final app = AppController(store, PlatformServices(store));
    stores.remove(store);
    addTearDown(app.close);
    reject = true;
    final error = app.errors.stream.first;
    await app.run(() => app.forgetPeer(target));
    expect(userMessage(await error), contains('Device still paired'));
    expect(store.config.peers, [target, other]);
    expect(await privateFile.readAsBytes(), before);
    final reopened = create();
    await reopened.open();
    expect(reopened.config.peers.map((p) => p.key), [target.key, other.key]);
    reject = false;
    // No real discovery/listener on the test host.
    store.config.mode = 'syncthing';
    await app.forgetPeer(target);
    expect(store.config.peers, [other]);
    final after = create();
    await after.open();
    expect(after.config.peers.single.key, other.key);
    expect(after.identity.pin, store.identity.pin);
  });

  test('release manifest disables plaintext and backup', () async {
    final xml = await File('android/app/src/main/AndroidManifest.xml')
        .readAsString();
    expect(xml, contains('android:usesCleartextTraffic="false"'));
    expect(xml, contains('android:allowBackup="false"'));
  });
}
