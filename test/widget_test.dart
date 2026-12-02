import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:allium/controller.dart';
import 'package:allium/core/sync.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/pairing.dart';
import 'package:allium/core/model.dart';
import 'package:allium/platform.dart';
import 'package:allium/ui/app.dart';
import 'package:allium/ui/settings.dart';
import 'package:allium/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  late Directory directory;
  late CardStore store;
  late AppController app;
  setUp(() async {
    await Directory('.tmp').create(recursive: true);
    directory = await Directory('.tmp').createTemp('widget-');
    store = CardStore(directory, const Uuid().v4());
    await store.open();
  });
  tearDown(() async {
    await app.close();
    await directory.delete(recursive: true);
  });

  testWidgets(
    'search swaps icons, submits quick note, filters and clears without extra copy',
    (tester) async {
      app = AppController(store, PlatformServices(store));
      await tester.pumpWidget(AlliumApp(controller: app));
      expect(find.text('Allium'), findsOneWidget);
      expect(find.byTooltip('Paste'), findsOneWidget);
      expect(find.byTooltip('Attach'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'a quick note');
      await tester.pump();
      expect(find.byTooltip('Paste'), findsNothing);
      expect(find.byTooltip('Create card'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Create card'));
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pumpAndSettle();
      expect(store.cards.single.text, 'a quick note');
      expect(find.byTooltip('Paste'), findsOneWidget);
      // The controller is not started here to avoid invoking native platform plugins.
      await tester.enterText(find.byType(TextField), 'not a match');
      await tester.pump();
      expect(find.byTooltip('Copy'), findsNothing);
      await tester.tap(find.byTooltip('Clear'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Copy'), findsOneWidget);
      await tester.tap(find.byTooltip('Settings'));
      // The Windows drag area waits out double-tap recognition before a single tap.
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('Peers'), findsOneWidget);
      expect(find.text('Notifications'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('repeat launch feedback is an informational snackbar', (
    tester,
  ) async {
    app = AppController(store, PlatformServices(store));
    await tester.pumpWidget(AlliumApp(controller: app));
    app.platform.events.add('alreadyRunning');
    await tester.pump();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('Allium is already running'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (width, platform) in [
    (320.0, TargetPlatform.windows),
    (420.0, TargetPlatform.windows),
    (320.0, TargetPlatform.android),
    (420.0, TargetPlatform.android),
  ]) {
    testWidgets('search is centered at width $width on $platform', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 640);
      addTearDown(tester.view.reset);
      app = AppController(store, PlatformServices(store));
      await tester.pumpWidget(AlliumApp(controller: app));
      await tester.pumpAndSettle();
      final iconY = tester.getCenter(find.byIcon(Icons.search)).dy;
      final fieldY = tester.getCenter(find.byType(TextField)).dy;
      final pasteY = tester.getCenter(find.byTooltip('Paste')).dy;
      expect(fieldY, closeTo(iconY, .1));
      expect(fieldY, closeTo(pasteY, .1));
      await tester.enterText(find.byType(TextField), 'First\nSecond\nThird');
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byType(TextField)).dy,
        closeTo(tester.getCenter(find.byTooltip('Create card')).dy, .1),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('settings stay stable across modes and inline QR fits narrowly', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    app = AppController(store, PlatformServices(store));
    app.pairing.self = DeviceInfo(store.deviceId, 'Desktop', [
      '192.168.1.24',
      '100.84.12.5',
    ], 9527);
    Widget settings() => MaterialApp(
      theme: alliumTheme(),
      home: Scaffold(body: SettingsPage(controller: app)),
    );
    await tester.pumpWidget(settings());
    await tester.pumpAndSettle();
    final notifications = tester.getTopLeft(find.text('Notifications'));
    expect(notifications.dy, lessThan(tester.getTopLeft(find.text('Sync')).dy));
    store.config.mode = 'syncthing';
    store.config.folder = 'C:/${'long-folder-name/' * 12}';
    await tester.pumpWidget(settings());
    await tester.pumpAndSettle();
    expect(find.text('Folder'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Notifications')), notifications);
    expect(tester.takeException(), isNull);
    store.config.mode = 'lan';
    await tester.pumpWidget(settings());
    await tester.pumpAndSettle();
    expect(find.text('Port'), findsNothing);
    expect(find.text('Key'), findsNothing);
    expect(find.byTooltip('Add peer'), findsNothing);
    expect(find.text('192.168.1.24 · 100.84.12.5'), findsOneWidget);
    await tester.tap(find.byTooltip('Show QR'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Notifications')), notifications);
    expect(find.byTooltip('Hide QR'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Show QR'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'nearby and paired names and candidate IPs wrap without overflow',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);
      app = AppController(store, PlatformServices(store));
      app.pairing.running = true;
      app.pairing.discovering = true;
      final phone = DeviceInfo(
        const Uuid().v4(),
        'A very long nearby phone name that wraps',
        ['192.168.100.123', '100.100.100.100'],
        9527,
      );
      app.pairing.acceptAnnouncement({
        'allium': 1,
        'type': 'hello',
        'device': phone.toJson(),
      });
      store.config.peers.add(
        Peer(
          '192.168.100.124:9527',
          'x' * 32,
          name: 'A very long paired desktop name that wraps',
          addresses: ['http://100.100.100.101:9527'],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: alliumTheme(),
          home: Scaffold(body: SettingsPage(controller: app)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(phone.name), findsOneWidget);
      expect(find.text(phone.displayAddresses), findsOneWidget);
      await tester.ensureVisible(
        find.byTooltip('Remove A very long paired desktop name that wraps'),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'incoming pairing shows code and Allow on main screen without Settings',
    (tester) async {
      app = AppController(store, PlatformServices(store));
      app.pairing.running = true;
      app.pairing.self = DeviceInfo(store.deviceId, 'Desktop', [
        '127.0.0.1',
      ], 9527);
      final peer = DeviceInfo(const Uuid().v4(), 'Phone', ['127.0.0.1'], 12345);
      final server = PeerSync(store)..pairingHandler = app.pairing.handle;
      await tester.pumpWidget(AlliumApp(controller: app));
      await tester.runAsync(() async {
        await server.start(address: InternetAddress.loopbackIPv4, port: 0);
        final client = HttpOverrides.runWithHttpOverrides(
          () => HttpClient(),
          _RealHttpOverrides(),
        );
        try {
          final request = await client.postUrl(
            Uri.parse('http://127.0.0.1:${server.port}/v1/pair/request'),
          );
          request.write(
            jsonEncode({'device': peer.toJson(), 'token': 'x' * 32}),
          );
          final response = await request.close();
          await response.drain<void>();
          expect(response.statusCode, 200);
        } finally {
          client.close(force: true);
          await server.close();
        }
      });
      await tester.pumpAndSettle();
      expect(app.pairing.discovering, isFalse);
      expect(find.text('Peers'), findsNothing);
      expect(find.text('Pair with Phone'), findsOneWidget);
      expect(
        find.text(app.pairing.pending!.code(store.deviceId)),
        findsOneWidget,
      );
      await tester.tap(find.text('Allow'));
      await tester.pump();
      expect(app.pairing.pending!.allowed, isTrue);
      expect(store.config.peers, isEmpty);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Pair with Phone'), findsOneWidget);
      expect(find.text('Allow'), findsOneWidget);
      await tester.tap(find.text('Reject'));
      await tester.pump();
      expect(app.pairing.pending, isNull);
      expect(find.text('Pair with Phone'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('text and image cards and preview fit a narrow screen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await store.addText('Long text ${'unbroken' * 30}\nhttps://example.com');
      final image = await createTestImage(width: 20, height: 20);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final card = await store.addImage(data!.buffer.asUint8List());
      // Avoid the Windows file decoder's memory-mapped fixture lock.
      imageCache.putIfAbsent(
        FileImage(store.imageFile(card.image!)),
        () =>
            OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image))),
      );
    });
    app = AppController(store, PlatformServices(store));
    await tester.pumpWidget(AlliumApp(controller: app));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(Image));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
    await tester.pumpWidget(const SizedBox());
    imageCache.clear();
    imageCache.clearLiveImages();
    await tester.pump();
  });

  testWidgets(
    'inline editor keeps card width and height and does not renew timestamp',
    (tester) async {
      final card = (await tester.runAsync(
        () => store.addText('Two lines\nSame dimensions'),
      ))!;
      app = AppController(store, PlatformServices(store));
      await tester.pumpWidget(AlliumApp(controller: app));
      await tester.pumpAndSettle();
      final content = find.text('Two lines\nSame dimensions');
      final before = tester.getSize(content);
      final footerBefore = tester.getTopLeft(find.byTooltip('Copy'));
      await tester.tap(content);
      await tester.pumpAndSettle();
      final editor = find.byType(TextField).last;
      expect(tester.getSize(editor).width, before.width);
      expect(tester.getTopLeft(find.byTooltip('Copy')), footerBefore);
      await tester.enterText(editor, 'changed');
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Settings'));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pumpAndSettle();
      expect(find.text('Peers'), findsOneWidget);
      expect(store.cards.single.timestamp, card.timestamp);
      expect(store.cards.single.text, 'changed');
      await tester.pumpWidget(const SizedBox());
    },
  );
}
