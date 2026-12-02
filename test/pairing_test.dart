import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:allium/core/model.dart';
import 'package:allium/core/pairing.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

void main() {
  final stores = <CardStore>[];
  final servers = <PeerSync>[];
  final services = <PairingService>[];
  late Directory directory;
  var now = DateTime.now();

  Future<PairingService> device(String name) async {
    final store = CardStore(
      Directory('${directory.path}/$name'),
      const Uuid().v4(),
    );
    await store.open();
    stores.add(store);
    final pairing = PairingService(
      store,
      onError: (error) => fail('$error'),
      clock: () => now,
    );
    services.add(pairing);
    final server = PeerSync(store)..pairingHandler = pairing.handle;
    await server.start(address: InternetAddress.loopbackIPv4, port: 0);
    servers.add(server);
    pairing.self = DeviceInfo(store.deviceId, name, ['127.0.0.1'], server.port);
    pairing.running = true;
    pairing.discovering = true;
    return pairing;
  }

  Future<void> pending(PairingService a, PairingService b) async {
    for (var i = 0; i < 100; i++) {
      if (a.pending != null && b.pending != null) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('Pairing request did not arrive');
  }

  Future<(int, Map<String, dynamic>)> post(
    DeviceInfo device,
    String path,
    Map<String, dynamic> data, {
    String? key,
  }) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(
        Uri.parse('${device.addresses.first}/v1/pair/$path'),
      );
      if (key != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      }
      request.write(jsonEncode(data));
      final response = await request.close();
      final body = await utf8.decoder.bind(response).join();
      return (
        response.statusCode,
        body.isEmpty
            ? <String, dynamic>{}
            : Map<String, dynamic>.from(jsonDecode(body)),
      );
    } finally {
      client.close(force: true);
    }
  }

  setUp(() async {
    await Directory('.tmp').create(recursive: true);
    directory = await Directory('.tmp').createTemp('pairing-');
    now = DateTime.now();
  });
  tearDown(() async {
    for (final service in services) {
      await service.close();
    }
    for (final server in servers) {
      await server.close();
    }
    for (final store in stores) {
      await store.close();
    }
    services.clear();
    servers.clear();
    stores.clear();
    await directory.delete(recursive: true);
  });

  test('legacy peers and multiple address metadata round-trip', () {
    final old = Peer.fromJson({
      'address': '192.168.1.10:9527',
      'key': 'k' * 32,
    });
    expect(old.address, 'http://192.168.1.10:9527');
    expect(old.displayName, '192.168.1.10');
    final modern = Peer(
      old.address,
      old.key,
      id: const Uuid().v4(),
      name: 'Desktop',
      addresses: ['http://100.84.12.5:9527'],
    );
    final loaded = Peer.fromJson(modern.toJson());
    expect(loaded.addresses, modern.addresses);
    expect(loaded.name, 'Desktop');
    expect(loaded.displayAddresses, '192.168.1.10 · 100.84.12.5');
    expect(() => Peer('http://localhost/path', old.key), throwsFormatException);
  });

  test(
    'device and QR payloads validate version, IDs, IPs, ports and keys',
    () async {
      final a = await device('Desktop');
      final qr = a.self!.qr(a.store.config.key);
      final (decoded, key) = decodePairingQr(qr);
      expect(decoded.toJson(), a.self!.toJson());
      expect(key, a.store.config.key);
      expect(a.self!.toJson().containsKey('key'), isFalse);
      for (final value in [
        '',
        'https://example.com',
        qr.replaceFirst('v=1', 'v=2'),
        'allium://pair?v=1&data=e30=',
      ]) {
        expect(() => decodePairingQr(value), throwsFormatException);
      }
      for (final changed in [
        {'port': 0},
        {'port': 65536},
        {
          'ips': ['example.com'],
        },
        {
          'ips': ['255.255.255.255'],
        },
        {
          'ips': ['::1'],
        },
        {'ips': <String>[]},
        {'id': 'invalid'},
        {'name': 'bad\nname'},
        {'name': 'x' * 81},
      ]) {
        expect(
          () => DeviceInfo.fromJson({...a.self!.toJson(), ...changed}),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'discovery excludes self and paired peers and expires stale entries',
    () async {
      final a = await device('Desktop'), b = await device('Phone');
      Map<String, dynamic> announcement(DeviceInfo value) => {
        'allium': 1,
        'type': 'hello',
        'device': value.toJson(),
      };
      expect(a.acceptAnnouncement(announcement(a.self!)), isNull);
      a.acceptAnnouncement(announcement(b.self!));
      expect(a.nearby.single.name, 'Phone');
      now = now.add(const Duration(seconds: 13));
      expect(a.nearby, isEmpty);
      a.store.config.peers.add(b.self!.toPeer(b.store.config.key));
      expect(a.acceptAnnouncement(announcement(b.self!)), isNull);
      expect(a.acceptAnnouncement({'allium': 2}), isNull);
    },
  );

  test(
    'confirmation codes match and Allow saves both peers before sync',
    () async {
      final a = await device('Desktop'), b = await device('Phone');
      final exchange = a.pair(b.self!);
      await pending(a, b);
      expect(
        a.pending!.code(a.store.deviceId),
        matches(RegExp(r'^\d{3} \d{3}$')),
      );
      expect(
        a.pending!.code(a.store.deviceId),
        b.pending!.code(b.store.deviceId),
      );
      expect(a.store.config.peers, isEmpty);
      expect(b.store.config.peers, isEmpty);
      final session = b.pending!;
      final credentials = {'token': session.token, 'nonce': session.nonce};
      final status = await post(b.self!, 'status', credentials);
      expect(status.$2.containsKey('key'), isFalse);
      expect(
        (await post(b.self!, 'complete', {
          ...credentials,
          'key': a.store.config.key,
        })).$1,
        403,
      );
      b.allow();
      await exchange.timeout(const Duration(seconds: 5));
      expect(a.store.config.peers.single.name, 'Phone');
      expect(a.store.config.peers.single.key, b.store.config.key);
      expect(b.store.config.peers.single.key, a.store.config.key);
      expect(a.pending, isNull);
      expect(b.pending, isNull);
      await a.store.addText('paired sync');
      await servers.first.sync();
      expect(b.store.cards.single.text, 'paired sync');
    },
  );

  test(
    'wrong tokens, Reject, Cancel and expiry cannot release keys or save peers',
    () async {
      final a = await device('Desktop'), b = await device('Phone');
      var exchange = a.pair(b.self!);
      await pending(a, b);
      final session = b.pending!;
      expect(
        (await post(b.self!, 'status', {
          'token': 'x' * 32,
          'nonce': session.nonce,
        })).$1,
        404,
      );
      final rejected = expectLater(exchange, throwsFormatException);
      await b.reject();
      await rejected;
      exchange = a.pair(b.self!);
      await pending(a, b);
      await a.cancel();
      await exchange;
      expect(b.pending, isNull);
      exchange = a.pair(b.self!);
      await pending(a, b);
      final expired = expectLater(exchange, throwsFormatException);
      now = now.add(const Duration(minutes: 3));
      expect(
        (await post(b.self!, 'status', {
          'token': b.pending!.token,
          'nonce': b.pending!.nonce,
        })).$1,
        404,
      );
      await expired;
      expect(a.store.config.peers, isEmpty);
      expect(b.store.config.peers, isEmpty);
    },
  );

  test('QR Connect exchanges keys bidirectionally and rejects invalid capabilities', () async {
    final a = await device('Desktop'), b = await device('Phone');
    final bad = b.self!.qr('x' * 32);
    await expectLater(a.connectQr(bad), throwsFormatException);
    expect(a.store.config.peers, isEmpty);
    expect(b.store.config.peers, isEmpty);
    await a.connectQr(b.self!.qr(b.store.config.key));
    expect(a.store.config.peers.single.id, b.store.deviceId);
    expect(b.store.config.peers.single.id, a.store.deviceId);
    await a.connectQr(b.self!.qr(b.store.config.key));
    expect(a.store.config.peers, hasLength(1));
    expect(b.store.config.peers, hasLength(1));
  });

  test(
    'passive peer accepts pairing and scan changes do not cancel confirmation',
    () async {
      final a = await device('Desktop'), b = await device('Phone');
      await b.setDiscovering(false);
      final exchange = a.pair(b.self!);
      await pending(a, b);
      expect(b.discovering, isFalse);
      expect(
        a.pending!.code(a.store.deviceId),
        b.pending!.code(b.store.deviceId),
      );
      await a.setDiscovering(false);
      expect(a.pending, isNotNull);
      expect(b.pending, isNotNull);
      b.allow();
      await exchange;
      expect(a.store.config.peers.single.id, b.store.deviceId);
      expect(b.store.config.peers.single.id, a.store.deviceId);
    },
  );

  test(
    'passive UDP replies without scanning and expires requests independently',
    () async {
      final a = await device('Desktop'), b = await device('Phone');
      a.running = false;
      a.discovering = false;
      await a.start(servers.first.port, 'Desktop');
      expect(a.running, isTrue);
      expect(a.discovering, isFalse);
      final socket = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(socket.close);
      final reply = Completer<Datagram>();
      final subscription = socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final packet = socket.receive();
          if (packet != null && !reply.isCompleted) reply.complete(packet);
        }
      });
      addTearDown(subscription.cancel);
      socket.send(
        utf8.encode(
          jsonEncode({
            'allium': 1,
            'type': 'hello',
            'device': b.self!.toJson(),
          }),
        ),
        InternetAddress.loopbackIPv4,
        discoveryPort,
      );
      final received = await reply.future.timeout(const Duration(seconds: 2));
      final packet = jsonDecode(utf8.decode(received.data));
      expect(packet['type'], 'reply');
      expect(packet['device']['id'], a.store.deviceId);
      expect(a.nearby, isEmpty);
      final response = await post(
        DeviceInfo(a.store.deviceId, 'Desktop', [
          '127.0.0.1',
        ], servers.first.port),
        'request',
        {'device': b.self!.toJson(), 'token': 'x' * 32},
      );
      expect(response.$1, 200);
      expect(a.pending, isNotNull);
      now = now.add(const Duration(minutes: 3));
      await Future<void>.delayed(const Duration(milliseconds: 3100));
      expect(a.pending, isNull);
      await a.stop();
      expect(a.running, isFalse);
      expect(a.self, isNull);
    },
  );

  test(
    'sync retries reachable candidate IP and port binding falls back',
    () async {
      final a = await device('Desktop'), b = await device('Phone');
      a.store.config.peers.add(
        Peer(
          'http://127.0.0.1:1',
          b.store.config.key,
          addresses: b.self!.addresses,
        ),
      );
      await a.store.addText('candidate retry');
      await servers.first.sync();
      expect(b.store.cards.single.text, 'candidate retry');
      HttpServer? blocker;
      try {
        blocker = await HttpServer.bind(InternetAddress.anyIPv4, 9527);
      } on SocketException {
        /* An existing application already occupies the port. */
      }
      final fallback = PeerSync(a.store);
      servers.add(fallback);
      try {
        await fallback.start();
        expect(fallback.port, isNot(9527));
      } finally {
        await blocker?.close(force: true);
      }
    },
  );
}
