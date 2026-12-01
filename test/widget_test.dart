import 'dart:io';

import 'package:allium/controller.dart';
import 'package:allium/core/store.dart';
import 'package:allium/platform.dart';
import 'package:allium/ui/app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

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
