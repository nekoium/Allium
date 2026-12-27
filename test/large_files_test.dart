import 'dart:async';
import 'dart:io';

import 'package:allium/core/model.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/sync.dart';
import 'package:allium/platform.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

import 'lan_fixture.dart';

const mib = 1024 * 1024;

// Apply backpressure to a real HTTP stream, not the metadata connection.
class SlowStore extends CardStore {
  SlowStore(super.directory, super.deviceId);
  final gates = <Completer<void>>[];
  final starts = <int>[];
  bool corrupt = false;

  @override
  Future<void> receiveLarge(
    CardRecord card,
    Stream<List<int>> bytes,
    void Function(int) progress,
    bool Function() stopped, {
    int offset = 0,
    void Function()? received,
    Future<void>? abort,
  }) {
    final gate = Completer<void>();
    gates.add(gate);
    var first = true;
    Stream<List<int>> throttled() async* {
      await for (final chunk in bytes) {
        if (first) {
          first = false;
          starts.add(chunk.first);
          yield corrupt ? [1, ...chunk.skip(1)] : chunk;
          await gate.future;
        } else {
          yield chunk;
        }
      }
    }

    return super.receiveLarge(
      card,
      throttled(),
      progress,
      stopped,
      offset: offset,
      received: received,
      abort: abort,
    );
  }
}

Future<void> until(bool Function() condition) async {
  final timer = Stopwatch()..start();
  while (!condition()) {
    if (timer.elapsed.inSeconds > 30) fail('Timed out waiting for transfer');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory dir;
  late CardStore sender;
  late SlowStore receiver;
  late PeerSync send, receive;
  late PlatformServices platform;
  Future<File> source(int length, [String name = 'sample.zip']) async {
    final file = File('${dir.path}/$name');
    final out = await file.open(mode: FileMode.write);
    await out.writeByte(42);
    await out.truncate(length);
    await out.close();
    return file;
  }

  setUp(() async {
    await Directory('.tmp').create(recursive: true);
    dir = await Directory('.tmp').createTemp('large-');
    sender = CardStore(Directory('${dir.path}/a'), const Uuid().v4());
    receiver = SlowStore(Directory('${dir.path}/b'), const Uuid().v4());
    await sender.open();
    await receiver.open();
    platform = PlatformServices(sender);
    send = PeerSync(sender);
    receive = PeerSync(receiver);
    await send.start(address: InternetAddress.loopbackIPv4, port: 0);
    await receive.start(address: InternetAddress.loopbackIPv4, port: 0);
  });
  tearDown(() async {
    for (final gate in receiver.gates) {
      if (!gate.isCompleted) gate.complete();
    }
    await receive.close();
    await send.close();
    await sender.close();
    await receiver.close();
    await dir.delete(recursive: true);
  });

  test(
    '20 MiB inclusive, measured confirmation, cancel, changing size and caps',
    () async {
      final prompts = <(String, int)>[];
      platform.confirmLarge = (name, size) async {
        prompts.add((name, size));
        return false;
      };
      await platform.importFile(await source(maxFileBytes), 'small.zip');
      expect(prompts, isEmpty);
      expect(sender.cards.single.size, isNull);
      final file = await source(maxFileBytes + 1);
      await platform.importFile(file, 'large.zip');
      expect(prompts, [('large.zip', maxFileBytes + 1)]);
      expect(sender.cards, hasLength(1));
      expect(
        await Directory('${sender.directory.path}/files').list().length,
        1,
      );
      await platform.importFile(file, 'image.png');
      expect(prompts.last, ('image.png', maxFileBytes + 1));
      expect(sender.cards, hasLength(1));
      sender.config.mode = 'folder';
      await expectLater(
        platform.importFile(file, 'large.zip'),
        throwsFormatException,
      );
      sender.config.mode = 'lan';
      for (final bytes in [
        128 * mib + 1,
        2000000000,
        1 << 31,
        1 << 32,
        (1 << 32) + 1,
      ]) {
        await platform.importFile(await source(bytes, 'huge'), 'huge');
        expect(prompts.last, ('huge', bytes));
      }
      platform.confirmLarge = (_, _) async {
        await file.writeAsString('changed');
        return true;
      };
      await expectLater(
        platform.importFile(file, 'changed.zip'),
        throwsFormatException,
      );
      expect(sender.cards, hasLength(1));
    },
  );

  test(
    'Android staged shares measure actual bytes and always clean up',
    () async {
      final file = await source(maxFileBytes + 1, 'transfer.tmp');
      final entry = {
        'path': file.path,
        'name': 'shared.zip',
        'size': 1,
        'started': sender.clock().toInt() - 500,
      };
      var sendFile = false;
      platform.confirmLarge = (name, bytes) async {
        expect(name, 'shared.zip');
        expect(bytes, maxFileBytes + 1);
        return sendFile;
      };
      await platform.importStaged([entry]);
      expect(await file.exists(), isFalse);
      expect(sender.cards, isEmpty);
      await source(maxFileBytes + 1, 'transfer.tmp');
      sendFile = true;
      await platform.importStaged([entry]);
      expect(await file.exists(), isFalse);
      expect(sender.cards.single.timestamp, entry['started']);
      expect(sender.cards.single.name, 'shared.zip');
    },
  );

  test(
    '80 MiB push: later text and 40 KiB PDF arrive while bytes are stalled',
    () async {
      sender.config.peers.add(
        Peer(
          '127.0.0.1:${receive.port}',
          receiver.grant,
          pin: receiver.identity.pin,
        ),
      );
      final confirmed = Completer<void>();
      platform.confirmLarge = (name, size) async {
        expect(name, 'archive.zip');
        expect(size, 80 * mib);
        confirmed.complete();
        return true;
      };
      final importing = platform.importFile(
        await source(80 * mib),
        'archive.zip',
      );
      await confirmed.future;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final during = await sender.addText('during import');
      final early = await sender.addAttachment(
        await source(40 * 1024, 'early.pdf'),
      );
      await send.sync();
      expect(
        receiver.cards.map((c) => c.id),
        containsAll([during.id, early.id]),
      );
      expect(sender.cards.where((c) => c.size != null), isEmpty);
      await importing;
      final large = sender.cards.last;
      expect(large.size, 80 * mib);
      await send.sync();
      expect(send.errors, isEmpty);
      final name = large.file!;
      await until(() => (receive.progress(name) ?? 0) > 0);
      expect(receive.progress(name), lessThan(large.size!));
      expect(receiver.cards.last.canonical, large.canonical);
      expect(receiver.pending(large), isTrue);
      await expectLater(
        receiver.exportAttachment(large),
        throwsFormatException,
      );
      final text = await sender.addText('later');
      final later = await source(40 * 1024, 'later.pdf');
      final pdfOut = await later.open(mode: FileMode.write);
      await pdfOut.writeString('%PDF-1.7');
      await pdfOut.truncate(40 * 1024);
      await pdfOut.close();
      final pdf = await sender.addAttachment(later);
      await send.sync();
      expect(receiver.cards.map((c) => c.id), containsAll([text.id, pdf.id]));
      expect(await receiver.attachmentFile(pdf.file!).length(), 40 * 1024);
      expect(await receiver.attachmentFile(name).exists(), isFalse);
      final order = receiver.cards.map((c) => c.id).toList();
      receiver.gates.single.complete();
      await until(() => !receiver.pending(large));
      expect(receiver.cards.map((c) => c.id), order);
      expect(receiver.cards.last.canonical, large.canonical);
      final exported = await receiver.exportAttachment(large);
      expect('${await sha256.bind(exported.openRead()).single}.bin', name);
      final client = sender.client;
      addTearDown(() => client.close(force: true));
      final req = await client.getUrl(
        Uri.parse('https://127.0.0.1:${send.port}/v1/records'),
      );
      req.headers.set('Authorization', 'Bearer ${sender.grant}');
      req.headers.set('x-allium-files', '1');
      final old = decodeRecords(await readLimited(await req.close(), 8192));
      expect(old.map((c) => c.id), containsAll([text.id, pdf.id]));
      expect(old.map((c) => c.id), isNot(contains(large.id)));
      final folder = DirectorySyncFolder(Directory('${dir.path}/folder'));
      await syncFolder(sender, folder);
      expect(await folder.read('cards/${large.id}.json'), isNull);
      expect(await folder.readAttachment(name), isNull);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'cancel interrupts a push and repeated offers cannot restart it',
    () async {
      final file = await source(maxFileBytes + 1);
      final large = await sender.addAttachment(
        file,
        confirmedSize: await file.length(),
      );
      final name = large.file!;
      sender.config.peers.add(
        Peer(
          '127.0.0.1:${receive.port}',
          receiver.grant,
          pin: receiver.identity.pin,
        ),
      );
      await send.sync();
      await until(() => (receive.progress(name) ?? 0) > 0);
      await receive.cancel(name);
      receiver.gates.single.complete();
      await until(() => receive.progress(name) == null);
      await send.sync();
      expect(send.errors, isEmpty);
      expect(receiver.gates, hasLength(1));
      expect(receiver.cancelled(name), isTrue);
      expect(await receiver.attachmentFile(name).exists(), isFalse);
      expect(
        await Directory('${receiver.directory.path}/files')
            .list()
            .where((e) => e.path.endsWith('.tmp'))
            .length,
        0,
      );
      await receiver.setCancelled(name, false);
      await send.sync();
      await until(() => (receive.progress(name) ?? 0) > 0);
      receiver.gates.last.complete();
      await until(() => !receiver.pending(large));
      expect(receiver.gates, hasLength(2));
    },
  );

  test(
    'pull retries after disconnect and bad hash; cancellation survives restart',
    () async {
      final file = await source(maxFileBytes + 1);
      final large = await sender.addAttachment(
        file,
        confirmedSize: await file.length(),
      );
      final name = large.file!;
      receiver.config.peers.add(
        Peer('127.0.0.1:${send.port}', sender.grant, pin: sender.identity.pin),
      );
      await receiver.saveConfig();
      Future<void> start() async {
        await receive.sync();
        expect(receive.errors, isEmpty);
        await until(() => (receive.progress(name) ?? 0) > 0);
      }

      await start();
      final port = send.port;
      await send.close();
      receiver.gates.last.complete();
      await until(() => receive.progress(name) == null);
      expect(await receiver.attachmentFile(name).exists(), isFalse);
      send = PeerSync(sender);
      await send.start(address: InternetAddress.loopbackIPv4, port: port);
      receiver.corrupt = true;
      await receive.retry(name);
      await start();
      await until(
        () => receiver.gates.length == 2 && receiver.starts.length == 2,
      );
      receiver.gates.last.complete();
      await until(() => receive.progress(name) == null);
      expect(await receiver.attachmentFile(name).exists(), isFalse);
      receiver.corrupt = false;
      expect(receiver.failures[name], contains('Verification'));
      await receive.retry(name);
      await start();
      await receive.cancel(name);
      receiver.gates.last.complete();
      await until(() => receive.progress(name) == null);
      await receive.sync();
      expect(receiver.gates, hasLength(3));
      expect(receiver.starts.first, 42);
      expect(receiver.starts.last, 42);
      await receive.close();
      await receiver.close();
      receiver = SlowStore(receiver.directory, receiver.deviceId);
      await receiver.open();
      receive = PeerSync(receiver);
      await receive.sync();
      expect(receiver.cancelled(name), isTrue);
      expect(receiver.gates, isEmpty);
      await receiver.setCancelled(name, false);
      await start();
      receiver.gates.single.complete();
      await until(() => !receiver.pending(large));
      expect(await receiver.attachmentFile(name).length(), maxFileBytes + 1);
      expect(receiver.cards.single.canonical, large.canonical);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
