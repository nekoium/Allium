// Alternate entry point for a disposable emulator or a headless desktop build.
// Never open the user's profile, clipboard, notifications, discovery or camera.
import 'dart:io';

import 'package:allium/controller.dart';
import 'package:allium/core/model.dart';
import 'package:flutter/services.dart';

import 'apple_transfer.dart';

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

Future<void> nativeCheck(Directory root) async {
  final folder = Directory('${root.path}/native');
  final store = await openInbox(folder);
  final platform = PlatformServices(store);
  final failures = <Object>[];
  final subscription = platform.errors.stream.listen(failures.add);
  final mac = Platform.isMacOS;
  final name = mac ? 'drop.txt' : 'picked.txt';
  final file = await File('${root.path}/$name').writeAsString('Synthetic');
  try {
    // Fail closed if built without the isolated native fixture.
    if (await native.invokeMethod<bool>('smokeReady') != true) {
      throw StateError('unsafe smoke build');
    }
    await platform.initialize();
    final marker = await native.invokeMethod<String>('smokeEvents', file.path);
    if (marker == null) throw StateError('no native result');
    report(marker);
    final timer = Stopwatch()..start();
    Future<void> count(int value) async {
      while (store.cards.length != value) {
        if (timer.elapsed.inSeconds > 15 || failures.isNotEmpty) {
          throw StateError('import');
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    await count(mac ? 1 : 4);
    final card = store.cards.singleWhere((c) => c.name == name);
    if (await (await store.exportAttachment(card)).readAsString() !=
        'Synthetic') {
      throw StateError('incorrect import');
    }
    if (mac) {
      final old = await native.invokeMethod<int>('clipboardSequence');
      await platform.copy(card);
      try {
        await native.invokeMethod<void>('copyFile', {
          'path': file.path,
          'sequence': old,
        });
        throw StateError('stale clipboard write');
      } on PlatformException catch (e) {
        if (e.code != 'clipboard') rethrow;
      }
      final paths = await native.invokeListMethod<String>('clipboardFiles');
      if (paths?.length != 1 ||
          await File(paths!.single).readAsString() != 'Synthetic') {
        throw StateError('private pasteboard');
      }
      await platform.paste();
      await count(2);
      if (!await file.exists()) throw StateError('drop source removed');
      report('ALLIUM_PRIVATE_BOARD_OK copy stale paste');
    } else {
      final shared = store.cards.singleWhere((c) => c.name == 'shared.bin');
      if (!store.cards.any((c) => c.text == 'Share fixture') ||
          !store.cards.any((c) => c.text == 'Legacy text') ||
          await (await store.exportAttachment(shared)).readAsString() !=
              'Shared payload') {
        throw StateError('share provider');
      }
      report('ALLIUM_PROVIDER_OK NSString plain-text file');
    }
  } finally {
    await subscription.cancel();
    await platform.dispose();
    await store.close();
  }
  final reopened = await openInbox(folder);
  try {
    if (reopened.cards.length != (mac ? 2 : 4) ||
        failures.isNotEmpty ||
        reopened.deviceId != store.deviceId) {
      throw StateError('reopen');
    }
    report('ALLIUM_NATIVE_REOPEN_OK');
  } finally {
    await reopened.close();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    report('ALLIUM_SMOKE_START');
    if (Platform.isIOS) {
      // UIKit must have a presented Flutter surface before exercising Files.
      runApp(const SizedBox.shrink());
      await WidgetsBinding.instance.endOfFrame;
    }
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
        await crossCheck(
          root,
          lines.first,
          mac: false,
          report: report,
          endpoint: lines.last,
          ready: (_) => throw StateError('host'),
        );
        await nativeCheck(root);
      }
    } else if (Platform.isMacOS) {
      final fixture = Platform.environment['ALLIUM_FIXTURE'];
      if (fixture != null) {
        await crossCheck(
          root,
          fixture,
          mac: true,
          report: report,
          ready: (endpoint) => report('ALLIUM_FIXTURE $endpoint'),
        );
      }
      // Window, private pasteboard and drop regression checks also run
      // without an iOS partner. No global hotkey or status item is installed.
      await nativeCheck(root);
    }
    final other = await openInbox(Directory('${root.path}/peer'));
    final server = PeerSync(other);
    await server.start(address: InternetAddress.loopbackIPv4, port: 0);
    var local = await openInbox(root);
    final id = local.deviceId;
    final peer = Peer(
      '127.0.0.1:${server.port}',
      's' * 32,
      pin: other.identity.pin,
      id: other.deviceId,
    );
    other.config.peers.add(
      Peer('127.0.0.1:1', peer.key, pin: local.identity.pin),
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
    final code = error is PlatformException ? ' ${error.code}' : '';
    report('ALLIUM_SMOKE_FAILED ${error.runtimeType}$code');
    if (Platform.isMacOS || Platform.isWindows) exit(1);
  }
}
