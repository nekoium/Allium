// Isolated acceptance only. The driver passes public endpoint metadata and
// compares the two displayed-code digests; it never reads the private records.
import 'dart:convert';
import 'dart:io';

import 'package:allium/core/model.dart';
import 'package:allium/core/pairing.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/sync.dart';
import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

const _size = maxFileBytes + 173;
const _ip = '127.0.0.1';

Future<void> until(Future<bool> Function() condition) async {
  final watch = Stopwatch()..start();
  while (!await condition()) {
    if (watch.elapsed.inSeconds > 360) throw StateError('Fixture timed out');
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
}

class Endpoint {
  Endpoint(this.root, {required this.phone});
  final Directory root;
  final bool phone;
  String get role => phone ? 'Android' : 'Windows';
  String get other => phone ? 'Windows' : 'Android';
  File file(String name) => File('${root.path}/$name');
  Future<void> signal(String name, [String value = 'ok']) =>
      atomicWrite(file(name), utf8.encode(value));
  Future<void> wait(String name) => until(file(name).exists);

  Future<CardStore> _open({bool initial = false}) async {
    final content = Directory('${root.path}/inbox');
    if (initial && !await file('legacy').exists()) {
      final id = const Uuid().v4();
      await signal('device', id);
      await atomicWrite(
        file('inbox/config.json'),
        utf8.encode(
          jsonEncode({
            id: {
              'mode': 'lan',
              'notifications': false,
              'port': 9527,
              'key': 'l' * 32,
              'peers': [
                {'address': 'http://127.0.0.1:1', 'key': 'm' * 32},
              ],
            },
          }),
        ),
      );
    }
    final store = CardStore(
      content,
      await file('device').readAsString(),
      privateFile: file('identity.v2'),
    );
    await store.open();
    if (store.config.needsPairing != initial || store.config.notifications) {
      throw StateError('Unexpected upgrade state');
    }
    if (initial) {
      if (store.config.peers.isNotEmpty) {
        throw StateError('Legacy trust imported');
      }
      await signal('pin', store.identity.pin);
    } else if (await file('pin').readAsString() != store.identity.pin) {
      throw StateError('Rotated on reopen');
    }
    return store;
  }

  List<int> _image(String name) =>
      base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==')
        ..[16] = name.codeUnitAt(0);
  Future<File> _payload(String name) async {
    final output = file('$name.bin');
    final handle = await output.open(mode: FileMode.write);
    try {
      await handle.writeString(name);
      await handle.setPosition(_size - 1);
      await handle.writeByte(1);
    } finally {
      await handle.close();
    }
    return output;
  }

  Future<void> _verify(CardStore store, PeerSync sync) async {
    final expected = await sha256
        .bind((await _payload(other)).openRead())
        .single;
    final image = '${sha256.convert(_image(other))}.gif';
    await until(() async {
      if (phone) await sync.sync();
      return store.cards.any((c) => c.text == other) &&
          store.cards.any((c) => c.image == image) &&
          store.cards.any(
            (c) => c.file == '$expected.bin' && !store.pending(c),
          );
    });
    if (await sha256
                .bind(store.attachmentFile('$expected.bin').openRead())
                .single !=
            expected ||
        '${sha256.convert(await store.imageFile(image).readAsBytes())}.gif' !=
            image) {
      throw StateError('Corrupt transfer');
    }
  }

  Future<void> initial({
    Future<PairingService> Function(CardStore)? attach,
  }) async {
    final store = await _open(initial: true);
    final pairing = attach == null
        ? PairingService(store, onError: (e) => throw e)
        : await attach(store);
    final sync = PeerSync(store)..pairingHandler = pairing.handle;
    try {
      await sync.start(address: InternetAddress.loopbackIPv4, port: 0);
      pairing.self = DeviceInfo(
        store.deviceId,
        role,
        [_ip],
        sync.port,
        pin: store.identity.pin,
      );
      pairing.running = true;
      try {
        await pairing.connectQr('allium://pair?v=1&data=e30=');
        throw StateError('Accepted old QR');
      } on FormatException {
        /* expected */
      }
      await store.addText(role);
      await store.addInlineImage(_image(role));
      await store.addAttachment(await _payload(role), confirmedSize: _size);
      Future<void>? exchange;
      if (phone) {
        final parts = (await file('endpoint').readAsString()).trim().split(' ');
        final target = DeviceInfo(
          parts[1],
          other,
          [_ip],
          int.parse(parts.first),
          pin: parts.last,
        );
        exchange = pairing.connectQr(target.qr());
      } else {
        await signal(
          'endpoint',
          '${sync.port} ${store.deviceId} ${store.identity.pin}',
        );
      }
      await until(() async => pairing.pending != null);
      final session = pairing.pending!;
      if (session.peer.name != other || session.peer.ips.single != _ip) {
        throw StateError('Unexpected peer');
      }
      await signal(
        'comparison',
        sha256.convert(utf8.encode(session.code(store.deviceId))).toString(),
      );
      await wait('allow');
      if (pairing.pending != session) throw StateError('Session changed');
      pairing.allow();
      await signal('approved');
      await exchange;
      await until(() async => store.config.peers.isNotEmpty);
      await _verify(store, sync);
      await signal('received');
      await wait('both');
    } finally {
      await pairing.close();
      await sync.close();
      await store.close();
    }
    await signal('closed');
  }

  Future<void> reconnect({Future<void> Function(CardStore)? check}) async {
    final store = await _open();
    await check?.call(store);
    final peer = store.config.peers.single;
    final sync = PeerSync(store);
    try {
      if (!phone) {
        final port = int.parse(
          (await file('endpoint').readAsString()).split(' ').first,
        );
        await sync.start(address: InternetAddress.loopbackIPv4, port: port);
        await signal('listening');
        await until(
          () async => store.cards.any((c) => c.text == 'reconnected'),
        );
        await store.forgetPeer(peer);
        await signal('removed');
        await wait('finish');
      } else {
        await store.addText('reconnected');
        await sync.sync();
        await until(() async {
          await sync.sync();
          return sync.statusFor(peer).reason == 'Key rejected';
        });
        await store.forgetPeer(peer);
      }
    } finally {
      await sync.close();
      await store.close();
    }
    final finalStore = await _open();
    if (finalStore.config.peers.isNotEmpty) {
      throw StateError('Unpair not durable');
    }
    await finalStore.close();
    await signal('done');
  }
}
