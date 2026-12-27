// Test-only transport harness. Real PeerSync sockets are bound to loopback.
// Cut both TCP directions mid-file. No changes to the production transport.
import 'dart:async';
import 'dart:io';

import 'package:allium/core/model.dart';
import 'package:allium/core/pairing.dart';
import 'package:allium/core/partial.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/sync.dart';
import 'package:allium/main.dart' show openInbox;
import 'package:crypto/crypto.dart';

// A fixture-only loopback link; neither parse nor log any application bytes.
// Only Phone initiates sync. Its GET and PUT use different TCP connections.
class _Link {
  final _active = <Socket>{};
  final cut = <bool>{};
  late final ServerSocket _listener;
  bool closed = false;

  Future<int> start(int destination) async {
    _listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _listener.listen((client) async {
      _active.add(client);
      Socket? server;
      try {
        server = await Socket.connect(
          InternetAddress.loopbackIPv4,
          destination,
        );
        if (closed) return;
        _active.add(server);
        await Future.any([
          _pipe(client, server, true),
          _pipe(server, client, false),
        ]);
      } on IOException {
        // One end may already be closed by the test or the receiving store.
      } finally {
        client.destroy();
        server?.destroy();
        _active.removeAll([client, ?server]);
      }
    });
    return _listener.port;
  }

  Future<void> _pipe(Socket from, Socket to, bool upload) async {
    var count = 0;
    await for (final chunk in from) {
      to.add(chunk);
      count += chunk.length;
      if (count >= 3 * PartialFile.blockSize && cut.add(upload)) {
        await to.flush();
        return; // Ending this pipe destroys both sockets, not just the reader.
      }
    }
  }

  Future<void> close() async {
    closed = true;
    await _listener.close();
    for (final socket in _active.toList()) {
      socket.destroy();
    }
  }
}

class _ObservedStore extends CardStore {
  _ObservedStore(super.directory, super.deviceId, {required super.privateFile});
  int resumed = 0;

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
    resumed = offset;
    await super.receiveLarge(
      card,
      bytes,
      progress,
      stopped,
      offset: offset,
      received: received,
      abort: abort,
    );
  }
}

Future<File> _payload(Directory root, String role) async {
  final file = File('${root.path}/$role.bin');
  final out = await file.open(mode: FileMode.write);
  try {
    await out.writeString(role);
    await out.setPosition(maxFileBytes + 137);
    await out.writeString('End $role');
  } finally {
    await out.close();
  }
  return file;
}

Future<void> crossCheck(
  Directory root,
  String fixture, {
  required bool mac,
  required void Function(String) report,
  required void Function(String) ready,
  String? endpoint,
}) async {
  final folder = Directory('${root.path}/cross');
  final initial = await openInbox(folder);
  final id = initial.deviceId;
  final key = initial.identity.pin;
  final store = _ObservedStore(
    initial.directory,
    id,
    privateFile: initial.privateFile,
  );
  store.space.available = initial.space.available;
  await initial.close();
  await store.open();
  final pairing = PairingService(store, onError: (e) => throw e);
  final sync = PeerSync(store)..pairingHandler = pairing.handle;
  final own = mac ? 'Mac' : 'Phone';
  final remote = mac ? 'Phone' : 'Mac';
  late Peer peer;
  _Link? link;
  try {
    await sync.start(address: InternetAddress.loopbackIPv4, port: 0);
    if (mac) link = _Link();
    final port = await link?.start(sync.port) ?? sync.port;
    pairing.self = DeviceInfo(id, fixture, ['127.0.0.1'], port, pin: key);
    pairing.running = pairing.discovering = true;
    await store.addText('From $own');
    await store.addAttachment(
      await File('${root.path}/$own.txt').writeAsString(own),
    );
    final large = await _payload(root, own);
    await store.addAttachment(large, confirmedSize: await large.length());
    final expected = await _payload(root, remote);
    final digest = await sha256.bind(expected.openRead()).single;
    final name = '$digest.bin';
    final timer = Stopwatch()..start();
    if (mac) {
      ready('$port $id $key');
      while (store.config.peers.isEmpty) {
        if (timer.elapsed.inSeconds > 35) throw StateError('pair timeout');
        final p = pairing.pending;
        if (p != null &&
            p.incoming &&
            !p.allowed &&
            p.peer.name == fixture &&
            p.peer.ips.single == '127.0.0.1') {
          pairing.allow();
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    } else {
      final host = endpoint!.split(' ');
      pairing.addListener(() {
        if (pairing.pending?.allowed == false) pairing.allow();
      });
      await pairing.pair(
        DeviceInfo(
          host[1],
          fixture,
          ['127.0.0.1'],
          int.parse(host.first),
          pin: host.last,
        ),
      );
    }
    peer = store.config.peers.single;
    var retried = false;
    var verified = false;
    while (true) {
      if (timer.elapsed.inSeconds > 75) throw StateError('transfer timeout');
      if (!mac) await sync.sync();
      final record = store.cards.where((c) => c.file == name).firstOrNull;
      if (!retried && sync.retrying(name)) {
        if (record == null ||
            !store.pending(record) ||
            await store.attachmentFile(name).exists()) {
          throw StateError('partial file became visible');
        }
        await sync.retry(name);
        retried = true;
        report('ALLIUM_DISCONNECT_OK $own pending unpublished retry');
      }
      if (!verified && record != null && !store.pending(record)) {
        if (!retried ||
            store.resumed < 2 * PartialFile.blockSize ||
            store.resumed % PartialFile.blockSize != 0 ||
            record.name != '$remote.bin' ||
            record.size != await expected.length() ||
            await sha256.bind(store.attachmentFile(name).openRead()).single !=
                digest) {
          throw StateError('verified resume');
        }
        final small = store.cards.singleWhere((c) => c.name == '$remote.txt');
        if (!store.cards.any((c) => c.text == 'From $remote') ||
            await (await store.exportAttachment(small)).readAsString() !=
                remote) {
          throw StateError('cross content');
        }
        report(
          'ALLIUM_RESUME_OK $own offset=${store.resumed} bytes=${record.size} sha256=$digest',
        );
        await store.addText('Verified $own');
        verified = true;
      }
      if (verified && store.cards.any((c) => c.text == 'Verified $remote')) {
        if (link != null && link.cut.length != 2) {
          throw StateError('missed TCP cut');
        }
        // Close only after Phone has seen both verification markers.
        if (!mac) {
          await store.addText('Delivery acknowledged');
          await sync.sync();
          break;
        }
        if (store.cards.any((c) => c.text == 'Delivery acknowledged')) break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
  } finally {
    await link?.close();
    await pairing.close();
    await sync.close();
    await store.close();
  }
  final reopened = await openInbox(folder);
  try {
    if (reopened.deviceId != id ||
        reopened.identity.pin != key ||
        reopened.config.peers.single.id != peer.id ||
        reopened.config.peers.single.key != peer.key ||
        reopened.cards.length != 9 ||
        reopened.cards.any(reopened.pending)) {
      throw StateError('cross reopen');
    }
    for (final file in reopened.cards.where((c) => c.size != null)) {
      final bytes = reopened.attachmentFile(file.file!).openRead();
      if ('${await sha256.bind(bytes).single}.bin' != file.file) {
        throw StateError('reopened attachment mismatch');
      }
    }
    report('ALLIUM_CROSS_OK $own pairing text file reopen');
  } finally {
    await reopened.close();
  }
}
