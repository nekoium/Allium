import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:allium/core/model.dart';
import 'package:allium/core/partial.dart';
import 'package:allium/core/space.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/sync.dart';
import 'package:allium/platform.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

import 'lan_fixture.dart';

const mib = PartialFile.blockSize;
const bulk = bool.fromEnvironment('ALLIUM_BULK');

class Probe extends CardStore {
  Probe(super.directory, super.deviceId);
  final started = Completer<void>();
  final finished = Completer<void>();
  bool interrupt = false;
  int wireBytes = 0, length = -1, attempts = 0;
  String? range;

  @override
  Future<void> receiveLarge(
    CardRecord card,
    Stream<List<int>> bytes,
    void Function(int) progress,
    bool Function() stopped, {
    int offset = 0,
    void Function()? received,
    Future<void>? abort,
  }) async {
    attempts++;
    if (bytes is HttpRequest) {
      range = bytes.headers.value(HttpHeaders.contentRangeHeader);
      length = bytes.contentLength;
    } else if (bytes is HttpClientResponse) {
      range = bytes.headers.value(HttpHeaders.contentRangeHeader);
      length = bytes.contentLength;
    }
    try {
      await super.receiveLarge(
        card,
        bytes.map((chunk) {
          wireBytes += chunk.length;
          return chunk;
        }),
        (count) {
          progress(count);
          if (interrupt && count >= 3 * mib && !started.isCompleted) {
            started.complete();
          }
        },
        stopped,
        offset: offset,
        received: received,
        abort: abort,
      );
    } finally {
      if (!finished.isCompleted) finished.complete();
    }
  }
}

void main() {
  late Directory dir;
  late CardStore source;
  late Probe target;
  late PeerSync tx, rx;
  Future<void> listen(PeerSync sync) =>
      sync.start(address: InternetAddress.loopbackIPv4, port: 0);
  setUp(() async {
    dir = await (await Directory('.tmp').create(recursive: true))
        .createTemp('resume-');
    source = CardStore(Directory('${dir.path}/a'), const Uuid().v4());
    target = Probe(Directory('${dir.path}/b'), const Uuid().v4());
    await source.open();
    await target.open();
    tx = PeerSync(source);
    rx = PeerSync(target);
    await listen(tx);
    await listen(rx);
  });
  tearDown(() async {
    await rx.close();
    await tx.close();
    await source.close();
    await target.close();
    await dir.delete(recursive: true);
  });

  Future<CardRecord> make(int size) async {
    final file = File('${dir.path}/movie.mp4');
    final writer = await file.open(mode: FileMode.write);
    await writer.truncate(size);
    for (var pos = 0; pos < size; pos += mib) {
      await writer.setPosition(pos);
      await writer.writeByte(pos ~/ mib % 251);
    }
    await writer.close();
    return source.addAttachment(file, confirmedSize: size);
  }

  for (final push in [false, true]) {
    test(
      '${push ? "PUT" : "GET"} resumes actual HTTP suffix after socket loss and restart',
      () async {
        final size = bulk ? (1 << (push ? 32 : 31)) + 1 : 24 * mib + 1;
        final card = await make(size);
        final name = card.file!;
        Future<void> exchange() async {
          final client = push ? source : target;
          client.config.peers
            ..clear()
            ..add(
              Peer(
                '127.0.0.1:${push ? rx.port : tx.port}',
                (push ? target : source).grant,
                pin: (push ? target : source).identity.pin,
              ),
            );
          await (push ? tx : rx).sync();
        }

        target.interrupt = true;
        await exchange();
        await target.started.future.timeout(const Duration(seconds: 30));
        await tx.close();
        await target.finished.future.timeout(const Duration(seconds: 45));
        final part = target.partial(card);
        while (rx.transferring) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(rx.retrying(name), isTrue);
        expect(rx.pausedProgress(name), await part.data.length());
        await rx.close();
        final offset = await part.recover(() => false);
        expect(offset, greaterThanOrEqualTo(3 * mib));
        expect(offset, lessThan(size));
        expect(await target.attachmentFile(name).exists(), isFalse);
        await target.close();
        target = Probe(target.directory, target.deviceId);
        await target.open();
        expect(target.cards.single.size, size);
        tx = PeerSync(source);
        rx = PeerSync(target);
        await listen(tx);
        await listen(rx);
        await exchange();
        if (push) {
          // Prefix verification must not block the metadata response.
          while (rx.progress(name) != null) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          await exchange();
        }
        await target.finished.future;
        expect(target.attempts, 1);
        expect(target.range, 'bytes $offset-${size - 1}/$size');
        expect(target.length, size - offset);
        expect(target.wireBytes, size - offset);
        expect(target.pending(card), isFalse);
        expect(await target.attachmentFile(name).length(), size);
        expect(await part.journal.exists(), isFalse);
        expect(await part.data.exists(), isFalse);
        if (bulk) {
          stdout.writeln(
            '$size bytes: ${target.range}, ${target.wireBytes} resumed wire bytes',
          );
        }
      },
      timeout: Timeout(Duration(minutes: bulk ? 30 : 2)),
    );
  }

  test(
    'sender waits for verified publication across resume preparation',
    () async {
      final card = await make(24 * mib + 1);
      final name = card.file!;
      final original = source.attachmentFile(name);
      final part = target.partial(card);
      await target.merge([card]);
      await expectLater(
        target.receiveLarge(
          card,
          original.openRead(0, 12 * mib + 123),
          (_) {},
          () => false,
        ),
        throwsA(isA<HttpException>()),
      );
      expect(await part.data.length(), 12 * mib + 123);
      expect(await target.attachmentFile(name).exists(), isFalse);
      source.config.peers.add(
        Peer('127.0.0.1:${rx.port}', target.grant, pin: target.identity.pin),
      );
      // A successful metadata POST can start a prefix scan without requesting
      // bytes. Ending a hidden sender's session here strands the partial.
      await tx.sync();
      expect(tx.transferring, isFalse);
      expect(tx.caughtUp, isFalse);
      while (rx.progress(name) != null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await tx.sync();
      while (rx.transferring || tx.transferring) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(target.range, 'bytes ${12 * mib}-${card.size! - 1}/${card.size}');
      final hash = await sha256
          .bind(target.attachmentFile(name).openRead())
          .single;
      expect('$hash.bin', name);
      expect(await part.data.exists(), isFalse);
      expect(tx.caughtUp, isFalse);
      await tx.sync();
      expect(tx.caughtUp, isTrue);
    },
  );

  test(
    'cancel interrupts a stalled stream before the inactivity timer',
    () async {
      final card = await make(maxFileBytes + 1);
      await target.merge([card]);
      final started = Completer<void>();
      final stop = Completer<void>();
      final input = StreamController<List<int>>();
      input.add(Uint8List(mib));
      final transfer = target.receiveLarge(
        card,
        input.stream,
        (_) => started.complete(),
        () => stop.isCompleted,
        abort: stop.future,
      );
      await started.future;
      await target.setCancelled(card.file!, true);
      stop.complete();
      await expectLater(
        transfer.timeout(const Duration(seconds: 2)),
        throwsA(isA<HttpException>()),
      );
      await input.close();
      expect(await target.partial(card).data.exists(), isFalse);
      expect(await target.partial(card).journal.exists(), isFalse);
      expect(target.cancelled(card.file!), isTrue);
    },
  );

  test(
    'corrupted checkpoint stops reuse, deletion clears both files',
    () async {
      final card = await make(maxFileBytes + 1);
      await target.merge([card]);
      final part = target.partial(card);
      await expectLater(
        part.append(
          0,
          Stream.value(Uint8List(2 * mib + 20)),
          (_) {},
          () => false,
        ),
        throwsA(isA<HttpException>()),
      );
      expect(await part.recover(() => false), 2 * mib);
      final writer = await part.data.open(mode: FileMode.append);
      await writer.setPosition(mib + 100);
      await writer.writeByte(1);
      await writer.close();
      expect(await part.recover(() => false), mib);
      await target.delete(card.id);
      expect(await part.data.exists(), isFalse);
      expect(await part.journal.exists(), isFalse);
    },
  );

  test(
    'disk reservation and receiver low space pause until manual retry',
    () async {
      final card = await make(maxFileBytes + 1);
      target.space.available = (_) async => card.size!;
      target.config.peers.add(
        Peer('127.0.0.1:${tx.port}', source.grant, pin: source.identity.pin),
      );
      await target.space.run(target.directory, 1, (_) async {
        await rx.sync();
        await target.finished.future;
        while (rx.progress(card.file!) != null) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(target.failures[card.file], 'Not enough space');
        expect(await target.partial(card).data.exists(), isFalse);
      });
      await rx.sync();
      expect(target.attempts, 1);
      await rx.retry(card.file!);
      await rx.sync();
      while (target.pending(card)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(target.attempts, 2);
    },
  );

  test(
    'v0.2.1 GET and POST keep supported records, omit only oversized cards',
    () async {
      final small = await source.addText('later');
      final supported = await make(maxFileBytes + 1);
      final huge = CardRecord.fromJson({
        ...supported.toJson(),
        'id': const Uuid().v4(),
        'file': '${"1" * 64}.bin',
        'size': (1 << 32) + 1,
      });
      final f = await source
          .attachmentFile(huge.file!)
          .open(mode: FileMode.write);
      await f.truncate(huge.size!);
      await f.close();
      await source.merge([huge]);
      expect(source.pending(huge), isFalse);
      final client = source.client;
      addTearDown(() => client.close(force: true));
      final req = await client.getUrl(
        Uri.parse('https://127.0.0.1:${tx.port}/v1/records'),
      );
      req.headers.set('authorization', 'Bearer ${source.grant}');
      req.headers.set('x-allium-files', '1');
      req.headers.set('x-allium-large-files', '1');
      final expected = [small.id, supported.id];
      expect(
        decodeRecords(await readLimited(await req.close(), 8192))
            .map((r) => r.id),
        unorderedEquals(expected),
      );
      final legacy = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        source.identity.context,
      );
      addTearDown(() => legacy.close(force: true));
      final posted = Completer<List<CardRecord>>();
      legacy.listen((r) async {
        if (r.method == 'GET') {
          r.response.headers.set('x-allium-files', '1');
          r.response.headers.set('x-allium-large-files', '1');
          r.response.write('[]');
        } else {
          posted.complete(decodeRecords(await readLimited(r, 8192)));
          r.response.statusCode = HttpStatus.noContent;
        }
        await r.response.close();
      });
      final peer = Peer(
        '127.0.0.1:${legacy.port}',
        source.grant,
        pin: source.identity.pin,
      );
      source.config.peers.add(peer);
      await tx.sync();
      expect((await posted.future).map((r) => r.id), unorderedEquals(expected));
      expect(tx.statusFor(peer).reason, contains('Update'));
    },
  );

  test(
    'transient GET failures back off, stop and permit explicit retry',
    () async {
      final card = await make(maxFileBytes + 1);
      final remote = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        source.identity.context,
      );
      addTearDown(() => remote.close(force: true));
      var calls = 0;
      remote.listen((r) async {
        if (r.method == 'POST') {
          await r.drain<void>();
          r.response.statusCode = HttpStatus.noContent;
        } else if (r.uri.path == '/v1/records') {
          r.response.headers.set('x-allium-files', '1');
          r.response.headers.set('x-allium-large-files', '1');
          r.response.headers.set('x-allium-resume', '1');
          r.response.write(jsonEncode([card.toJson()]));
        } else {
          calls++;
          r.response.statusCode = HttpStatus.notFound;
        }
        await r.response.close();
      });
      var now = DateTime(2026);
      await rx.close();
      rx = PeerSync(target, clock: () => now);
      target.config.peers.add(
        Peer(
          '127.0.0.1:${remote.port}',
          source.grant,
          pin: source.identity.pin,
        ),
      );
      Future<void> exchange() async {
        await rx.sync();
        while (rx.progress(card.file!) != null) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }

      for (var i = 1; i <= 5; i++) {
        await exchange();
        expect(calls, i);
        now = now.add(Duration(seconds: (1 << i) - 1));
        await exchange();
        expect(calls, i);
        now = now.add(const Duration(seconds: 1));
      }
      expect(target.failures[card.file], 'Connection lost');
      await exchange();
      expect(calls, 5);
      await rx.retry(card.file!);
      await exchange();
      expect(calls, 6);
    },
  );

  test('private staged snapshot needs no second allocation', () async {
    source.space.available = (_) async => 0;
    final stage = await Directory('${source.directory.path}/staging').create();
    final file = File('${stage.path}/transfer.tmp');
    await file.writeAsString('hello');
    await expectLater(source.addAttachment(file), throwsA(isA<LowSpace>()));
    await PlatformServices(source).importStaged([
      {'name': 'doc', 'path': file.path},
    ]);
    expect(
      source.cards.single.file,
      '${sha256.convert('hello'.codeUnits)}.bin',
    );
    expect(await file.exists(), isFalse);
  });
}
