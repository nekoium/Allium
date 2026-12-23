// Alternate entry point for a disposable emulator or a headless desktop build.
// Never open the user's profile, clipboard, notifications, discovery or camera.
import 'dart:io';

import 'package:allium/controller.dart';
import 'package:allium/core/model.dart';
import 'package:allium/core/pairing.dart';
import 'package:allium/core/sync.dart';
import 'package:allium/main.dart' show openInbox;
import 'package:allium/platform.dart';
import 'package:allium/ui/app.dart';
import 'package:flutter/widgets.dart';

void report(String marker) {
  if (Platform.isIOS) {
    File('${Directory.systemTemp.path}/allium-result.txt')
        .writeAsStringSync('$marker\n', mode: FileMode.append, flush: true);
  } else if (Platform.isMacOS) {
    stderr.writeln(marker);
  } else {
    debugPrint(marker);
  }
}

// The disposable clients share the simulator host's loopback interface. Bind
// only there, skip discovery, and approve only the harness's fresh fixture.
Future<void> crossCheck(
  Directory root,
  String fixture,
  String? endpoint,
) async {
  final mac = Platform.isMacOS;
  final folder = Directory('${root.path}/cross');
  var store = await openInbox(folder);
  final id = store.deviceId;
  final key = store.config.key;
  final pairing = PairingService(store, onError: (e) => throw e);
  final sync = PeerSync(store)..pairingHandler = pairing.handle;
  await sync.start(address: InternetAddress.loopbackIPv4, port: 0);
  pairing.self = DeviceInfo(id, fixture, ['127.0.0.1'], sync.port);
  pairing.running = pairing.discovering = true;
  final own = mac ? 'Mac' : 'Phone';
  final remote = mac ? 'Phone' : 'Mac';
  await store.addText('From $own');
  await store.addAttachment(
    await File('${root.path}/$own.txt').writeAsString(own),
  );
  try {
    if (mac) {
      report('ALLIUM_FIXTURE ${sync.port} $id');
      final limit = DateTime.now().add(const Duration(seconds: 45));
      while (store.cards.length != 4) {
        if (DateTime.now().isAfter(limit)) throw StateError('fixture timeout');
        final p = pairing.pending;
        if (p != null &&
            p.incoming &&
            !p.allowed &&
            p.peer.name == fixture &&
            p.peer.ips.single == '127.0.0.1') {
          pairing.allow();
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    } else {
      final host = endpoint!.split(' ');
      await pairing.pair(
        DeviceInfo(host.last, fixture, ['127.0.0.1'], int.parse(host.first)),
      );
      await sync.sync();
      if (sync.errors.isNotEmpty) throw StateError('cross sync');
    }
    final record = store.cards.singleWhere(
      (card) => card.name == '$remote.txt',
    );
    if (!store.cards.any((card) => card.text == 'From $remote') ||
        await (await store.exportAttachment(record)).readAsString() != remote) {
      throw StateError('cross content');
    }
    final peer = store.config.peers.single;
    await pairing.close();
    await sync.close();
    await store.close();
    store = await openInbox(folder);
    if (store.deviceId != id ||
        store.config.key != key ||
        store.config.peers.single.id != peer.id ||
        store.config.peers.single.key != peer.key ||
        store.cards.length != 4) {
      throw StateError('cross reopen');
    }
    report('ALLIUM_CROSS_OK $own pairing text file reopen');
  } finally {
    await store.close();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    report('ALLIUM_SMOKE_START');
    final root = await Directory.systemTemp.createTemp('allium-smoke-');
    if (Platform.isMacOS || Platform.isIOS) {
      await native.invokeMethod<void>('excludeBackup', root.path);
    }
    if (!Platform.isAndroid) {
      final free = await native.invokeMethod<int>('availableBytes', root.path);
      if (free == null || free <= 0) throw StateError('capacity');
    }
    report('ALLIUM_SMOKE_CAPACITY');
    if (Platform.isIOS) {
      final config = File('${root.parent.path}/allium-fixture.txt');
      if (await config.exists()) {
        final lines = await config.readAsLines();
        await config.delete();
        await crossCheck(root, lines.first, lines.last);
      }
    } else if (Platform.isMacOS) {
      final fixture = Platform.environment['ALLIUM_FIXTURE'];
      if (fixture != null) await crossCheck(root, fixture, null);
    }
    final other = await openInbox(Directory('${root.path}/peer'));
    final server = PeerSync(other);
    await server.start(address: InternetAddress.loopbackIPv4, port: 0);
    var local = await openInbox(root);
    final id = local.deviceId;
    final peer = Peer(
      '127.0.0.1:${server.port}',
      other.config.key,
      id: other.deviceId,
    );
    local.config.peers.add(peer);
    await local.saveConfig();
    await local.addText('Saturday walk');
    final file = await File('${root.path}/route.txt')
        .writeAsString('Riverwalk');
    await local.addAttachment(file);
    await local.close();
    local = await openInbox(root);
    if (id != local.deviceId || local.config.peers.single.key != peer.key) {
      throw StateError('identity');
    }
    report('ALLIUM_SMOKE_IDENTITY');
    await other.addText('Meeting point');
    final sync = PeerSync(local);
    await sync.sync();
    if (sync.errors.isNotEmpty ||
        local.cards.length != 3 ||
        other.cards.length != 3) {
      throw StateError('sync');
    }
    final received = other.cards.singleWhere((card) => card.kind == 'file');
    final copy = await other.exportAttachment(received);
    if (await copy.readAsString() != 'Riverwalk') {
      throw StateError('attachment');
    }
    report('ALLIUM_SMOKE_TRANSFER');
    await sync.close();
    await server.close();
    await other.close();
    final app = AppController(local, PlatformServices(local));
    runApp(AlliumApp(controller: app));
    await WidgetsBinding.instance.endOfFrame;
    const marker =
        'ALLIUM_SMOKE_OK capacity identity peer sync attachment frame';
    report(marker);
    if (Platform.isWindows) {
      await File('${root.parent.path}/allium-smoke.ok')
          .writeAsString(marker, flush: true);
    }
    if (Platform.isMacOS || Platform.isWindows) {
      await app.close();
      await root.delete(recursive: true);
      exit(0);
    }
  } catch (error) {
    report('ALLIUM_SMOKE_FAILED ${error.runtimeType}');
    if (Platform.isMacOS || Platform.isWindows) exit(1);
  }
}
