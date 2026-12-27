import 'dart:async';

import 'package:allium/platform.dart' show native;
import 'package:allium/ui/qr_scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_code_scanner_plus/qr_code_scanner_plus.dart';

void main() {
  for (final back in [false, true]) {
    testWidgets(
      back
          ? 'back while requesting the camera ignores a late grant'
          : 'denial returns to Settings without a second permission request',
      (tester) async {
        final permission = Completer<bool>();
        final messenger = tester.binding.defaultBinaryMessenger;
        var requests = 0;
        messenger.setMockMethodCallHandler(native, (call) {
          expect(call.method, 'requestPairingCamera');
          requests++;
          return permission.future;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(native, null));
        await tester.pumpWidget(const MaterialApp(home: Text('Settings')));
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        final result = navigator.push<String>(
          MaterialPageRoute(builder: (_) => const QrScannerPage()),
        );
        await tester.pumpAndSettle();
        expect(find.byType(QRView), findsNothing);
        if (back) {
          await tester.pageBack();
          await tester.pumpAndSettle();
          permission.complete(true);
        } else {
          permission.complete(false);
          await tester.pumpAndSettle();
          expect(find.text('Camera permission required'), findsOneWidget);
          expect(find.byType(QRView), findsNothing);
          await tester.tap(find.text('Close'));
        }
        await tester.pumpAndSettle();
        expect(requests, 1);
        expect(find.text('Settings'), findsOneWidget);
        expect(await result, isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
}
