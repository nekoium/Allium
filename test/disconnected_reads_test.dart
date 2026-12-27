import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:allium/core/store.dart';
import 'package:allium/core/sync.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

import 'lan_fixture.dart';

const _chunk = 64 * 1024;

class _Reader {
  _Reader(this.offset);
  final int offset;
  int bytes = 0;
  final closed = Completer<void>();
}

// Track actual disk reads and handle lifetime separately for every GET, even
// when two clients request the same attachment at the same time.
class _Source implements File {
  _Source(this.file, this.readers);
  final File file;
  final List<_Reader> readers;

  @override
  Future<bool> exists() => file.exists();
  @override
  Future<int> length() => file.length();

  @override
  Stream<Uint8List> openRead([int? start, int? end]) async* {
    final reader = _Reader(start ?? 0);
    readers.add(reader);
    final handle = await file.open();
    try {
      await handle.setPosition(reader.offset);
      while (true) {
        if (reader == readers.first) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        final bytes = await handle.read(_chunk);
        if (bytes.isEmpty) break;
        reader.bytes += bytes.length;
        yield bytes;
      }
    } finally {
      await handle.close();
      reader.closed.complete();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Store extends CardStore {
  _Store(super.directory, super.deviceId);
  final readers = <_Reader>[];
  bool track = false;

  @override
  File attachmentFile(String name) {
    final file = super.attachmentFile(name);
    return track ? _Source(file, readers) : file;
  }
}

void main() {
  test('TLS disconnect spares the parallel GET and ranged retry', () async {
    final root = await (await Directory('.tmp').create(recursive: true))
        .createTemp('disconnect-');
    final store = _Store(Directory('${root.path}/inbox'), const Uuid().v4());
    await store.open();
    final server = PeerSync(store);
    await server.start(address: InternetAddress.loopbackIPv4, port: 0);
    final clients = [store.client, store.client, store.client];
    addTearDown(() async {
      for (final client in clients) {
        client.close(force: true);
      }
      await server.close();
      await store.close();
      await root.delete(recursive: true);
    });
    const size = 24 * 1024 * 1024;
    final file = File('${root.path}/fixture.bin');
    final writer = await file.open(mode: FileMode.write);
    for (var i = 0; i < size ~/ _chunk; i++) {
      await writer.writeFrom(Uint8List(_chunk)..fillRange(0, _chunk, i % 251));
    }
    await writer.close();
    final card = await store.addAttachment(file, confirmedSize: size);
    store.track = true;
    Future<HttpClientResponse> get(int index, [int offset = 0]) async {
      final request = await clients[index].getUrl(
        Uri.parse('https://127.0.0.1:${server.port}/v1/files/${card.file}'),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${store.grant}',
      );
      request.headers.set('x-allium-large-files', '1');
      request.headers.set('x-allium-resume', '1');
      if (offset > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
      }
      return request.close();
    }

    final abandoned = await get(0);
    final parallel = await get(1);
    final first = store.readers.first;
    final prefix = BytesBuilder(copy: false);
    late int atDisconnect;
    final elapsed = Stopwatch();
    final released = first.closed.future.then(
      (_) => elapsed.elapsedMilliseconds,
    );
    await for (final chunk in abandoned) {
      prefix.add(chunk);
      if (prefix.length >= 1024 * 1024) {
        atDisconnect = first.bytes;
        elapsed.start();
        clients[0].close(force: true);
        break;
      }
    }
    final offset = prefix.length;
    final retry = await get(2, offset);
    expect(retry.statusCode, HttpStatus.partialContent);
    expect(
      retry.headers.value(HttpHeaders.contentRangeHeader),
      'bytes $offset-${size - 1}/$size',
    );
    final resumed = sha256.bind(() async* {
      yield prefix.takeBytes();
      yield* retry;
    }()).single;
    final hashes = await Future.wait([resumed, sha256.bind(parallel).single]);
    final releaseMs = await released.timeout(const Duration(seconds: 2));
    stdout.writeln(
      'Abandoned GET: $atDisconnect -> ${first.bytes} bytes, '
      'handle closed after $releaseMs ms; retry offset $offset.',
    );
    expect(releaseMs, lessThan(2000));
    expect(first.bytes - atDisconnect, lessThanOrEqualTo(4 * _chunk));
    for (final hash in hashes) {
      expect('$hash.bin', card.file);
    }
    expect(store.readers.map((r) => r.offset), [0, 0, offset]);
    expect(store.readers.every((r) => r.closed.isCompleted), isTrue);
  });
}
