import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:allium/core/identity.dart';
import 'package:allium/core/model.dart';
import 'package:allium/core/pairing.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

import 'lan_fixture.dart';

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
    pairing.self = DeviceInfo(
      store.deviceId,
      name,
      ['127.0.0.1'],
      server.port,
      pin: store.identity.pin,
    );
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
    final client = pinnedClient(device.pin);
    try {
      final request = await client.postUrl(
        Uri.parse('${device.addresses.first}/v2/pair/$path'),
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
      pin: 'a' * 64,
    );
    expect(info.ips, ordered);
    final peer = Peer(
      'https://100.84.12.5:9527',
      'k' * 32,
      pin: 'a' * 64,
      addresses: ips.map((ip) => 'https://$ip:9527').toList(),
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
    expect(
      Peer('127.0.0.1:9527', 'k' * 32, pin: 'a' * 64).address,
      'https://127.0.0.1:9527',
    );
    expect(
      Peer('localhost:9527', 'k' * 32, pin: 'a' * 64).address,
      'https://localhost:9527',
    );
    expect(
      () => Peer('169.254.1.1:9527', 'k' * 32, pin: 'a' * 64),
      throwsFormatException,
    );
  });

  test('concurrent probing skips a stalled first endpoint and keeps winner status', () async {
    final a = await device('Desktop'), b = await device('Phone');
    final stalled = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      b.store.identity.context,
    );
    addTearDown(() => stalled.close(force: true));
    final requested = Completer<void>();
    stalled.listen((request) {
      if (!requested.isCompleted) requested.complete();
      // Deliberately never send headers; the reachable candidate must not wait.
    });
    final peer = Peer(
      '127.0.0.1:${stalled.port}',
      b.store.grant,
      pin: b.store.identity.pin,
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
    final wrong = Peer(
      b.self!.addresses.single,
      'x' * 32,
      pin: b.store.identity.pin,
    );
    a.store.config.peers = [wrong];
    await servers.first.sync();
    expect(servers.first.statusFor(wrong).state, PeerConnectionState.offline);
    expect(servers.first.statusFor(wrong).reason, 'Key rejected');
    expect(await servers.first.verifyPeer(wrong), isNull);
  });

  test('a slower failing candidate cannot hide an identity change', () async {
    final a = await device('Desktop'), b = await device('Phone');
    // The first endpoint presents a different certificate. A second endpoint
    // passes TLS but returns an unrelated server error later.
    final slow = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      a.store.identity.context,
    );
    addTearDown(() => slow.close(force: true));
    slow.listen((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
    });
    final peer = Peer(
      b.self!.addresses.single,
      'k' * 32,
      pin: a.store.identity.pin,
      addresses: ['127.0.0.1:${slow.port}'],
    );
    a.store.config.peers.add(peer);
    await servers.first.sync();
    expect(
      servers.first.statusFor(peer).reason,
      'Check identity or update both devices',
    );
  });

  test('synced background polls notify only for displayed changes', () async {
    now = DateTime(2026, 12, 5, 12, 34, 10);
    final a = await device('Desktop'), b = await device('Phone');
    var peer = Peer(
      b.self!.addresses.single,
      b.store.grant,
      pin: b.store.identity.pin,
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
    peer = Peer(
      '127.0.0.1:${alternate.port}',
      peer.key,
      pin: peer.pin,
      id: peer.id,
    );
    a.store.config.peers = [peer];
    await servers.first.sync();
    expect(states, [PeerConnectionState.synced]);
    expect(servers.first.statusFor(peer).address, peer.address);
  });

  test(
    'offline background retries stay steady until error or recovery',
    () async {
      final a = await device('Desktop'), b = await device('Phone');
      var peer = Peer(
        b.self!.addresses.single,
        'x' * 32,
        pin: b.store.identity.pin,
        id: b.store.deviceId,
      );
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
      peer = Peer(
        '127.0.0.1:$closedPort',
        peer.key,
        pin: peer.pin,
        id: peer.id,
      );
      a.store.config.peers = [peer];
      await servers.first.sync();
      expect(states, [PeerConnectionState.offline]);
      expect(servers.first.statusFor(peer).reason, 'Unreachable');
      states.clear();
      await servers.first.sync();
      expect(states, isEmpty);
      peer = Peer(
        b.self!.addresses.single,
        b.store.grant,
        pin: b.store.identity.pin,
        id: peer.id,
      );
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
      b.store.grant,
      pin: b.store.identity.pin,
      id: b.store.deviceId,
      name: 'Saved phone',
      addresses: ['https://100.84.12.5:9527'],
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
        jsonEncode({'allium': 2, 'type': 'hello', 'device': info.toJson()}),
      ),
      InternetAddress.loopbackIPv4,
      a.boundDiscoveryPort,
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
      containsAll([b.self!.addresses.single, 'https://100.84.12.5:9527']),
    );
    expect(updated.addresses, isNot(contains(old.address)));
    for (var i = 0; i < 100 && b.store.cards.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(b.store.cards.single.text, 'rediscovered');
    final saved = CardStore(a.store.directory, a.store.deviceId);
    await saved.open();
    stores.add(saved);
    expect(saved.config.peers.single.addresses, updated.addresses);
  });

  test('rediscovery ignores wrong keys, unknown IDs and peers removed during verification', () async {
    final a = await device('Desktop'), b = await device('Phone');
    await a.setDiscovering(false);
    final old = Peer(
      '192.168.10.99:9527',
      'x' * 32,
      pin: b.store.identity.pin,
      id: b.store.deviceId,
      name: 'Saved',
    );
    a.store.config.peers.add(old);
    await a.rediscover(b.self!);
    expect(a.store.config.peers.single, same(old));
    await a.rediscover(
      DeviceInfo(
        const Uuid().v4(),
        'Unknown',
        b.self!.ips,
        b.self!.port,
        pin: 'a' * 64,
      ),
    );
    expect(a.store.config.peers.single, same(old));
    a.store.config.mode = 'syncthing';
    a.store.config.peers[0] = b.self!.toPeer('t' * 32);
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

  test('pinned peers and multiple address metadata round-trip', () {
    final old = Peer.fromJson({
      'address': '192.168.1.10:9527',
      'key': 'k' * 32,
      'pin': 'a' * 64,
    });
    expect(old.address, 'https://192.168.1.10:9527');
    expect(old.displayName, '192.168.1.10');
    final modern = Peer(
      old.address,
      old.key,
      pin: old.pin,
      id: const Uuid().v4(),
      name: 'Desktop',
      addresses: ['https://100.84.12.5:9527'],
    );
    final loaded = Peer.fromJson(modern.toJson());
    expect(loaded.addresses, modern.addresses);
    expect(loaded.name, 'Desktop');
    expect(loaded.displayAddresses, '192.168.1.10 · 100.84.12.5');
    expect(
      () => Peer('https://localhost/path', old.key, pin: old.pin),
      throwsFormatException,
    );
  });

  test(
    'device and QR payloads validate version, IDs, IPs, ports and keys',
    () async {
      final a = await device('Desktop');
      final qr = a.self!.qr();
      final (decoded, key) = decodePairingQr(qr);
      expect(decoded.toJson(), a.self!.toJson());
      expect(key, a.store.identity.pin);
      expect(a.self!.toJson().containsKey('key'), isFalse);
      for (final value in [
        '',
        'https://example.com',
        qr.replaceFirst('v=2', 'v=1'),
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
        'allium': 2,
        'type': 'hello',
        'device': value.toJson(),
      };
      expect(a.acceptAnnouncement(announcement(a.self!)), isNull);
      a.acceptAnnouncement(announcement(b.self!));
      expect(a.nearby.single.name, 'Phone');
      now = now.add(const Duration(seconds: 13));
      expect(a.nearby, isEmpty);
      a.store.config.peers.add(b.self!.toPeer('t' * 32));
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
        matches(RegExp(r'^[A-F0-9]{4}(\s[A-F0-9]{4}){5}$')),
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
          'key': a.store.identity.pin,
        })).$1,
        403,
      );
      a.allow();
      b.allow();
      await exchange.timeout(const Duration(seconds: 5));
      expect(a.store.config.peers.single.name, 'Phone');
      expect(a.store.config.peers.single.key, b.store.config.peers.single.key);
      expect(b.store.config.peers.single.pin, a.store.identity.pin);
      expect(a.pending, isNull);
      expect(b.pending, isNull);
      await a.store.addText('paired sync');
      await servers.first.sync();
      expect(b.store.cards.single.text, 'paired sync');
      final known = a.store.config.peers.single;
      expect(await servers.first.verifyPeer(known), isNotNull);
      // A different certificate at a known address cannot receive credentials.
      final replaced = Peer(known.address, known.key, pin: 'f' * 64);
      expect(await servers.first.verifyPeer(replaced), isNull);
      b.store.config.peers.clear();
      await b.store.saveConfig();
      expect(await servers.first.verifyPeer(known), isNull);
      expect((await post(b.self!, 'complete', credentials)).$1, 404);
      expect(b.store.config.peers, isEmpty);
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

  test('v1 discovery and plaintext listener never acquire trust or receive a bearer', () async {
    final a = await device('Desktop');
    expect(
      a.acceptAnnouncement({
        'allium': 1,
        'type': 'hello',
        'device': a.self!.toJson(),
      }),
      isNull,
    );
    expect(a.incompatibleNearby, isTrue);
    expect(a.nearby, isEmpty);
    expect(
      () => Peer('http://127.0.0.1:1234', 'k' * 32, pin: 'a' * 64),
      throwsFormatException,
    );
    final old = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => old.close(force: true));
    final request = await old.getUrl(
      Uri.parse('http://127.0.0.1:${servers.first.port}/v1/records'),
    );
    await expectLater(
      request.close().timeout(const Duration(seconds: 5)),
      throwsA(isA<IOException>()),
    );
    expect(a.store.config.peers, isEmpty);
    final legacy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(legacy.close);
    final first = Completer<List<int>>();
    legacy.listen((socket) async {
      final hello = await socket.first;
      if (!first.isCompleted) first.complete(hello);
      socket.destroy();
    });
    final peer = Peer('127.0.0.1:${legacy.port}', 'k' * 32, pin: 'a' * 64);
    expect(await servers.first.verifyPeer(peer), isNull);
    final bytes = await first.future;
    expect(bytes.first, 22); // TLS handshake, never an HTTP negotiation.
    expect(latin1.decode(bytes), isNot(contains(peer.key)));
  });

  test('QR Connect exchanges keys bidirectionally and rejects invalid capabilities', () async {
    final a = await device('Desktop'), b = await device('Phone');
    final bad = DeviceInfo.fromJson({...b.self!.toJson(), 'pin': '0' * 64})
        .qr();
    await expectLater(a.connectQr(bad), throwsFormatException);
    expect(a.store.config.peers, isEmpty);
    expect(b.store.config.peers, isEmpty);
    a.store.config.needsPairing = b.store.config.needsPairing = true;
    final exchange = a.connectQr(b.self!.qr());
    await pending(a, b);
    b.allow();
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(a.store.config.peers, isEmpty);
    expect(b.store.config.peers, isEmpty);
    a.allow();
    await exchange;
    expect(a.store.config.peers.single.id, b.store.deviceId);
    expect(b.store.config.peers.single.id, a.store.deviceId);
    expect(a.store.config.peers, hasLength(1));
    expect(b.store.config.peers, hasLength(1));
    for (final previous in [a.store, b.store]) {
      final reopened = CardStore(previous.directory, previous.deviceId);
      stores.add(reopened);
      await reopened.open();
      expect(reopened.identity.pin, previous.identity.pin);
      expect(reopened.config.needsPairing, isFalse);
      final lan = PeerSync(reopened);
      servers.add(lan);
      final peer = reopened.config.peers.single;
      expect(await lan.verifyPeer(peer), peer.address);
    }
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
      a.allow();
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
            'allium': 2,
            'type': 'hello',
            'device': b.self!.toJson(),
          }),
        ),
        InternetAddress.loopbackIPv4,
        a.boundDiscoveryPort,
      );
      final received = await reply.future.timeout(const Duration(seconds: 2));
      final packet = jsonDecode(utf8.decode(received.data));
      expect(packet['type'], 'reply');
      expect(packet['device']['id'], a.store.deviceId);
      expect(a.nearby, isEmpty);
      final response = await post(
        DeviceInfo(
          a.store.deviceId,
          'Desktop',
          ['127.0.0.1'],
          servers.first.port,
          pin: a.store.identity.pin,
        ),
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
          'https://127.0.0.1:1',
          b.store.grant,
          pin: b.store.identity.pin,
          addresses: b.self!.addresses,
        ),
      );
      await a.store.addText('candidate retry');
      await servers.first.sync();
      expect(b.store.cards.single.text, 'candidate retry');
      final fallback = PeerSync(a.store);
      servers.add(fallback);
      a.store.config.port = servers.first.port;
      await fallback.start(address: InternetAddress.loopbackIPv4);
      expect(fallback.port, isNot(servers.first.port));
    },
  );
}
