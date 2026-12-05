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
      verifyPeer: (peer) => servers[stores.indexOf(store)].verifyPeer(peer),
      onRediscovered: () => servers[stores.indexOf(store)].sync(),
    );
    services.add(pairing);
    final server = PeerSync(store, clock: () => now)
      ..pairingHandler = pairing.handle;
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

  test(
    'local IPv4 collection excludes cellular interfaces but keeps Tailscale',
    () {
      ({String name, Iterable<InternetAddress> addresses}) interface(
        String name,
        List<String> ips,
      ) => (name: name, addresses: ips.map(InternetAddress.new));
      expect(
        localIpv4Addresses([
          interface('wlan0', ['192.168.1.20']),
          interface('tailscale0', ['100.84.12.5']),
          interface('rmnet_data0', ['100.64.0.1']),
          interface('CCMNI0', ['100.65.0.1']),
          interface('Pdp_ip0', ['100.66.0.1']),
          interface('SETH0', ['100.67.0.1']),
          interface('rmnet0', ['10.10.0.1']),
          interface('lo', ['127.0.0.1']),
          interface('ethernet', ['169.254.1.1']),
          interface('vEthernet', ['172.20.0.1']),
        ]),
        ['192.168.1.20', '100.84.12.5'],
      );
    },
  );

  test('address policy is shared by discovery, storage and display', () {
    final ips = [
      '172.20.0.1',
      '100.84.12.5',
      '169.254.10.2',
      '10.1.2.3',
      '172.16.10.2',
      '192.168.1.20',
      '224.0.0.1',
      '0.0.0.0',
    ];
    const ordered = [
      '192.168.1.20',
      '10.1.2.3',
      '172.16.10.2',
      '100.84.12.5',
      '172.20.0.1',
    ];
    expect(orderedIps(ips), ordered);
    final info = DeviceInfo(
      const Uuid().v4(),
      'Phone',
      ips.take(6).toList(),
      9527,
    );
    expect(info.ips, ordered);
    final peer = Peer(
      'http://100.84.12.5:9527',
      'k' * 32,
      addresses: ips.map((ip) => 'http://$ip:9527').toList(),
    );
    expect(peer.addresses.map((a) => Uri.parse(a).host), ordered);
    expect(peer.displayAddresses, ordered.join(' · '));
    expect(orderedIps(ips, virtualIps: {'172.20.0.1', '10.1.2.3'}), [
      '192.168.1.20',
      '172.16.10.2',
      '100.84.12.5',
    ]);
    expect(
      orderedIps(['192.168.1.20', '100.84.12.5'], virtualIps: {'100.84.12.5'}),
      ['192.168.1.20', '100.84.12.5'],
    );
    expect(Peer('127.0.0.1:9527', 'k' * 32).address, 'http://127.0.0.1:9527');
    expect(Peer('localhost:9527', 'k' * 32).address, 'http://localhost:9527');
    expect(() => Peer('169.254.1.1:9527', 'k' * 32), throwsFormatException);
  });

  test('concurrent probing skips a stalled first endpoint and keeps winner status', () async {
    final a = await device('Desktop'), b = await device('Phone');
    final stalled = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => stalled.close(force: true));
    final requested = Completer<void>();
    stalled.listen((request) {
      if (!requested.isCompleted) requested.complete();
      // Deliberately never send headers; the reachable candidate must not wait.
    });
    final peer = Peer(
      '127.0.0.1:${stalled.port}',
      b.store.config.key,
      id: b.store.deviceId,
      addresses: b.self!.addresses,
    );
    a.store.config.peers.add(peer);
    final states = <PeerConnectionState>[];
    servers.first.addListener(
      () => states.add(servers.first.statusFor(peer).state),
    );
    await a.store.addText('race winner');
    await servers.first.sync().timeout(const Duration(seconds: 2));
    await requested.future.timeout(const Duration(seconds: 1));
    expect(b.store.cards.single.text, 'race winner');
    expect(states, [PeerConnectionState.syncing, PeerConnectionState.synced]);
    final status = servers.first.statusFor(peer);
    expect(status.address, b.self!.addresses.single);
    expect(status.lastSynced, isNotNull);
    expect(servers.first.errors, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(servers.first.statusFor(peer).state, PeerConnectionState.synced);
    final wrong = Peer(b.self!.addresses.single, 'x' * 32);
    a.store.config.peers = [wrong];
    await servers.first.sync();
    expect(servers.first.statusFor(wrong).state, PeerConnectionState.offline);
    expect(servers.first.statusFor(wrong).reason, 'Key rejected');
    expect(await servers.first.verifyPeer(wrong), isNull);
  });

  test('synced background polls notify only for displayed changes', () async {
    now = DateTime(2026, 12, 5, 12, 34, 10);
    final a = await device('Desktop'), b = await device('Phone');
    var peer = Peer(
      b.self!.addresses.single,
      b.store.config.key,
      id: b.store.deviceId,
    );
    a.store.config.peers = [peer];
    final states = <PeerConnectionState>[];
    servers.first.addListener(
      () => states.add(servers.first.statusFor(peer).state),
    );
    await servers.first.sync();
    expect(states, [PeerConnectionState.syncing, PeerConnectionState.synced]);
    states.clear();
    await a.store.addText('silent background transfer');
    for (var i = 0; i < 3; i++) {
      now = now.add(const Duration(seconds: 2));
      await servers.first.sync();
      expect(servers.first.statusFor(peer).lastSynced, now);
    }
    expect(b.store.cards.single.text, 'silent background transfer');
    expect(states, isEmpty);
    now = now.add(const Duration(minutes: 1));
    await servers.first.sync();
    expect(states, [PeerConnectionState.synced]);
    states.clear();
    final alternate = PeerSync(b.store);
    servers.add(alternate);
    await alternate.start(address: InternetAddress.loopbackIPv4, port: 0);
    peer = Peer('127.0.0.1:${alternate.port}', peer.key, id: peer.id);
    a.store.config.peers = [peer];
    await servers.first.sync();
    expect(states, [PeerConnectionState.synced]);
    expect(servers.first.statusFor(peer).address, peer.address);
  });

  test(
    'offline background retries stay steady until error or recovery',
    () async {
      final a = await device('Desktop'), b = await device('Phone');
      var peer = Peer(b.self!.addresses.single, 'x' * 32, id: b.store.deviceId);
      a.store.config.peers = [peer];
      final states = <PeerConnectionState>[];
      servers.first.addListener(
        () => states.add(servers.first.statusFor(peer).state),
      );
      await servers.first.sync();
      expect(states, [
        PeerConnectionState.syncing,
        PeerConnectionState.offline,
      ]);
      expect(servers.first.statusFor(peer).reason, 'Key rejected');
      states.clear();
      for (var i = 0; i < 3; i++) {
        await servers.first.sync();
      }
      expect(states, isEmpty);
      final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final closedPort = closed.port;
      await closed.close(force: true);
      peer = Peer('127.0.0.1:$closedPort', peer.key, id: peer.id);
      a.store.config.peers = [peer];
      await servers.first.sync();
      expect(states, [PeerConnectionState.offline]);
      expect(servers.first.statusFor(peer).reason, 'Unreachable');
      states.clear();
      await servers.first.sync();
      expect(states, isEmpty);
      peer = Peer(b.self!.addresses.single, b.store.config.key, id: peer.id);
      a.store.config.peers = [peer];
      await servers.first.sync();
      expect(states, [PeerConnectionState.synced]);
      expect(servers.first.statusFor(peer).reason, isNull);
      expect(servers.first.errors, isEmpty);
    },
  );

  test('background UDP refresh authenticates paired identity and changed port before saving', () async {
    final a = await device('Desktop'), b = await device('Phone');
    a.running = false;
    await a.setDiscovering(false);
    await a.start(
      servers.first.port,
      'Desktop',
      discoveryAddress: InternetAddress.loopbackIPv4,
    );
    final old = Peer(
      '192.168.10.99:9527',
      b.store.config.key,
      id: b.store.deviceId,
      name: 'Saved phone',
      addresses: ['http://100.84.12.5:9527'],
    );
    a.store.config.peers.add(old);
    await a.store.saveConfig();
    await a.store.addText('rediscovered');
    final socket = await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(socket.close);
    void announce(DeviceInfo info) => socket.send(
      utf8.encode(
        jsonEncode({'allium': 1, 'type': 'hello', 'device': info.toJson()}),
      ),
      InternetAddress.loopbackIPv4,
      discoveryPort,
    );
    announce(b.self!);
    for (var i = 0; i < 100 && a.store.config.peers.single == old; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final updated = a.store.config.peers.single;
    expect(a.discovering, isFalse);
    expect(a.nearby, isEmpty);
    expect(updated.id, old.id);
    expect(updated.name, 'Saved phone');
    expect(updated.key, old.key);
    expect(
      updated.addresses,
      containsAll([b.self!.addresses.single, 'http://100.84.12.5:9527']),
    );
    expect(updated.addresses, isNot(contains(old.address)));
    for (var i = 0; i < 100 && b.store.cards.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(b.store.cards.single.text, 'rediscovered');
    final saved = jsonDecode(
      await File('${a.store.directory.path}/config.json').readAsString(),
    );
    expect(
      saved[a.store.deviceId]['peers'].single['addresses'],
      updated.addresses,
    );
  });

  test('rediscovery ignores wrong keys, unknown IDs and peers removed during verification', () async {
    final a = await device('Desktop'), b = await device('Phone');
    await a.setDiscovering(false);
    final old = Peer(
      '192.168.10.99:9527',
      'x' * 32,
      id: b.store.deviceId,
      name: 'Saved',
    );
    a.store.config.peers.add(old);
    await a.rediscover(b.self!);
    expect(a.store.config.peers.single, same(old));
    await a.rediscover(
      DeviceInfo(const Uuid().v4(), 'Unknown', b.self!.ips, b.self!.port),
    );
    expect(a.store.config.peers.single, same(old));
    a.store.config.mode = 'syncthing';
    a.store.config.peers[0] = b.self!.toPeer(b.store.config.key);
    await a.rediscover(b.self!);
    expect(a.store.config.peers.single.addresses, b.self!.addresses);

    final gate = Completer<String?>();
    final guarded = PairingService(
      a.store,
      onError: (error) => fail('$error'),
      verifyPeer: (_) => gate.future,
    );
    services.add(guarded);
    guarded.running = true;
    a.store.config.mode = 'lan';
    a.store.config.peers[0] = old;
    final refresh = guarded.rediscover(b.self!);
    expect(a.store.config.peers.single, same(old));
    a.store.config.peers.clear();
    gate.complete(b.self!.addresses.single);
    await refresh;
    expect(a.store.config.peers, isEmpty);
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
      expect(a.acceptAnnouncement(announcement(b.self!)), isNotNull);
      expect(a.nearby, isEmpty);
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
      await a.start(
        servers.first.port,
        'Desktop',
        discoveryAddress: InternetAddress.loopbackIPv4,
      );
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
