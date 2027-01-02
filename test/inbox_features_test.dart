import 'dart:io';

import 'package:allium/controller.dart';
import 'package:allium/core/model.dart';
import 'package:allium/core/store.dart';
import 'package:allium/platform.dart';
import 'package:allium/ui/app.dart';
import 'package:allium/ui/card.dart';
import 'package:allium/ui/files.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

class _SendServices extends _AndroidServices {
  _SendServices(super.store);
  int starts = 0;
  bool denied = true;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> startSending() async {
    starts++;
    if (denied) return false;
    throw PlatformException(code: 'restricted');
  }
}

class _AndroidServices extends PlatformServices {
  _AndroidServices(super.store);
  @override
  bool get isAndroid => true;
  @override
  bool get isMac => false;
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
    'large confirmation uses one unit and pending files cannot be used',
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
      expect(find.text('20 MiB'), findsOneWidget);
      expect(find.textContaining('bytes'), findsNothing);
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
    expect(find.byKey(const ValueKey('note-fade')), findsOneWidget);
    await tester.tap(find.byTooltip('Show more'));
    await tester.pump();
    expect(tester.widget<Text>(body).maxLines, isNull);
    expect(find.byKey(const ValueKey('note-fade')), findsNothing);
    await tester.tap(find.byTooltip('Show less'));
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
    expect(find.byTooltip('Show more'), findsOneWidget);
    final preview = tester.getSize(find.text(text));
    await tester.tap(find.byTooltip('Show more'));
    await tester.pump();
    expect(find.byTooltip('Show less'), findsOneWidget);
    expect(tester.getSize(find.text(text)).height, greaterThan(preview.height));
  });

  testWidgets('Android shares with its filename and opens the saved URI', (
    tester,
  ) async {
    final card = await tester.runAsync(() async {
      final source = File('${directory.path}/example.pdf')
        ..writeAsStringSync('PDF');
      return store.addAttachment(source);
    });
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(native, (call) async {
      calls.add(call);
      if (call.method == 'download') return 'content://media/downloads/42';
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
    expect(find.text('Saved to Downloads'), findsOneWidget);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'openDownload');
    expect(calls.last.arguments, 'content://media/downloads/42');
    await tester.pumpWidget(const SizedBox());
  });

  test('single unit progress and safe error messages', () {
    expect(fileSize(3221225472, 2021654528), '1.88 / 3 GiB');
    expect(fileSize(20 * 1024 * 1024), '20 MiB');
    expect(
      userMessage(const FileSystemException('private', '/private/item')),
      'Cannot access file',
    );
    expect(
      userMessage(PlatformException(code: 'open', message: 'private')),
      'Cannot open download',
    );
    expect(
      userMessage(StateError('/private/item')),
      isNot(contains('private')),
    );
  });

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
      messenger.setMockMethodCallHandler(native, (call) async {
        nativeCalls.add(call.method);
        return null;
      });
      messenger.setMockMethodCallHandler(window, (call) async {
        windowCalls.add(call.method);
        return switch (call.method) {
          'isMinimized' || 'isMaximized' || 'isFullScreen' => false,
          'getBounds' => {'x': 0.0, 'y': 0.0, 'width': 380.0, 'height': 548.0},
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
      expect(windowCalls, isNot(contains('waitUntilReadyToShow')));
      Future<void> dispatch(String method) async {
        const codec = StandardMethodCodec();
        await messenger.handlePlatformMessage(
          native.name,
          codec.encodeMethodCall(MethodCall(method)),
          null,
        );
      }

      expect(nativeCalls, isNot(contains('showFloatingWindow')));
      nativeCalls.clear();
      await dispatch('showWindow');
      platform.onWindowBlur();
      // Native activation must not queue a re-show.
      await dispatch('activated');
      await dispatch('toggleWindow');
      platform.onWindowFocus();
      platform.onWindowBlur(); // Late blur is checked against live HWND state.
      await dispatch('toggleWindow');
      await dispatch('toggleWindow');
      platform.onTrayIconMouseDown();
      expect(nativeCalls, [
        'showFloatingWindow',
        'hideIfExternal',
        'toggleFloatingWindow',
        'hideIfExternal',
        'toggleFloatingWindow',
        'toggleFloatingWindow',
        'showFloatingWindow',
      ]);

      expect(
        windowCalls.where((c) => c == 'waitUntilReadyToShow'),
        hasLength(1),
      );
      nativeCalls.clear();
      platform.modal = true;
      platform.onWindowBlur();
      await dispatch('toggleWindow');
      platform.modal = false;
      platform.pairingPrompt = true;
      platform.onWindowBlur();
      expect(nativeCalls, isEmpty);
    },
  );

  testWidgets('pending actions keep cancellation and deletion separate', (
    tester,
  ) async {
    final card = CardRecord(
      id: const Uuid().v4(),
      kind: 'file',
      timestamp: store.clock(),
      revision: 1,
      writer: store.deviceId,
      file: '${'b' * 64}.bin',
      name: 'archive.zip',
      size: 3221225472,
    );
    await tester.runAsync(() => store.merge([card]));
    var cancelled = 0, deleted = 0, retried = 0;
    Future<void> render({int? progress, bool retrying = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InboxCard(
              card: card,
              store: store,
              index: 0,
              progress: progress,
              retrying: retrying,
              onCancel: () => cancelled++,
              onDelete: () => deleted++,
              onRetry: () => retried++,
              onEdit: (_) async {},
              onError: (_) {},
              onCopy: () {},
              onDownload: () {},
              onShare: () {},
            ),
          ),
        ),
      );
      expect(find.byTooltip('Copy'), findsNothing);
      expect(find.byTooltip('Download'), findsNothing);
      expect(find.byTooltip('Share'), findsNothing);
    }

    await render();
    expect(find.text('Waiting for transfer'), findsOneWidget);
    await render(retrying: true);
    expect(find.text('Retrying…'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    await render(progress: 2021654528, retrying: true);
    expect(find.text('Paused · 1.88 / 3 GiB'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await render(progress: card.size);
    expect(find.text('Verifying…'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await render(progress: 2021654528);
    expect(find.text('1.88 / 3 GiB'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.byTooltip('Delete'));
    await tester.pump();
    expect(find.text('Discard progress?'), findsOneWidget);
    await tester.tap(find.text('Keep transfer'));
    await tester.pump();
    expect(deleted, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.tap(find.text('Discard'));
    await tester.pump();
    expect((cancelled, deleted), (1, 0));
    store.failures[card.file!] = 'Not enough space';
    await render();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.tap(find.text('Retry'));
    expect(retried, 1);
    await tester.runAsync(() => store.setCancelled(card.file!, true));
    await render();
    await tester.tap(find.text('Restart'));
    expect(retried, 2);
    await tester.tap(find.byTooltip('Delete'));
    expect((cancelled, deleted), (1, 1));
    await tester.pumpWidget(const SizedBox());
  });

  test(
    'Android keeps one native ticket through pruning and drops stale passes',
    () async {
      final services = _AndroidServices(store);
      const tree = 'content://fixture/tree/test';
      int? generation = 7;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(native, (call) async {
        if (call.method == 'folderGeneration') return generation;
        final args = call.arguments as Map;
        expect(args['tree'], tree);
        calls.add('${call.method}:${args['generation']}');
        if (call.method == 'list') return <String>[];
        if (call.method == 'pruneAttachments') {
          if (args['generation'] == 7) {
            throw PlatformException(code: 'folder_cancelled');
          }
          if (args['generation'] == 10) throw PlatformException(code: 'files');
        }
        return null;
      });
      await services.syncSelectedFolder(tree);
      expect(calls, ['list:7', 'pruneAttachments:7']);
      calls.clear();
      generation = null; // Hidden and no running session.
      await services.syncSelectedFolder(tree);
      generation = 9;
      await services.syncSelectedFolder(tree, cancelled: () => true);
      expect(calls, isEmpty);
      await services.syncSelectedFolder(tree);
      expect(calls, ['list:9', 'pruneAttachments:9', 'read:9']);
      generation = 10;
      await expectLater(
        services.syncSelectedFolder(tree),
        throwsA(isA<PlatformException>()),
      );
      await services.dispose();
    },
  );

  test('only an approved Send asks for promotion; denial keeps the file', () async {
    // Initialize without opening a LAN server or touching native desktop APIs.
    store.config.mode = 'syncthing';
    final platform = _SendServices(store);
    final controller = app = AppController(store, platform);
    await controller.start();
    store.config.mode = 'lan';
    store.config.peers.add(Peer('127.0.0.1:1', 'a' * 32, pin: 'b' * 64));
    final file = File('${directory.path}/fixture.mp4');
    final handle = await file.open(mode: FileMode.write);
    await handle.truncate(maxFileBytes + 1);
    await handle.close();
    platform.confirmLarge = (_, _) async => false;
    await platform.importFile(file, 'fixture.mp4');
    expect(platform.starts, 0);
    expect(store.cards, isEmpty);
    platform.confirmLarge = (_, _) async => true;
    final warning = controller.errors.stream.first;
    await platform.importFile(file, 'fixture.mp4');
    expect(userMessage(await warning), contains('Keep Allium open'));
    expect(platform.starts, 1);
    expect(await file.exists(), isTrue);
    expect(
      await store.attachmentFile(store.cards.single.file!).exists(),
      isTrue,
    );
    await controller.tick();
    expect(platform.starts, 1);
    platform.denied = false;
    final refused = controller.errors.stream.first;
    expect(await platform.beginSend!(), isNull);
    expect(userMessage(await refused), contains('Keep Allium open'));
    expect(platform.starts, 2);
    await controller.tick();
    expect(platform.starts, 2);
  });

  testWidgets('Android Start and Stop are actions, never a saved switch', (
    tester,
  ) async {
    var visible = false;
    var running = false;
    final commands = <bool>[];
    store.config.peers.add(Peer('127.0.0.1:19477', 't' * 32, pin: 'b' * 64));
    messenger.setMockMethodCallHandler(native, (call) async {
      if (call.method == 'systemState') {
        return {
          'notifications': true,
          'syncVisible': visible,
          'running': running,
        };
      }
      if (call.method == 'backgroundSync') {
        running = call.arguments == true;
        commands.add(running);
        return running;
      }
      return null;
    });
    app = AppController(store, _AndroidServices(store));
    await tester.pumpWidget(AlliumApp(controller: app!));
    await tester.tap(find.byTooltip('Settings'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Start'))
          .onPressed,
      isNull,
    );
    visible = true;
    app!.platform.events.add('systemChanged');
    await tester.pumpAndSettle();
    expect(commands, isEmpty);
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(commands, [true]);
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(commands, [true, false]);
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    running = false; // Native timeout or notification Stop.
    app!.platform.events.add('systemChanged');
    await tester.pumpAndSettle();
    expect(find.text('Start'), findsOneWidget);
    expect(commands, [true, false, true]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Android permission and background restrictions update independently',
    (tester) async {
      var notifications = false;
      var restricted = false;
      messenger.setMockMethodCallHandler(
        native,
        (call) async => {
          'notifications': notifications,
          'restricted': restricted,
          'running': true,
        },
      );
      // The ongoing notification is independent of the card channel.
      app = AppController(store, _AndroidServices(store));
      await tester.pumpWidget(AlliumApp(controller: app!));
      await tester.tap(find.byTooltip('Settings'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(
        tester.widgetList<Switch>(find.byType(Switch)).map((s) => s.value),
        [false],
      );
      expect(find.text('Stop'), findsOneWidget);
      expect(find.text('Open settings'), findsOneWidget);
      notifications = true;
      restricted = true;
      app!.platform.events.add('systemChanged');
      await tester.pumpAndSettle();
      expect(
        tester.widgetList<Switch>(find.byType(Switch)).map((s) => s.value),
        [true],
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Stop'))
            .onPressed,
        isNotNull,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Windows startup switch reads and writes the native preference', (
    tester,
  ) async {
    if (!Platform.isWindows) return;
    final calls = <String>[];
    var enabled = false;
    var blocked = false;
    messenger.setMockMethodCallHandler(native, (call) async {
      calls.add(call.method);
      if (call.method == 'getStartup') {
        return {'enabled': enabled, 'blocked': blocked};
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
    blocked = true;
    app!.platform.onWindowFocus();
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch).last).value, isFalse);
    expect(find.text('Disabled by Windows'), findsOneWidget);
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();
    expect(calls.last, 'openSettings');
    await tester.pumpWidget(const SizedBox());
  });
}
