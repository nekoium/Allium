import 'dart:io';

import 'package:allium/controller.dart';
import 'package:allium/core/model.dart';
import 'package:allium/core/store.dart';
import 'package:allium/platform.dart';
import 'package:allium/ui/app.dart';
import 'package:allium/ui/card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

class _AndroidServices extends PlatformServices {
  _AndroidServices(super.store);
  @override
  bool get isAndroid => true;
  @override
  bool get isWindows => false;
}

void main() {
  late Directory directory;
  late CardStore store;
  AppController? app;
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  setUp(() async {
    await Directory('.tmp').create(recursive: true);
    directory = await Directory('.tmp').createTemp('features-');
    store = CardStore(directory, const Uuid().v4());
    await store.open();
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(native, null);
    final controller = app;
    app = null;
    if (controller != null) {
      await controller.close();
    } else {
      await store.close();
    }
    await directory.delete(recursive: true);
  });

  testWidgets(
    'large confirmation shows exact size and pending files cannot be used',
    (tester) async {
      final pending = CardRecord(
        id: const Uuid().v4(),
        kind: 'file',
        timestamp: store.clock(),
        revision: 1,
        writer: store.deviceId,
        file: '${'a' * 64}.bin',
        name: 'pending.zip',
        size: maxFileBytes + 1,
      );
      await tester.runAsync(() => store.merge([pending]));
      app = AppController(store, _AndroidServices(store));
      await tester.pumpWidget(AlliumApp(controller: app!));
      expect(find.byTooltip('Download'), findsNothing);
      expect(find.byTooltip('Share'), findsNothing);
      expect(find.text('Cancel'), findsOneWidget);
      final result = app!.platform.confirmLarge!(
        'archive.zip',
        maxFileBytes + 1,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('archive.zip'), findsOneWidget);
      expect(find.textContaining('20971521 bytes'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel').last);
      await tester.pumpAndSettle();
      expect(await result, isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('long notes collapse by rendered lines and can be toggled', (
    tester,
  ) async {
    final long = List.filled(9, 'A line of content').join('\n');
    await tester.runAsync(() async {
      await store.addText('Short note');
      await store.addText(long);
    });
    app = AppController(store, PlatformServices(store));
    await tester.pumpWidget(AlliumApp(controller: app!));
    final body = find.text(long);
    expect(tester.widget<Text>(body).maxLines, 6);
    expect(find.text('Show more'), findsOneWidget);
    await tester.tap(find.text('Show more'));
    await tester.pump();
    expect(tester.widget<Text>(body).maxLines, isNull);
    await tester.tap(find.text('Show less'));
    await tester.pump();
    expect(tester.widget<Text>(body).maxLines, 6);
    if (Platform.isWindows) expect(find.byTooltip('Share'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('collapse uses the inherited typography on screen', (
    tester,
  ) async {
    final text = List.filled(6, 'Ten letters').join('\n');
    final card = (await tester.runAsync(() => store.addText(text)))!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 260,
              child: DefaultTextStyle.merge(
                style: const TextStyle(letterSpacing: 20),
                child: InboxCard(
                  card: card,
                  store: store,
                  index: 0,
                  onDelete: () {},
                  onEdit: (_) async {},
                  onError: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Show more'), findsOneWidget);
    final preview = tester.getSize(find.text(text));
    await tester.tap(find.text('Show more'));
    await tester.pump();
    expect(find.text('Show less'), findsOneWidget);
    expect(tester.getSize(find.text(text)).height, greaterThan(preview.height));
  });

  testWidgets(
    'Android file card shares with its filename and reports actual saved location',
    (tester) async {
      final card = await tester.runAsync(() async {
        final source = File('${directory.path}/example.pdf')
          ..writeAsStringSync('PDF');
        return store.addAttachment(source);
      });
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(native, (call) async {
        calls.add(call);
        if (call.method == 'download') return 'Download/example (1).pdf';
        return null;
      });
      app = AppController(store, _AndroidServices(store));
      await tester.pumpWidget(AlliumApp(controller: app!));
      expect(find.text('example.pdf'), findsOneWidget);
      expect(find.byTooltip('Copy'), findsNothing);
      await tester.tap(find.byTooltip('Share'));
      await tester.pump();
      expect(calls.single.method, 'share');
      expect(calls.single.arguments, {
        'name': 'example.pdf',
        'path': store.attachmentFile(card!.file!).absolute.path,
      });
      await tester.tap(find.byTooltip('Download'));
      await tester.pumpAndSettle();
      expect(calls.last.method, 'download');
      expect(find.text('Saved to Download/example (1).pdf'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('Android share dispatches plain text and original image', () async {
    final platform = _AndroidServices(store);
    addTearDown(platform.dispose);
    final text = await store.addText('send this');
    final image = await store.addImage([137, 80, 78, 71, 13, 10, 26, 10]);
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(native, (call) async {
      calls.add(call);
      return null;
    });
    await platform.share(text);
    await platform.share(image);
    expect(calls.map((call) => call.method), ['share', 'share']);
    expect(calls.first.arguments, {'text': 'send this'});
    expect(calls.last.arguments, {
      'path': store.imageFile(image.image!).absolute.path,
      'name': 'Allium-${image.id}.png',
    });
  });

  test(
    'Windows startup stays hidden and native hotkey toggles the window',
    () async {
      if (!Platform.isWindows) return;
      const window = MethodChannel('window_manager');
      const tray = MethodChannel('tray_manager');
      const screen = MethodChannel('dev.leanflutter.plugins/screen_retriever');
      final nativeCalls = <String>[];
      final windowCalls = <String>[];
      var visible = false;
      messenger.setMockMethodCallHandler(native, (call) async {
        nativeCalls.add(call.method);
        return null;
      });
      messenger.setMockMethodCallHandler(window, (call) async {
        windowCalls.add(call.method);
        return switch (call.method) {
          'isVisible' => visible,
          'isMinimized' || 'isMaximized' || 'isFullScreen' => false,
          'getBounds' => {'x': 0.0, 'y': 0.0, 'width': 380.0, 'height': 548.0},
          'show' => visible = true,
          'hide' => visible = false,
          _ => null,
        };
      });
      messenger.setMockMethodCallHandler(tray, (_) async => null);
      const display = {
        'id': '1',
        'size': {'width': 1280.0, 'height': 720.0},
        'visiblePosition': {'dx': 0.0, 'dy': 0.0},
      };
      messenger.setMockMethodCallHandler(
        screen,
        (call) async => switch (call.method) {
          'getAllDisplays' => {
            'displays': [display],
          },
          'getCursorScreenPoint' => {'dx': 0.0, 'dy': 0.0},
          _ => display,
        },
      );
      final platform = PlatformServices(store, startHidden: true);
      addTearDown(() async {
        await platform.dispose();
        for (final channel in [window, tray, screen]) {
          messenger.setMockMethodCallHandler(channel, null);
        }
      });
      await platform.initialize();
      expect(nativeCalls, contains('registerHotkey'));
      expect(windowCalls, isNot(contains('show')));
      Future<void> dispatch(String method) async {
        const codec = StandardMethodCodec();
        await messenger.handlePlatformMessage(
          native.name,
          codec.encodeMethodCall(MethodCall(method)),
          null,
        );
      }

      await dispatch('showWindow');
      expect(visible, isTrue);
      expect(windowCalls, contains('focus'));
      await dispatch('toggleWindow');
      expect(visible, isFalse);
      await dispatch('toggleWindow');
      expect(visible, isTrue);
    },
  );

  testWidgets('Windows startup switch reads and writes the native preference', (
    tester,
  ) async {
    if (!Platform.isWindows) return;
    final calls = <String>[];
    var enabled = false;
    messenger.setMockMethodCallHandler(native, (call) async {
      calls.add(call.method);
      if (call.method == 'getStartup') {
        return {'enabled': enabled, 'blocked': false};
      }
      if (call.method == 'setStartup') enabled = call.arguments as bool;
      return null;
    });
    app = AppController(store, PlatformServices(store));
    await tester.pumpWidget(AlliumApp(controller: app!));
    await tester.tap(find.byTooltip('Settings'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    final toggle = find.descendant(
      of: find.byTooltip('Launch at startup'),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isTrue);
    expect(calls, ['getStartup', 'setStartup', 'getStartup']);
    await tester.pumpWidget(const SizedBox());
  });
}
