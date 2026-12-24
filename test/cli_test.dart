import 'dart:convert';
import 'dart:io';

import 'package:allium/cli.dart';
import 'package:allium/core/model.dart';
import 'package:allium/core/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late CardStore store;
  late double now;

  setUp(() async {
    now = DateTime.now().millisecondsSinceEpoch.toDouble();
    await Directory('.tmp').create(recursive: true);
    root = await Directory('.tmp').createTemp('cli-');
    store = CardStore(
      Directory(p.join(root.path, 'store')),
      '11111111-1111-4111-8111-111111111111',
      clock: () => now,
    );
    await store.open();
  });
  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });

  Future<Map<String, dynamic>> call(List<String> args, [int code = 0]) async {
    final result = await runCli(store, [root.absolute.path, ...args, '--json']);
    expect(result[0], '$code', reason: result);
    return jsonDecode(result.substring(1));
  }

  test(
    'local receipts, literal search, filters, expiry and full text',
    () async {
      final text = '${'a' * 140} [+] 🧅 café';
      final receipt = await call(['send', '--text', text]);
      expect(receipt['delivery'], 'local');
      final id = receipt['sent'].single['id'];
      now += 1000;
      await call(['send', '--text', 'Second']);
      expect(
        (await call([
          'list',
          '--type',
          'text',
          '--limit',
          '1',
        ]))['cards'].single['text'],
        'Second',
      );
      expect((await call(['search', '[+] 🧅 CAFÉ']))['cards'].single['id'], id);
      expect((await call(['get', id]))['card']['text'], text);
      final since = DateTime.fromMillisecondsSinceEpoch(
        now.toInt(),
        isUtc: true,
      ).toIso8601String();
      expect((await call(['list', '--since', since]))['cards'], hasLength(1));
      await call(['list', '--limit', '-1'], 2);
      await call(['status', '--yes'], 2);
      expect(
        (await call(['status'])).keys,
        unorderedEquals(['mode', 'configured', 'cards', 'pending']),
      );
      now += ttlMs;
      await call(['get', id], 3);
      expect((await call(['list']))['cards'], isEmpty);
    },
  );

  test('delete requires exact active ID and explicit confirmation, writes tombstone', () async {
    final card = await store.addText('Keep until confirmed');
    await call(['delete', '*', '--yes'], 2);
    await call(['delete', card.id, '--yes', 'other'], 2);
    await call(['delete', card.id], 4);
    expect(store.cards.single.id, card.id);
    await call(['delete', card.id, '--yes']);
    expect(store.records.single.deleted, isTrue);
    await call(['delete', card.id, '--yes'], 3);
  });

  test('batch preflight, partial failures, relative paths and exclusive verified export', () async {
    const name = '你好 1.txt';
    await File(p.join(root.path, name)).writeAsString('hello');
    await call(['send', '--file', name, '--file', 'missing'], 3);
    expect(store.cards, isEmpty);
    final result = await call(['send', '--file', name, '--image', name], 2);
    final id = result['sent'].single['id'];
    expect(
      (await call(['search', '你好', '--type', 'file']))['cards'].single['id'],
      id,
    );
    await call(['get', id, '--export', 'copy']);
    expect(await File(p.join(root.path, 'copy')).readAsString(), 'hello');
    await call(['get', id, '--export', 'copy'], 5);
    final cached = await store.exportAttachment(store.cards.single);
    await cached.writeAsString('altered');
    expect(
      (await call(['get', id, '--export', 'unsafe'], 5))['error'],
      'integrity_error',
    );
    expect(await File(p.join(root.path, 'unsafe')).exists(), isFalse);
  });

  test('image names survive restart without becoming export paths', () async {
    const name = '旅 🧅 [+] CAFÉ.PNG';
    final dir = await Directory(p.join(root.path, 'private')).create();
    final file = File(p.join(dir.path, name));
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==',
    );
    await file.writeAsBytes(bytes);
    final sent = (await call([
      'send',
      '--image',
      file.absolute.path,
    ]))['sent'].single;
    expect(sent['name'], name);
    expect(store.cards.single.canonical, isNot(contains('private')));
    final legacy = await store.addImage(bytes);
    await store.close();
    store = CardStore(store.directory, store.deviceId, clock: () => now);
    await store.open();
    expect((await call(['get', legacy.id]))['card'], isNot(contains('name')));
    expect((await call(['get', sent['id']]))['card'], sent);
    expect(
      (await call(['list', '--type', 'image']))['cards'],
      contains(equals(sent)),
    );
    expect((await call(['search', '[+] café', '--type', 'image']))['cards'], [
      sent,
    ]);
    expect((await call(['search', 'private']))['cards'], isEmpty);
    final record = store.cards.firstWhere((c) => c.id == sent['id']);
    expect(
      p.basename((await store.exportAttachment(record)).path),
      'Allium-${record.id}.png',
    );
    expect(
      record.change(writer: store.deviceId, deleted: true).toJson(),
      isNot(contains('imageName')),
    );
    for (final bad in [
      42,
      '../secret',
      r'C:\secret\foo.jpg',
      '',
      'CON',
      'x\n.png',
    ]) {
      final invalid = CardRecord.fromJson({
        ...record.toJson(),
        'imageName': bad,
      });
      expect(invalid.lookupName, isNull);
      expect(invalid.image, record.image);
    }
  });

  test(
    'large files require consent and LAN; no CLI-only size threshold',
    () async {
      final file = await File(p.join(root.path, 'large'))
          .open(mode: FileMode.write);
      await file.truncate(maxFileBytes + 1);
      await file.close();
      await call(['send', '--file', 'large'], 4);
      store.config.mode = 'folder';
      await call(['send', '--file', 'large', '--confirm-large'], 2);
      expect(store.cards, isEmpty);
    },
  );
}
