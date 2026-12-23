import 'dart:async';
import 'dart:io';

import 'package:allium/controller.dart';
import 'package:allium/core/store.dart';
import 'package:allium/platform.dart';
import 'package:allium/ui/app.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

class _Mac extends PlatformServices {
  _Mac(super.store);
  @override
  bool get isWindows => false;
  @override
  bool get isMac => true;

  int hides = 0, pastes = 0, drags = 0;
  @override
  Future<void> hidePanel() async => hides++;
  @override
  Future<void> dragPanel() async => drags++;
  @override
  Future<void> paste() async => pastes++;
}

void main() {
  late Directory root;
  late AppController app;
  late _Mac mac;
  setUp(() async {
    root = await (await Directory('.tmp').create()).createTemp('mac-panel-');
    final store = CardStore(root, const Uuid().v4());
    await store.open();
    mac = _Mac(store);
    app = AppController(store, mac);
  });
  tearDown(() async {
    await app.close();
    await root.delete(recursive: true);
  });

  Future<void> mount(WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(760, 1096);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AlliumApp(controller: app));
    await tester.pumpAndSettle();
  }

  Future<void> paste(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
  }

  testWidgets(
    'header moves; Escape hides inbox, search and Settings without clearing',
    (tester) async {
      await mount(tester);
      expect(mac.canHideOnBlur, isTrue);
      await tester.drag(find.text('Allium'), const Offset(60, 40));
      expect(mac.drags, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(mac.hides, 1);
      await paste(tester);
      expect(mac.pastes, 1);
      expect(mac.canHideOnBlur, isFalse);
      mac.keepVisibleUntil = DateTime(2000);
      expect(mac.canHideOnBlur, isTrue);
      await tester.enterText(find.byType(TextField), 'draft');
      await tester.pump();
      expect(mac.canHideOnBlur, isFalse);
      await paste(tester);
      expect(mac.pastes, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(mac.hides, 2);
      expect(find.text('draft'), findsOneWidget);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await paste(tester);
      expect(mac.pastes, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(mac.hides, 3);
      await tester.pumpWidget(const SizedBox());
      expect(mac.canHideOnBlur, isFalse);
    },
  );

  testWidgets(
    'editing retains Cmd+V, prevents blur, and still accepts Escape',
    (tester) async {
      await tester.runAsync(() => app.store.addText('Fixture note'));
      await mount(tester);
      await tester.tap(find.text('Fixture note', findRichText: true));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(2));
      expect(mac.canHideOnBlur, isFalse);
      await paste(tester);
      expect(mac.pastes, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(mac.hides, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Mac suspension preserves search and draft, not idle focus', (
    tester,
  ) async {
    await tester.runAsync(() => app.store.addText('Fixture note'));
    await mount(tester);
    final fields = find.byType(TextField);
    final binding = tester.binding;
    // Exercise Flutter focus suspension without starting real disk scans in
    // the fake-async widget clock on each resume.
    binding.removeObserver(app);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    Future<void> suspend({required bool idle}) async {
      final manager = FocusManager.instance;
      manager.listenToApplicationLifecycleChangesIfSupported();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      final suspended = manager.primaryFocus == manager.rootScope;
      final canHide = mac.canHideOnBlur;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(suspended, isTrue);
      expect(canHide, idle);
      await tester.pumpAndSettle();
    }

    await suspend(idle: true);
    await tester.enterText(fields, 'Fixture');
    await tester.pump();
    await suspend(idle: false);
    expect(tester.widget<TextField>(fields).controller!.text, 'Fixture');
    await tester.tap(find.text('Fixture note', findRichText: true));
    await tester.pumpAndSettle();
    await tester.enterText(fields.last, 'Fixture draft');
    await tester.pump();
    await suspend(idle: false);
    expect(fields, findsNWidgets(2));
    expect(
      tester.widget<TextField>(fields.last).controller!.text,
      'Fixture draft',
    );
    expect(app.store.cards.single.text, 'Fixture note');
    expect(tester.widget<TextField>(fields.last).focusNode!.hasFocus, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pairing, native panels and modal routes own blur and Escape', (
    tester,
  ) async {
    await mount(tester);
    mac.pairingPrompt = true;
    expect(mac.canHideOnBlur, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    mac.pairingPrompt = false;
    mac.modal = true;
    expect(mac.canHideOnBlur, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    mac.modal = false;
    final answer = mac.confirmLarge!('fixture.txt', 24000000);
    await tester.pumpAndSettle();
    expect(mac.canHideOnBlur, isFalse);
    await paste(tester);
    expect(mac.pastes, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
    expect(mac.hides, 0);
    expect(mac.canHideOnBlur, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'macOS Shift+Enter stays multiline; Enter submits and protects the new card',
    (tester) async {
      await mount(tester);
      final field = find.byType(TextField);
      await tester.enterText(field, 'one');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(app.store.cards, isEmpty);
      // The platform text-input plugin supplies the newline.
      await tester.enterText(field, 'one\ntwo');
      await tester.runAsync(() async {
        final changed = app.store.changes.stream.first;
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await changed.timeout(const Duration(seconds: 3));
      });
      await tester.pumpAndSettle();
      expect(app.store.cards.single.text, 'one\ntwo');
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(mac.keepVisibleUntil, isNotNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('overlapping imports and post-create grace guard blur', () async {
    mac.inboxCanBlur = () => true;
    final pending = Completer<void>();
    final import = mac.createCard(() => pending.future);
    expect(mac.canHideOnBlur, isFalse);
    await mac.createCard(() async {});
    mac.keepVisibleUntil = DateTime(2000);
    expect(mac.canHideOnBlur, isFalse);
    pending.complete();
    await import;
    expect(mac.canHideOnBlur, isFalse);
    mac.keepVisibleUntil = DateTime(2000);
    expect(mac.canHideOnBlur, isTrue);
  });
}
