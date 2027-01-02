import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:allium/core/model.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/space.dart';
import 'package:allium/core/sync.dart';
import 'package:allium/platform.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

import 'import_background_test.dart' show bmp;
import 'lan_fixture.dart';

class _Android extends PlatformServices {
  _Android(super.store);
  @override
  bool get isAndroid => true;
}

// A real 24-bit, row-aligned image, not a padded signature.
Uint8List largeBmp({int width = 3072, int height = 2304}) {
  final bytes = Uint8List(54 + width * height * 3)..setAll(0, bmp());
  ByteData.sublistView(bytes)
    ..setUint32(2, bytes.length, Endian.little)
    ..setInt32(18, width, Endian.little)
    ..setInt32(22, height, Endian.little)
    ..setUint32(34, bytes.length - 54, Endian.little);
  for (var i = 54; i < bytes.length; i++) {
    bytes[i] = i & 255;
  }
  return bytes;
}

void main() {
  final overrides = HttpOverrides.current;
  TestWidgetsFlutterBinding.ensureInitialized();
  // Exercise real loopback HTTP, not the widget binding's canned 400.
  HttpOverrides.global = overrides;
  late Directory dir;
  late CardStore sender, receiver;
  late PlatformServices platform;
  late PeerSync send, receive;
  late List<(String, int)> prompts;
  late bool approve;

  setUp(() async {
    await Directory('.tmp').create(recursive: true);
    dir = await Directory('.tmp').createTemp('images-');
    sender = CardStore(Directory('${dir.path}/a'), const Uuid().v4());
    receiver = CardStore(Directory('${dir.path}/b'), const Uuid().v4());
    await sender.open();
    await receiver.open();
    send = PeerSync(sender);
    receive = PeerSync(receiver);
    await receive.start(address: InternetAddress.loopbackIPv4, port: 0);
    sender.config.peers.add(
      Peer(
        '127.0.0.1:${receive.port}',
        receiver.grant,
        pin: receiver.identity.pin,
      ),
    );
    prompts = [];
    approve = false;
    platform = PlatformServices(sender)
      ..confirmLarge = (name, size) async {
        prompts.add((name, size));
        return approve;
      };
  });
  tearDown(() async {
    await platform.dispose();
    await send.close();
    await receive.close();
    await sender.close();
    await receiver.close();
    await dir.delete(recursive: true);
  });

  test(
    'raw clipboard uses actual bytes below, at and above the file threshold',
    () async {
      for (final length in [maxFileBytes - 1, maxFileBytes, maxFileBytes + 1]) {
        final bytes = Uint8List(length)..setAll(0, bmp());
        await platform.importClipboardImage(bytes);
      }
      expect(prompts, [('Clipboard image.bmp', maxFileBytes + 1)]);
      expect(sender.cards, hasLength(2));
      expect(sender.cards.every((c) => c.kind == 'image'), isTrue);
      sender.config.mode = 'folder';
      await expectLater(
        platform.importClipboardImage(largeBmp()),
        throwsFormatException,
      );
      expect(prompts, hasLength(1));
    },
  );

  test('a sub-threshold BMP expanding to a large PNG also asks once', () async {
    final bytes = largeBmp(width: 2560, height: 2730);
    expect(bytes.length, lessThan(maxFileBytes));
    var state = 17;
    for (var i = 54; i < bytes.length; i++) {
      state = (1664525 * state + 1013904223) & 0xffffffff;
      bytes[i] = state >> 24;
    }
    await platform.importClipboardImage(bytes);
    expect(prompts.single.$1, 'Clipboard image.png');
    expect(prompts.single.$2, greaterThan(maxFileBytes));
    expect(sender.cards, isEmpty);
  });

  test(
    'Android image Send opens one pass; cancel and import failure are safe',
    () async {
      final bytes = largeBmp();
      final started = <SendScope>[];
      final finished = <CardRecord?>[];
      final mobile = _Android(sender)
        ..confirmLarge = platform.confirmLarge
        ..beginSend = () async {
          final scope = SendScope(sender.config.peers);
          started.add(scope);
          return scope;
        }
        ..finishSend = (scope, card) {
          expect(scope, same(started.last));
          finished.add(card);
        };
      addTearDown(mobile.dispose);
      await mobile.importClipboardImage(bytes);
      expect(started, isEmpty);
      approve = true;
      await mobile.importClipboardImage(bytes);
      expect(started, hasLength(1));
      expect(finished.single?.id, sender.cards.single.id);
      sender.space.available = (_) async => 0;
      await expectLater(
        mobile.importClipboardImage(bytes),
        throwsA(isA<LowSpace>()),
      );
      expect(started, hasLength(2));
      expect(finished, hasLength(2));
      expect(finished.last, isNull);
      expect(prompts, hasLength(3));
    },
  );

  test(
    'Windows paste cancel sends nothing; confirm sends one verified image',
    () async {
      final image = largeBmp();
      final path = File('${dir.path}/paste.bmp');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const pasteboard = MethodChannel('pasteboard');
      messenger.setMockMethodCallHandler(native, (_) async => <String>[]);
      messenger.setMockMethodCallHandler(pasteboard, (call) async {
        expect(call.method, 'image');
        if (!Platform.isWindows) return image;
        await path.writeAsBytes(image);
        return path.path;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(pasteboard, null);
        messenger.setMockMethodCallHandler(native, null);
      });
      await platform.paste();
      await send.sync();
      expect(prompts, [('Clipboard image.bmp', image.length)]);
      expect(sender.records, isEmpty);
      expect(receiver.records, isEmpty);
      expect(
        await Directory('${sender.directory.path}/files').list().length,
        0,
      );
      approve = true;
      await platform.paste();
      expect(prompts, hasLength(2));
      final card = sender.cards.single;
      expect(card.kind, 'image');
      expect(identical(sender.cards.single, card), isTrue);
      expect(card.size, image.length);
      expect(card.toJson()['kind'], 'file');
      expect(CardRecord.fromJson(card.toJson()).canonical, card.canonical);
      await send.sync();
      final timer = Stopwatch()..start();
      while (receiver.cards.isEmpty ||
          receiver.pending(receiver.cards.single)) {
        if (timer.elapsed.inSeconds > 25) {
          fail('Transfer failed: ${send.errors}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await send.sync();
      final received = receiver.cards.single;
      expect(received.id, card.id);
      expect(received.lookupName, isNull);
      expect(received.kind, 'image');
      final file = receiver.attachmentFile(received.file!);
      expect(await sha256.bind(file.openRead()).single, sha256.convert(image));
      final codec = await ui.instantiateImageCodec(await file.readAsBytes());
      final frame = (await codec.getNextFrame()).image;
      expect((frame.width, frame.height), (3072, 2304));
      frame.dispose();
      codec.dispose();
    },
  );

  test(
    'image paths, MIME-only shares and unsupported formats share file policy',
    () async {
      final file = File('${dir.path}/stage.tmp');
      final bytes = largeBmp();
      await file.writeAsBytes(bytes);
      for (final ext in [
        'PNG',
        'jpg',
        'jpeg',
        'gif',
        'webp',
        'bmp',
        'heic',
        'heif',
        'avif',
        'tif',
        'tiff',
        'ico',
      ]) {
        await platform.importFile(file, 'photo.$ext');
        expect(prompts.last, ('photo.$ext', bytes.length));
      }
      expect(sender.cards, isEmpty);
      final entry = {
        'path': file.path,
        'name': 'photo',
        'image': true,
        'size': 1,
      };
      await platform.importStaged([entry]);
      expect(await file.exists(), isFalse);
      expect(prompts.last, ('photo', bytes.length));
      expect(sender.cards, isEmpty);
      approve = true;
      await file.writeAsBytes(bytes);
      await platform.importStaged([entry]);
      expect(await file.exists(), isFalse);
      expect(sender.cards.single.kind, 'image');
      expect(sender.cards.single.lookupName, 'photo');
      expect(
        CardRecord.fromJson(sender.cards.single.toJson()).lookupName,
        'photo',
      );
      final bad = await file.open(mode: FileMode.write);
      await bad.truncate(maxFileBytes + 1);
      await bad.close();
      await platform.importFile(file, 'bad.heic');
      expect(sender.cards.first.kind, 'file');
      expect(sender.cards.first.name, 'bad.heic');
    },
  );
}
