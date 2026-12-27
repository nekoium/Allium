import 'dart:convert';
import 'dart:io';

import 'package:allium/core/model.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

import 'lan_fixture.dart';

void main() {
  late Directory temp;
  final stores = <CardStore>[];
  final servers = <PeerSync>[];
  double now = 200000000;
  Future<CardStore> store(String name) async {
    final s = CardStore(
      Directory('${temp.path}/$name'),
      const Uuid().v4(),
      clock: () => now,
    );
    await s.open();
    stores.add(s);
    return s;
  }

  setUp(() async {
    await Directory('.tmp').create(recursive: true);
    temp = await Directory('.tmp').createTemp('core-');
    now = 200000000;
  });
  tearDown(() async {
    for (final s in servers) {
      await s.close();
    }
    servers.clear();
    for (final s in stores) {
      await s.close();
    }
    stores.clear();
    await temp.delete(recursive: true);
  });

  test(
    'persists JSON, text edits preserve TTL; exact 24h expiry purges the file',
    () async {
      final a = await store('a');
      final card = await a.addText('hello');
      now += 1000;
      await a.edit(card.id, 'edited');
      expect(a.cards.single.timestamp, card.timestamp);
      final b = CardStore(a.directory, a.deviceId, clock: () => now);
      await b.open();
      stores.add(b);
      expect(b.cards.single.text, 'edited');
      now = card.timestamp + ttlMs - 1;
      await b.expire();
      expect(b.cards, hasLength(1));
      now += 1;
      await b.expire();
      expect(b.cards, isEmpty);
      expect(b.records, isEmpty);
      expect(
        File('${b.directory.path}/cards/${card.id}.json').existsSync(),
        isFalse,
      );
      await b.merge([card]);
      expect(b.cards, isEmpty);
      expect(b.records, isEmpty);
      expect(
        File('${b.directory.path}/cards/${card.id}.json').existsSync(),
        isFalse,
      );
    },
  );

  test(
    'manual deletion tombstone blocks stale edits for 24h then is purged',
    () async {
      final a = await store('a');
      final card = await a.addText('gone');
      await a.delete(card.id);
      final file = File('${a.directory.path}/cards/${card.id}.json');
      expect(a.records.single.deleted, isTrue);
      expect(file.existsSync(), isTrue);
      now = card.timestamp + ttlMs - 1;
      await a.merge([card.change(text: 'stale edit', writer: 'x')]);
      await a.scan();
      expect(a.cards, isEmpty);
      expect(a.records.single.deleted, isTrue);
      expect(file.existsSync(), isTrue);
      now += 1;
      await a.scan();
      expect(a.records, isEmpty);
      expect(file.existsSync(), isFalse);
    },
  );

  test(
    'scan and merge ignore incoming expired cards without tombstones',
    () async {
      final a = await store('a');
      final old = CardRecord(
        id: const Uuid().v4(),
        kind: 'text',
        timestamp: now - ttlMs,
        revision: 1,
        writer: a.deviceId,
        text: 'old',
      );
      await a.merge([old]);
      expect(a.records, isEmpty);
      final file = File('${a.directory.path}/cards/${old.id}.json');
      expect(file.existsSync(), isFalse);
      await file.writeAsString(old.canonical);
      await a.scan();
      expect(a.records, isEmpty);
      expect(file.existsSync(), isFalse);
      final tombstone = old.change(deleted: true, writer: a.deviceId);
      await a.merge([tombstone]);
      expect(file.existsSync(), isFalse);
      await file.writeAsString(tombstone.canonical);
      await a.scan();
      expect(a.records, isEmpty);
      expect(file.existsSync(), isFalse);
    },
  );

  test('cold open does not rewrite an unchanged config', () async {
    final a = await store('a');
    final file = File('${a.directory.path}/config.json');
    file.setLastModifiedSync(DateTime(2000));
    final before = file.lastModifiedSync();
    final b = CardStore(a.directory, a.deviceId, clock: () => now);
    await b.open();
    stores.add(b);
    expect(file.lastModifiedSync(), before);
  });

  test(
    'cold open migrates folder once without granting background access',
    () async {
      final a = await store('a');
      final file = File('${a.directory.path}/config.json');
      await a.privateFile.delete();
      await file.writeAsString(
        jsonEncode({
          a.deviceId: {...a.config.toJson(), 'folder': '${temp.path}/shared'},
        }),
      );
      final b = CardStore(a.directory, a.deviceId, clock: () => now);
      await b.open();
      stores.add(b);
      expect(b.config.legacyBackgroundChoice, isNull);
      expect(b.config.toJson(), isNot(contains('backgroundSync')));
      expect(jsonDecode(await file.readAsString()), {'localIdentity': 2});
      file.setLastModifiedSync(DateTime(2000));
      final before = file.lastModifiedSync();
      final c = CardStore(a.directory, a.deviceId, clock: () => now);
      await c.open();
      stores.add(c);
      expect(file.lastModifiedSync(), before);
    },
  );

  test(
    'drag adjusts only moved timestamp and TTL; middle, bottom and top',
    () async {
      final a = await store('a');
      final one = await a.addText('one');
      now += 100;
      final two = await a.addText('two');
      now += 100;
      final three = await a.addText('three');
      await a.move(one.id, 1);
      expect(a.cards.map((c) => c.text), ['three', 'one', 'two']);
      expect(a.cards[1].timestamp, (three.timestamp + two.timestamp) / 2);
      expect(
        a.records.firstWhere((c) => c.id == two.id).timestamp,
        two.timestamp,
      );
      await a.move(three.id, 2);
      expect(a.cards.last.timestamp, two.timestamp - 1);
      now += 100;
      await a.move(three.id, 0);
      expect(a.cards.first.id, three.id);
      expect(() => timestampBetween(1, 1, now), throwsStateError);
    },
  );

  test('concurrent edits converge deterministically and deletion absorbs newer edits', () async {
    final a = await store('a'), b = await store('b');
    final card = await a.addText('base');
    await b.merge(a.records);
    await a.edit(card.id, 'A');
    await b.edit(card.id, 'B');
    final oldA = a.records.toList(), oldB = b.records.toList();
    await a.merge(oldB);
    await b.merge(oldA);
    expect(a.cards.single.canonical, b.cards.single.canonical);
    await a.delete(card.id);
    await b.edit(card.id, 'late');
    await b.merge(a.records);
    await a.merge(b.records);
    expect(a.cards, isEmpty);
    expect(b.cards, isEmpty);
  });

  test('invalid schema, traversal, corrupt external JSON and hash mismatch rejected', () async {
    final a = await store('a');
    final card = await a.addText('safe');
    await File('${a.directory.path}/cards/${card.id}.json').writeAsString('{');
    await a.scan();
    expect(a.cards.single.text, 'safe');
    expect(
      () => CardRecord.fromJson({...card.toJson(), 'timestamp': double.nan}),
      throwsFormatException,
    );
    expect(() => a.imageFile('../../x'), throwsFormatException);
    expect(
      () => Peer('https://user:pass@localhost:42', 'a' * 32, pin: 'a' * 64),
      throwsFormatException,
    );
    expect(
      () => Peer('https://localhost:42/path', 'a' * 32, pin: 'a' * 64),
      throwsFormatException,
    );
    await expectLater(
      a.putImage('${'0' * 64}.png', [137, 80, 78, 71, 13, 10, 26, 10]),
      throwsFormatException,
    );
  });

  test('three peers sync offline creation, images, edits and deletes with a sleeping peer', () async {
    final a = await store('a'), b = await store('b'), c = await store('c');
    for (final s in [b, c]) {
      final server = PeerSync(s);
      await server.start(address: InternetAddress.loopbackIPv4, port: 0);
      servers.add(server);
      a.config.peers.add(
        Peer('127.0.0.1:${server.port}', s.grant, pin: s.identity.pin),
      );
    }
    a.config.peers.add(Peer('127.0.0.1:1', 'a' * 32, pin: 'a' * 64));
    final text = await a.addText('offline');
    await b.addText('from B');
    final image = await a.addImage(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==',
      ),
      name: '旅 🧅.png',
    );
    final sync = PeerSync(a);
    await sync.sync();
    expect(b.cards.map((c) => c.id), contains(text.id));
    expect(await c.imageFile(image.image!).exists(), isTrue);
    expect(c.cards.singleWhere((r) => r.id == image.id).lookupName, '旅 🧅.png');
    final folder = DirectorySyncFolder(Directory('${temp.path}/shared-images'));
    await syncFolder(c, folder);
    final d = await store('d');
    await syncFolder(d, folder);
    expect(d.cards.singleWhere((r) => r.id == image.id).lookupName, '旅 🧅.png');
    final old = CardRecord.fromJson(image.toJson()..remove('imageName'));
    final moved = old.change(writer: b.deviceId, timestamp: now - 1);
    for (final result in [winner(moved, image), winner(image, moved)]) {
      expect(result.timestamp, now - 1);
      expect(result.lookupName, '旅 🧅.png');
    }
    await sync.sync();
    expect(c.cards.map((c) => c.text), contains('from B'));
    await a.delete(text.id);
    await sync.sync();
    expect(b.cards.any((r) => r.id == text.id), isFalse);
    expect(sync.errors.keys, contains('https://127.0.0.1:1'));
  });

  test(
    'HTTP refuses unauthenticated peers and invalid records without mutation',
    () async {
      final a = await store('a');
      final server = PeerSync(a);
      await server.start(address: InternetAddress.loopbackIPv4, port: 0);
      servers.add(server);
      final client = a.client;
      final req = await client.getUrl(
        Uri.parse('https://127.0.0.1:${server.port}/v1/records'),
      );
      final res = await req.close();
      expect(res.statusCode, 401);
      await res.drain<void>();
      final bad = await client.postUrl(
        Uri.parse('https://127.0.0.1:${server.port}/v1/records'),
      );
      bad.headers.set('Authorization', 'Bearer ${a.grant}');
      bad.write('[{}]');
      final result = await bad.close();
      expect(result.statusCode, 400);
      await result.drain<void>();
      expect(a.records, isEmpty);
      client.close(force: true);
    },
  );

  test('file blobs are content addressed, validated and purged', () async {
    final a = await store('a');
    final file = File('${temp.path}/input')..writeAsBytesSync([5, 6, 7]);
    final first = await a.addAttachment(file, name: '../sample.pdf');
    final second = await a.addAttachment(file, name: 'another.pdf');
    expect(first.name, '.._sample.pdf');
    expect(first.file, second.file);
    expect(CardRecord.fromJson(first.toJson()).canonical, first.canonical);
    for (final name in ['../bad', 'CON.txt', 'bad\\name', 'any.']) {
      expect(
        () => CardRecord.fromJson({...first.toJson(), 'name': name}),
        throwsFormatException,
      );
    }
    await expectLater(
      a.putAttachment('${'0' * 64}.bin', file.openRead()),
      throwsFormatException,
    );
    await expectLater(
      a.putAttachment(
        first.file!,
        Stream.fromIterable(List.filled(21, List.filled(1024 * 1024, 0))),
      ),
      throwsRangeError,
    );
    expect(await Directory('${a.directory.path}/files').list().length, 1);
    final blob = a.attachmentFile(first.file!);
    await blob.setLastModified(DateTime(2000));
    final export = await a.exportAttachment(first);
    now += ttlMs;
    await a.expire();
    expect(a.cards, isEmpty);
    expect(await blob.exists(), isFalse);
    expect(await export.exists(), isFalse);
  });

  test(
    'LAN streams file cards both directions and keeps old clients compatible',
    () async {
      final a = await store('a'), b = await store('b');
      final file = File('${temp.path}/report.csv')..writeAsBytesSync([3, 2, 1]);
      final outbound = await a.addAttachment(file);
      final empty = File('${temp.path}/empty.zip')..createSync();
      final inbound = await b.addAttachment(empty);
      await b.addText('still compatible');
      final server = PeerSync(b);
      await server.start(address: InternetAddress.loopbackIPv4, port: 0);
      servers.add(server);
      final sync = PeerSync(a);
      servers.add(sync);
      a.config.peers.add(
        Peer('127.0.0.1:${server.port}', b.grant, pin: b.identity.pin),
      );
      await sync.sync();
      expect(sync.errors, isEmpty);
      expect(a.cards.map((c) => c.id), contains(inbound.id));
      expect(await a.attachmentFile(inbound.file!).length(), 0);
      expect(b.cards.map((c) => c.id), contains(outbound.id));
      expect(await b.attachmentFile(outbound.file!).readAsBytes(), [3, 2, 1]);
      final client = b.client;
      addTearDown(() => client.close(force: true));
      final req = await client.getUrl(
        Uri.parse('https://127.0.0.1:${server.port}/v1/records'),
      );
      req.headers.set('Authorization', 'Bearer ${b.grant}');
      final res = await req.close();
      expect(
        decodeRecords(await readLimited(res, 4096)).single.text,
        'still compatible',
      );
    },
  );

  test('folder waits for file bytes, then copies and expires them', () async {
    final a = await store('a'), b = await store('b');
    final source = File('${temp.path}/data.json')
      ..writeAsStringSync('{"example":1}');
    final card = await a.addAttachment(source);
    final folder = DirectorySyncFolder(Directory('${temp.path}/shared'));
    await folder.write('cards/${card.id}.json', utf8.encode(card.canonical));
    await syncFolder(b, folder);
    expect(b.cards, isEmpty);
    await syncFolder(a, folder);
    await syncFolder(b, folder);
    expect(b.cards.single.name, 'data.json');
    expect(await b.attachmentFile(card.file!).readAsString(), '{"example":1}');
    final sharedBlob = File('${temp.path}/shared/files/${card.file}');
    await sharedBlob.setLastModified(DateTime(2000));
    now += ttlMs;
    await syncFolder(b, folder);
    expect(b.cards, isEmpty);
    expect(await sharedBlob.exists(), isFalse);
  });

  test('Syncthing folder imports originals, merges concurrent JSON, preserves device configs', () async {
    final a = await store('a'), b = await store('b');
    final folder = DirectorySyncFolder(Directory('${temp.path}/shared'));
    a.config.notifications = false;
    await a.saveConfig();
    final card = await a.addText('folder');
    await syncFolder(a, folder);
    await syncFolder(b, folder);
    expect(b.cards.single.text, 'folder');
    expect(b.config.notifications, isTrue);
    await b.edit(card.id, 'from b');
    await syncFolder(b, folder);
    await syncFolder(a, folder);
    expect(a.cards.single.text, 'from b');
    await a.delete(card.id);
    await syncFolder(a, folder);
    await syncFolder(b, folder);
    expect(b.cards, isEmpty);
    expect(await folder.read('config.json'), isNull);
    expect(a.config.notifications, isFalse);
  });
  test('Syncthing folder purges expired records', () async {
    final a = await store('a');
    final folder = DirectorySyncFolder(Directory('${temp.path}/shared'));
    final card = await a.addText('short lived');
    final dead = await a.addText('deleted');
    await a.delete(dead.id);
    await syncFolder(a, folder);
    expect(
      File('${temp.path}/shared/cards/${card.id}.json').existsSync(),
      isTrue,
    );
    expect(
      File('${temp.path}/shared/cards/${dead.id}.json').existsSync(),
      isTrue,
    );
    now = card.timestamp + ttlMs;
    await syncFolder(a, folder);
    expect(
      File('${temp.path}/shared/cards/${card.id}.json').existsSync(),
      isFalse,
    );
    expect(
      File('${temp.path}/shared/cards/${dead.id}.json').existsSync(),
      isFalse,
    );
    expect(a.records, isEmpty);
    // A stale offline folder must also be cleaned without importing its records.
    await folder.write('cards/${card.id}.json', utf8.encode(card.canonical));
    await folder.write(
      'cards/${dead.id}.json',
      utf8.encode(dead.change(deleted: true, writer: a.deviceId).canonical),
    );
    await syncFolder(a, folder);
    expect(await folder.list('cards'), isEmpty);
    expect(a.records, isEmpty);
  });
}
