import 'dart:async';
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
import 'package:allium/ui/card.dart' show inboxPreview;
import 'package:allium/ui/settings.dart';
import 'package:allium/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'lan_fixture.dart';

class _ControlledCopy extends PlatformServices {
  _ControlledCopy(super.store);
  final requests = <Completer<void>>[];

  @override
  Future<void> copy(CardRecord card) {
    final request = Completer<void>();
    requests.add(request);
    return request.future;
  }
}

class _RealHttpOverrides extends HttpOverrides {}

class _AndroidSettings extends PlatformServices {
  _AndroidSettings(super.store);

  @override
  bool get isAndroid => true;
  @override
  bool get isWindows => false;
  @override
  bool get isMac => false;
  @override
  Future<Map<String, bool>> systemState() async => {'notifications': true};
}

class _StatusController extends AppController {
  _StatusController(super.store, super.platform);
  PeerConnectionStatus status = const PeerConnectionStatus();
  @override
  PeerConnectionStatus peerStatus(Peer peer) => status;
}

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

  testWidgets('only the latest successful copy briefly shows a check', (
    tester,
  ) async {
    final platform = _ControlledCopy(store);
    app = AppController(store, platform);
    await tester.runAsync(() async {
      await store.addText('First');
      await store.addText('Second');
    });
    await tester.pumpWidget(AlliumApp(controller: app));
    final original = tester.getRect(find.byTooltip('Copy').first);
    await tester.tap(find.byTooltip('Copy').first);
    await tester.pump();
    expect(tester.getRect(find.byTooltip('Copying')), original);
    expect(find.byTooltip('Copied'), findsNothing);
    await tester.tap(find.byTooltip('Copy'));
    await tester.pump();
    platform.requests.first.complete();
    await tester.pump(const Duration(seconds: 2));
    expect(find.byTooltip('Copying'), findsOneWidget);
    expect(find.byTooltip('Copied'), findsNothing);
    platform.requests.last.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('Copied'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1600));
    expect(find.byTooltip('Copy'), findsNWidgets(2));
    await tester.tap(find.byTooltip('Copy').first);
    await tester.pump();
    platform.requests.last.completeError(PlatformException(code: 'clipboard'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Copy'), findsNWidgets(2));
    expect(find.byTooltip('Copied'), findsNothing);
    expect(find.text('Clipboard unavailable'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'search swaps icons, submits quick note, filters and clears without extra copy',
    (tester) async {
      app = AppController(store, PlatformServices(store));
      await tester.pumpWidget(AlliumApp(controller: app));
      if (app.platform.isApple) {
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(native, (call) async {
          if (call.method == 'systemState') {
            return {'notifications': true, 'denied': false};
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(native, null));
      }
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
      expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final mode in ['lan', 'syncthing']) {
    testWidgets('Android Settings opens the privacy policy in $mode mode', (
      tester,
    ) async {
      store.config.mode = mode;
      app = AppController(store, _AndroidSettings(store));
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        (call) async {
          calls.add(call);
          if (calls.length == 1) return true;
          if (mode == 'lan') return false;
          throw PlatformException(code: 'no_browser');
        },
      );
      await tester.binding.setSurfaceSize(const Size(320, 540));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(AlliumApp(controller: app));
      await tester.tap(find.byTooltip('Settings'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      final link = find.text('Privacy policy');
      // On a short screen the Settings list may not have built the last row yet.
      await tester.scrollUntilVisible(
        link,
        180,
        scrollable: find
            .descendant(
              of: find.byType(SettingsPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(calls.single.method, 'launch');
      expect(
        calls.single.arguments['url'],
        'https://github.com/nekoium/Allium/blob/main/PRIVACY.md',
      );
      expect(calls.single.arguments['useWebView'], isFalse);
      expect(find.text('Cannot open link'), findsNothing);
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(find.text('Cannot open link'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('system back closes Settings before leaving the inbox', (
    tester,
  ) async {
    app = AppController(store, PlatformServices(store));
    final platformCalls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      platformCalls.add(call.method);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tester.pumpWidget(AlliumApp(controller: app));
    await tester.tap(find.byTooltip('Settings'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsNothing);
    expect(find.byTooltip('Attach'), findsOneWidget);
    expect(platformCalls, isNot(contains('SystemNavigator.pop')));

    await tester.binding.handlePopRoute();
    expect(platformCalls, contains('SystemNavigator.pop'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Windows keyboard traversal enters the composer editor directly',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      app = AppController(store, PlatformServices(store));
      await tester.pumpWidget(AlliumApp(controller: app));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.focusNode!.hasPrimaryFocus, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Windows composer Enter submits after typing', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    app = AppController(store, PlatformServices(store));
    await tester.pumpWidget(AlliumApp(controller: app));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    tester.testTextInput.enterText('keyboard note');
    await tester.pump();
    // Rebuilds while editing must not introduce a separate focus stop.
    final controller = tester
        .widget<TextField>(find.byType(TextField))
        .controller!;
    expect(
      tester
          .widget<TextField>(find.byType(TextField))
          .focusNode!
          .hasPrimaryFocus,
      isTrue,
    );
    await tester.runAsync(() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await tester.pumpAndSettle();
    expect(store.cards.map((card) => card.text), ['keyboard note']);
    expect(controller.text, '');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Windows composer deletes and moves the caret after typing', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    app = AppController(store, PlatformServices(store));
    await tester.pumpWidget(AlliumApp(controller: app));
    final field = find.byType(TextField);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    tester.testTextInput.enterText('abcd');
    await tester.pump();
    final controller = tester.widget<TextField>(field).controller!;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(controller.selection.baseOffset, 3);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(controller.text, 'abd');
    expect(controller.selection.baseOffset, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(controller.text, 'ab');
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(controller.selection.baseOffset, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.selection.baseOffset, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(controller.selection.baseOffset, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Windows Shift+Enter is left to multiline text input', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    app = AppController(store, PlatformServices(store));
    await tester.pumpWidget(AlliumApp(controller: app));
    await tester.enterText(find.byType(TextField), 'first');
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.keyboardType, TextInputType.multiline);
    expect(field.textInputAction, TextInputAction.newline);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    final handled = await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(handled, isFalse);
    // The Windows text-input plugin, not a raw key event, supplies the newline.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'first\n',
        selection: TextSelection.collapsed(offset: 6),
      ),
    );
    await tester.pump();
    expect(field.controller!.text, 'first\n');
    expect(field.focusNode!.hasPrimaryFocus, isTrue);
    expect(store.cards, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Windows Enter does not submit an active IME composition', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    app = AppController(store, PlatformServices(store));
    await tester.pumpWidget(AlliumApp(controller: app));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '拼音',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(store.cards, isEmpty);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '拼音',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Windows composer pointer selection and vertical navigation survive typing',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      app = AppController(store, PlatformServices(store));
      await tester.pumpWidget(AlliumApp(controller: app));
      await tester.enterText(find.byType(TextField), 'abcd\nabcd');
      await tester.pump();
      final controller = tester
          .widget<TextField>(find.byType(TextField))
          .controller!;
      final editable = tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable;
      Offset caret(int offset) => editable.localToGlobal(
        editable.getLocalRectForCaret(TextPosition(offset: offset)).center,
      );
      await tester.tapAt(caret(1), kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(controller.selection.baseOffset, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(controller.selection.baseOffset, 6);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(controller.selection.baseOffset, 1);
      await tester.pump(const Duration(milliseconds: 500));
      final gesture = await tester.startGesture(
        caret(1),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveTo(caret(3));
      await gesture.up();
      await tester.pump();
      expect(controller.selection.start, 1);
      expect(controller.selection.end, 3);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      expect(controller.text, 'ad\nabcd');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('repeat launch silently opens without feedback', (tester) async {
    app = AppController(store, PlatformServices(store));
    await tester.pumpWidget(AlliumApp(controller: app));
    app.platform.events.add('open');
    await tester.pump();
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('Background sync'), findsNothing);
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
    app.pairing.self = DeviceInfo(
      store.deviceId,
      'Desktop',
      ['192.168.1.24', '100.84.12.5'],
      9527,
      pin: store.identity.pin,
    );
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
        pin: 'a' * 64,
      );
      app.pairing.acceptAnnouncement({
        'allium': 2,
        'type': 'hello',
        'device': phone.toJson(),
      });
      store.config.peers.add(
        Peer(
          '192.168.100.124:9527',
          'x' * 32,
          pin: 'a' * 64,
          name: 'A very long paired desktop name that wraps',
          addresses: ['https://100.100.100.101:9527'],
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

  testWidgets('paired status stays compact and ordered on narrow screens', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.reset);
    final controller = _StatusController(store, PlatformServices(store));
    app = controller;
    store.config.peers.add(
      Peer(
        '100.84.12.5:9527',
        'k' * 32,
        pin: 'a' * 64,
        name: 'Phone with a long paired device name',
        addresses: ['https://172.20.0.1:9527', 'https://192.168.100.123:9527'],
      ),
    );
    for (final state in PeerConnectionState.values) {
      controller.status = PeerConnectionStatus(
        state: state,
        address: 'https://192.168.100.123:9527',
        lastSynced: DateTime(2026, 1, 1, 14, 5),
        reason: state == PeerConnectionState.offline ? 'Unreachable' : null,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: alliumTheme(),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
            child: Scaffold(
              body: SettingsPage(key: ValueKey(state), controller: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(PeerStatusIndicator));
      await tester.pumpAndSettle();
      expect(find.textContaining('192.168.100.123'), findsNothing);
      await tester.tap(find.text('Phone with a long paired device name'));
      await tester.pumpAndSettle();
      expect(
        find.text('192.168.100.123:9527 · Last sync 14:05'),
        findsOneWidget,
      );
      final label = switch (state) {
        PeerConnectionState.waiting => 'Waiting',
        PeerConnectionState.syncing => 'Syncing',
        PeerConnectionState.synced => 'Synced',
        PeerConnectionState.offline => 'Offline',
      };
      expect(
        find.descendant(
          of: find.byType(PeerStatusIndicator),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'incoming pairing shows code and Allow on main screen without Settings',
    (tester) async {
      app = AppController(store, PlatformServices(store));
      app.pairing.running = true;
      app.pairing.self = DeviceInfo(
        store.deviceId,
        'Desktop',
        ['127.0.0.1'],
        9527,
        pin: store.identity.pin,
      );
      final peer = DeviceInfo(
        const Uuid().v4(),
        'Phone',
        ['127.0.0.1'],
        12345,
        pin: 'a' * 64,
      );
      final server = PeerSync(store)..pairingHandler = app.pairing.handle;
      await tester.pumpWidget(AlliumApp(controller: app));
      await tester.runAsync(() async {
        await server.start(address: InternetAddress.loopbackIPv4, port: 0);
        final client = HttpOverrides.runWithHttpOverrides(
          () => store.client,
          _RealHttpOverrides(),
        );
        try {
          final request = await client.postUrl(
            Uri.parse('https://127.0.0.1:${server.port}/v2/pair/request'),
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
      expect(
        find.text('Waiting for the other device to confirm'),
        findsOneWidget,
      );
      expect(find.text('Compare codes on both devices'), findsNothing);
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
      final source = FileImage(store.imageFile(card.image!));
      for (final provider in <ImageProvider>[source, inboxPreview(source)]) {
        imageCache.putIfAbsent(
          await provider.obtainKey(ImageConfiguration.empty),
          () => OneFrameImageStreamCompleter(
            Future.value(ImageInfo(image: image.clone())),
          ),
        );
      }
      image.dispose();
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
