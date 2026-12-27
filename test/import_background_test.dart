import 'dart:io';
import 'dart:typed_data';

import 'package:allium/core/model.dart';
import 'package:allium/core/store.dart';
import 'package:allium/platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

class _WindowsPlatform extends PlatformServices {
  _WindowsPlatform(super.store);

  @override
  bool get isWindows => true;
  @override
  bool get isMac => false;

  @override
  int clipboardSequence() => 123;
}

// One red pixel, uncompressed 24-bit Windows BMP including row padding.
Uint8List bmp() {
  final bytes = Uint8List(58);
  final data = ByteData.sublistView(bytes);
  bytes.setRange(0, 2, [0x42, 0x4d]);
  data.setUint32(2, 58, Endian.little);
  data.setUint32(10, 54, Endian.little);
  data.setUint32(14, 40, Endian.little);
  data.setInt32(18, 1, Endian.little);
  data.setInt32(22, 1, Endian.little);
  data.setUint16(26, 1, Endian.little);
  data.setUint16(28, 24, Endian.little);
  data.setUint32(34, 4, Endian.little);
  bytes[56] = 255;
  return bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late CardStore store;
  setUp(() async {
    await Directory('.tmp').create(recursive: true);
    directory = await Directory('.tmp').createTemp('import-');
    store = CardStore(directory, const Uuid().v4());
    await store.open();
  });
  tearDown(() async {
    await store.close();
    await directory.delete(recursive: true);
  });

  test(
    'BMP imports as PNG but non-whitelisted sync blobs stay rejected',
    () async {
      final card = await store.addImage(bmp());
      expect(card.image, endsWith('.png'));
      final bytes = await store.imageFile(card.image!).readAsBytes();
      expect(imageExtension(bytes), 'png');
      await expectLater(
        store.putImage('${'a' * 64}.png', bmp()),
        throwsFormatException,
      );
      expect(store.cards, hasLength(1));
    },
  );

  test('invalid and oversized images never produce cards', () async {
    await expectLater(store.addImage([1, 2, 3]), throwsFormatException);
    await expectLater(
      store.addImage(Uint8List(maxImageBytes + 1)),
      throwsFormatException,
    );
    expect(store.cards, isEmpty);
  });

  test('only explicit source names survive staged and pixel imports', () async {
    final platform = PlatformServices(store);
    addTearDown(platform.dispose);
    await platform.importClipboardImage(bmp());
    expect(store.cards.single.lookupName, isNull);
    for (final source in ['旅.bmp', '', '../dir/secret.bmp']) {
      final file = await File('${directory.path}/stage.tmp')
          .writeAsBytes(bmp());
      await platform.importStaged([
        {
          'path': file.path,
          'name': 'fallback.bmp',
          'sourceName': source,
          'image': true,
        },
      ]);
    }
    expect(
      store.cards.map((c) => c.lookupName),
      unorderedEquals([null, null, null, '旅.bmp']),
    );
  });

  test('approved formats keep original bytes', () async {
    final bytes = [137, 80, 78, 71, 13, 10, 26, 10];
    final card = await store.addImage(bytes);
    expect(await store.imageFile(card.image!).readAsBytes(), bytes);
  });

  test('Windows clipboard imports a copied BMP as an image', () async {
    if (!Platform.isWindows) return;
    final file = File('${directory.path}/copied.bmp');
    await file.writeAsBytes(bmp());
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(native, (call) async {
          calls.add(call.method);
          if (call.method == 'clipboardFiles') return [file.path];
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(native, null),
    );
    final platform = PlatformServices(store);
    await platform.paste();
    expect(calls, ['clipboardFiles']);
    expect(store.cards.single.image, endsWith('.png'));
    expect(store.cards.single.lookupName, 'copied.bmp');
    await platform.dispose();
  });

  test(
    'failed image read releases its delayed clipboard reservation',
    () async {
      final platform = _WindowsPlatform(store);
      addTearDown(platform.dispose);
      final card = await store.addImage(bmp());
      await store.imageFile(card.image!).delete();
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(native, (call) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(native, null));
      await expectLater(
        platform.copy(card),
        throwsA(isA<FileSystemException>()),
      );
      expect(calls, ['beginImage', 'cancelImage']);
    },
  );

  test(
    'Windows clipboard imports all files and copies a named Explorer payload',
    () async {
      if (!Platform.isWindows) return;
      final source = File('${directory.path}/report 例.pdf');
      await source.writeAsBytes([1, 2, 3]);
      final second = File('${directory.path}/blank.zip');
      await second.create();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? copied;
      messenger.setMockMethodCallHandler(native, (call) async {
        if (call.method == 'clipboardFiles') return [source.path, second.path];
        expect(call.method, 'copyFile');
        final args = call.arguments as List;
        expect(args.first, 123);
        copied = args.last as String;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(native, null));
      final platform = _WindowsPlatform(store);
      addTearDown(platform.dispose);
      await platform.paste();
      expect(
        store.cards.map((card) => card.name),
        unorderedEquals(['report 例.pdf', 'blank.zip']),
      );
      final card = store.cards.singleWhere(
        (card) => card.name == 'report 例.pdf',
      );
      await platform.copy(card);
      expect(copied, endsWith('report 例.pdf'));
      expect(await File(copied!).readAsBytes(), [1, 2, 3]);
      await store.delete(card.id);
      expect(await File(copied!).exists(), isFalse);
    },
  );

  test(
    'background sync defaults, automatic enable, and manual override persist',
    () async {
      expect(store.config.backgroundSync, isFalse);
      expect(store.config.backgroundSyncChosen, isFalse);
      store.config.peers.add(
        Peer('https://127.0.0.1:9527', 'a' * 32, pin: 'a' * 64),
      );
      await store.saveConfig();
      expect(store.config.backgroundSync, isTrue);
      expect(store.config.hasActiveSync, isTrue);
      store.config.chooseBackgroundSync(false);
      await store.saveConfig();
      final restored = AppConfig.fromJson(store.config.toJson());
      expect(restored.backgroundSync, isFalse);
      expect(restored.backgroundSyncChosen, isTrue);
      restored.folder = 'content://example/tree/folder';
      restored.autoEnableBackgroundSync();
      expect(restored.backgroundSync, isFalse);
      restored.chooseBackgroundSync(true);
      expect(restored.backgroundSync, isTrue);
    },
  );

  test('folder and migrated peer configuration auto-enable without overriding choice', () {
    final folder = AppConfig(mode: 'syncthing', folder: 'content://folder');
    folder.autoEnableBackgroundSync();
    expect(folder.backgroundSync, isTrue);
    expect(folder.hasActiveSync, isTrue);
    folder.mode = 'lan';
    expect(folder.hasActiveSync, isFalse);
    final json =
        AppConfig(peers: [Peer('127.0.0.1:9527', 'a' * 32, pin: 'a' * 64)])
            .toJson()
          ..remove('backgroundSync')
          ..remove('backgroundSyncChosen');
    final migrated = AppConfig.fromJson(json)..autoEnableBackgroundSync();
    expect(migrated.backgroundSync, isTrue);
    expect(migrated.backgroundSyncChosen, isFalse);
  });
}
