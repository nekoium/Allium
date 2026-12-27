import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:allium/controller.dart';
import 'package:allium/core/model.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/sync.dart';
import 'package:allium/main.dart' show openInbox;
import 'package:allium/platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'lan_fixture.dart';

class _Loopback extends HttpOverrides {}

class _Apple extends PlatformServices {
  _Apple(super.store, {this.desktop = false});
  final bool desktop;
  @override
  bool get isWindows => false;
  @override
  bool get isAndroid => false;
  @override
  bool get isIOS => !desktop;
  @override
  bool get isMac => desktop;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late CardStore store;
  late List<MethodCall> calls;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() async {
    await Directory('.tmp').create(recursive: true);
    root = await Directory('.tmp').createTemp('apple-');
    calls = [];
    messenger.setMockMethodCallHandler(native, (call) async {
      calls.add(call);
      return switch (call.method) {
        'availableBytes' => 1000000000,
        'clipboardSequence' => 42,
        'beginFolder' => '${root.path}/folder',
        _ => null,
      };
    });
    store = await openInbox(root);
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(native, null);
    await store.close();
    await root.delete(recursive: true);
  });

  test(
    'relaunch retains identity, peer and credentials; syncs both ways',
    () async {
      final remote = await openInbox(Directory('${root.path}/other'));
      final server = PeerSync(remote);
      await server.start(address: InternetAddress.loopbackIPv4, port: 0);
      final peer = Peer(
        '127.0.0.1:${server.port}',
        remote.grant,
        pin: remote.identity.pin,
        id: remote.deviceId,
      );
      final identity = store.deviceId;
      final key = store.identity.pin;
      store.config.peers.add(peer);
      await store.saveConfig();
      await store.addText('From Apple');
      await store.close();
      store = await openInbox(root);
      expect(store.deviceId, identity);
      expect(store.identity.pin, key);
      expect(store.config.peers.single.toJson(), peer.toJson());
      final client = PeerSync(store);
      try {
        await remote.addText('From existing peer');
        await HttpOverrides.runWithHttpOverrides(client.sync, _Loopback());
        expect(client.errors, isEmpty);
        for (final inbox in [remote, store]) {
          expect(
            inbox.cards.map((c) => c.text),
            unorderedEquals(['From Apple', 'From existing peer']),
          );
        }
      } finally {
        await client.close();
        await server.close();
        await remote.close();
      }
    },
  );

  test(
    'Apple actions export named copies; cancelled Files picker reports no save',
    () async {
      final phone = _Apple(store);
      final mac = _Apple(store, desktop: true);
      final source = await File('${root.path}/sample.txt')
          .writeAsString('sample');
      final file = await store.addAttachment(source);
      await phone.share(file);
      final exported = File(calls.last.arguments['path'] as String);
      expect(exported.uri.pathSegments.last, 'sample.txt');
      expect(
        exported.path,
        isNot(store.attachmentFile(file.file!).absolute.path),
      );
      expect(await exported.readAsString(), 'sample');
      expect(await phone.download(file), isEmpty);
      await mac.copy(file);
      expect(calls.last.method, 'copyFile');
      expect(calls.last.arguments['sequence'], 42);
      final started = store.clock() - 12000;
      final image = await store.addInlineImage([
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
      ], timestamp: started);
      await mac.share(image);
      expect(calls.last.arguments['path'], endsWith('Allium-${image.id}.png'));
      expect(image.timestamp, started);
      await store.delete(file.id);
      await expectLater(phone.share(file), throwsFormatException);
      await phone.dispose();
      await mac.dispose();
    },
  );

  test(
    'resume triggers scoped folder sync and ignores unknown configuration',
    () async {
      final phone = _Apple(store);
      store.config.mode = 'syncthing';
      store.config.folder = 'Selected';
      await store.addText('Fixture');
      final app = AppController(store, phone);
      app.didChangeAppLifecycleState(AppLifecycleState.paused);
      app.didChangeAppLifecycleState(AppLifecycleState.resumed);
      for (
        var attempt = 0;
        attempt < 200 && !calls.any((c) => c.method == 'endFolder');
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        calls.where((c) => c.method == 'beginFolder').single.arguments,
        'Selected',
      );
      expect(calls.last.method, 'endFolder');
      final config = File('${root.path}/folder/config.json');
      expect(await config.exists(), isFalse);
      await config.writeAsString('invalid');
      await phone.syncSelectedFolder('Selected');
      expect(await config.readAsString(), 'invalid');
      expect(calls.last.method, 'endFolder');
      await app.close();
      store = await openInbox(root);
    },
  );
}
