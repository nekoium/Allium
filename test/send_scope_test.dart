import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:allium/core/identity.dart';
import 'package:allium/core/model.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/sync.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

const _key = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _later = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const _slow = bool.fromEnvironment('ALLIUM_SLOW_DISK');
const _size = (_slow ? 40 : 24) * 1024 * 1024 + 1;

class _SlowDisk extends CardStore {
  _SlowDisk(super.directory, super.deviceId);
  final waiting = Completer<void>();
  final resume = Completer<void>();
  bool throttled = false;
  final blocked = <String>{};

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
    var count = 0, batch = 0;
    return super.receiveLarge(
      card,
      bytes.asyncMap((chunk) async {
        if (count >= 1024 * 1024 && blocked.add(card.file!)) {
          if (!waiting.isCompleted) waiting.complete();
          await resume.future;
        }
        count += chunk.length;
        batch += chunk.length;
        if (throttled && batch >= 128 * 1024 && count < 4 * 1024 * 1024) {
          batch = 0;
          await Future<void>.delayed(const Duration(milliseconds: 4250));
        }
        return chunk;
      }),
      progress,
      stopped,
      offset: offset,
      received: received,
      abort: abort,
    );
  }
}

void main() {
  late Directory dir;
  late CardStore a;
  late _SlowDisk b;
  late PeerSync tx, rx;
  late SendScope scope;
  late CardRecord selected;
  late File file;
  setUp(() async {
    dir = await (await Directory('.tmp').create(recursive: true))
        .createTemp('send-');
    a = CardStore(Directory('${dir.path}/a'), const Uuid().v4());
    b = _SlowDisk(Directory('${dir.path}/b'), const Uuid().v4());
    await a.open();
    await b.open();
    rx = PeerSync(b);
    await rx.start(address: InternetAddress.loopbackIPv4, port: 0);
    a.config.peers.add(Peer('127.0.0.1:${rx.port}', _key, pin: b.identity.pin));
    scope = SendScope(a.config.peers)..preparing = 1;
    tx = PeerSync(a, sendOnly: scope);
    await tx.start(address: InternetAddress.loopbackIPv4, port: 0);
    b.config.peers.add(Peer('127.0.0.1:${tx.port}', _key, pin: a.identity.pin));
    file = File('${dir.path}/send.bin');
    final handle = await file.open(mode: FileMode.write);
    await handle.truncate(_size);
    await handle.close();
    selected = await a.addAttachment(file, confirmedSize: _size);
    scope.ids.add(selected.id);
    scope.preparing--;
  });
  tearDown(() async {
    if (!b.resume.isCompleted) b.resume.complete();
    await tx.close();
    await rx.close();
    await a.close();
    await b.close();
    await dir.delete(recursive: true);
  });

  test('scope limits both metadata directions, GET, grants and equal-content aliases', () async {
    final alias = await a.addAttachment(
      file,
      confirmedSize: _size,
      name: 'not selected',
    );
    expect(alias.file, selected.file);
    final other = await a.addAttachment(
      await File('${dir.path}/other').writeAsString('other'),
    );
    await a.addText('unrelated');
    await b.addText('must not import');
    a.config.peers.add(Peer('127.0.0.1:1', _later, pin: b.identity.pin));
    final client = pinnedClient(a.identity.pin);
    addTearDown(() => client.close(force: true));
    Future<HttpClientResponse> request(
      String path, {
      String key = _key,
      String method = 'GET',
      int? offset,
    }) async {
      final req = await client.openUrl(
        method,
        Uri.parse('https://127.0.0.1:${tx.port}/v1/$path'),
      );
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      for (final name in ['files', 'large-files', 'resume']) {
        req.headers.set('x-allium-$name', '1');
      }
      if (offset != null) {
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
      }
      if (method == 'POST') {
        req.write(jsonEncode(b.cards.map((c) => c.toJson()).toList()));
      }
      return req.close();
    }

    final metadata = await request('records');
    final records =
        jsonDecode(await utf8.decoder.bind(metadata).join()) as List;
    expect(records.single['id'], selected.id);
    for (final (reply, status) in [
      (await request('records', key: _later), HttpStatus.unauthorized),
      (await request('files/${other.file}'), HttpStatus.notFound),
      (
        await request('files/${selected.file}', method: 'PUT'),
        HttpStatus.forbidden,
      ),
      (await request('records', method: 'POST'), HttpStatus.noContent),
    ]) {
      expect(reply.statusCode, status);
      await reply.drain<void>();
    }
    expect(a.cards.where((c) => c.text == 'must not import'), isEmpty);
    for (final first in [true, false]) {
      scope.progressed = false;
      final range = await request(
        'files/${selected.file}',
        offset: _size - 1024,
      );
      expect(range.statusCode, HttpStatus.partialContent);
      await range.drain<void>();
      expect(scope.progressed, first);
    }
    scope.ids.add(alias.id);
    final parallel = await request('records');
    expect(jsonDecode(await utf8.decoder.bind(parallel).join()), hasLength(2));
  });

  test('equal-content aliases cannot displace the second slow file', () async {
    final other = await a.addAttachment(
      await file.writeAsBytes([1], mode: FileMode.append),
      confirmedSize: _size + 1,
    );
    scope.ids.add(other.id);
    final alias = selected.change(writer: a.deviceId, timestamp: a.clock());
    final same = CardRecord.fromJson(
      alias.toJson()..['id'] = const Uuid().v4(),
    );
    await a.merge([same]);
    scope.ids.add(same.id);
    await rx.sync();
    while (b.blocked.length < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await tx.sync();
    for (final card in [selected, other]) {
      expect(
        scope.watch(_key, card.file!).value,
        greaterThanOrEqualTo(1024 * 1024),
      );
    }
    b.resume.complete();
    while (rx.transferring) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await tx.sync();
    expect(tx.caughtUp, isTrue);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test(
    'a legacy peer declining large files cannot confirm completion',
    () async {
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        b.identity.context,
      );
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        if (req.method == 'GET') {
          req.response.write('[]');
        } else {
          await req.drain<void>();
          req.response.statusCode = HttpStatus.noContent;
        }
        await req.response.close();
      });
      a.config.peers
        ..clear()
        ..add(Peer('127.0.0.1:${server.port}', _key, pin: b.identity.pin));
      await tx.sync();
      expect(tx.caughtUp, isFalse);
      expect(tx.statusFor(a.config.peers.single).reason, contains('Update'));
    },
  );

  test('manual pass waits through an offer-only peer and resumes without reverse traffic', () async {
    scope.ids.clear();
    scope.preparing++;
    await a.delete(selected.id);
    final pending = await b.addAttachment(
      await file.writeAsBytes([1], mode: FileMode.append),
      confirmedSize: _size + 1,
    );
    for (var n = 0; n < 2; n++) {
      await rx.sync();
      expect(rx.errors, isEmpty);
      expect(rx.caughtUp, isFalse);
      expect(rx.transferring, isFalse);
      expect(scope.progressed, isFalse);
      expect(a.cards, isEmpty);
    }
    final port = tx.port;
    await tx.close();
    tx = PeerSync(a);
    await tx.start(address: InternetAddress.loopbackIPv4, port: port);
    await rx.sync();
    while (rx.transferring || tx.transferring) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await rx.sync();
    expect(rx.caughtUp, isTrue);
    expect(a.pending(pending), isFalse);
    expect(await a.attachmentFile(pending.file!).length(), pending.size);
  }, timeout: const Timeout(Duration(seconds: 60)));

  if (_slow) {
    for (final push in [true, false]) {
      test(
        '${push ? 'PUT' : 'GET'}: a slow receiver keeps writing across the idle deadline',
        () async {
          b.throttled = true;
          b.resume.complete();
          await (push ? tx : rx).sync();
          await b.waiting.future;
          final elapsed = Stopwatch()..start();
          final idle = Stopwatch()..start();
          var previous = 0;
          while (rx.transferring) {
            await tx.sync();
            final n = scope.watch(_key, selected.file!).value;
            if (n > previous) {
              expect(scope.progressed, isTrue);
              idle.reset();
              previous = n;
            }
            scope.progressed = false;
            expect(idle.elapsed.inSeconds, lessThan(60));
            // Publication can finish during the awaited exchange, in particular
            // when a PUT's early 202 is followed by the verified receipt.
            if (b.pending(selected)) {
              expect(tx.caughtUp, isFalse);
            } else if (tx.caughtUp) {
              expect(await b.attachmentFile(selected.file!).length(), _size);
            }
            await Future<void>.delayed(const Duration(seconds: 2));
          }
          expect(elapsed.elapsed.inSeconds, greaterThan(60));
          expect(previous, greaterThan(3 * 1024 * 1024));
          expect(rx.retrying(selected.file!), isFalse);
          expect(b.pending(selected), isFalse);
          final digest = await sha256
              .bind(b.attachmentFile(selected.file!).openRead())
              .single;
          expect('$digest.bin', selected.file);
          await tx.sync();
          expect(tx.caughtUp, isTrue);
        },
        timeout: const Timeout(Duration(minutes: 5)),
      );
    }
  }

  for (final push in [true, false]) {
    test(
      '${push ? 'PUT' : 'GET'} waits for publication and counts forward writes, not metadata polls',
      () async {
        await a.addText('private control');
        await b.addText('receiver control');
        final small = await b.addAttachment(
          await File('${dir.path}/small').writeAsString('not shared'),
        );
        final image = await b.addImage(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==',
          ),
        );
        if (push) {
          await tx.sync();
        } else {
          await rx.sync();
          expect(rx.errors, isEmpty);
          expect(
            rx.statusFor(b.config.peers.single).state,
            PeerConnectionState.synced,
          );
        }
        await b.waiting.future.timeout(const Duration(seconds: 20));
        await tx.sync();
        expect(tx.caughtUp, isFalse);
        expect(a.cards.map((c) => c.text), isNot(contains('receiver control')));
        expect(await a.imageFile(image.image!).exists(), isFalse);
        expect(await a.attachmentFile(small.file!).exists(), isFalse);
        expect(b.cards.map((c) => c.text), isNot(contains('private control')));
        final bytes = scope.watch(_key, selected.file!);
        expect(bytes.value, greaterThanOrEqualTo(1024 * 1024));
        final first = bytes.value;
        await tx.sync();
        expect(bytes.value, first);
        scope.progressed = false;
        for (final n in [0, first - 1, first, _size + 1]) {
          scope.noteWritten(_key, selected, n);
        }
        scope.noteWritten(_later, selected, first + 1);
        expect(scope.progressed, isFalse);
        b.resume.complete();
        while (tx.transferring || rx.transferring) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(tx.caughtUp, isFalse);
        await tx.sync();
        expect(tx.caughtUp, isTrue);
        final digest = await sha256
            .bind(b.attachmentFile(selected.file!).openRead())
            .single;
        expect('$digest.bin', selected.file);
        expect(await b.partial(selected).data.exists(), isFalse);
        scope.preparing++;
        expect(tx.caughtUp, isFalse);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  }
}
