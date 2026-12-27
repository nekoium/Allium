import 'dart:async';

import 'package:allium/platform.dart' show native;
import 'package:allium/ui/qr_scanner.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_code_scanner_plus/qr_code_scanner_plus.dart';

void main() {
  testWidgets(
    'success and back release each scanner channel and ignore late frames',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final channels = <String>[];
      final starts = <String>[];
      final disposals = <int>[];
      messenger.setMockMethodCallHandler(native, (_) async => true);
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        if (call.method == 'create') {
          final id = call.arguments['id'] as int;
          final name = 'net.touchcapture.qr.flutterqrplus/qrview_$id';
          channels.add(name);
          messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
            if (call.method == 'startScan') starts.add(name);
            return null;
          });
          return defaultTargetPlatform == TargetPlatform.android ? id : null;
        }
        if (call.method == 'dispose') {
          final args = call.arguments;
          disposals.add(args is int ? args : args['id'] as int);
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(native, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        for (final name in channels) {
          messenger.setMockMethodCallHandler(MethodChannel(name), null);
        }
      });
      Future<ByteData?> frame(String channel, String value) async {
        final reply = await messenger.handlePlatformMessage(
          channel,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('onRecognizeQR', {'type': 'QR_CODE', 'code': value}),
          ),
          null,
        );
        if (reply != null) const StandardMethodCodec().decodeEnvelope(reply);
        return reply;
      }

      await tester.pumpWidget(const MaterialApp(home: Text('Settings')));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      for (var i = 0; i < 4; i++) {
        final result = navigator.push<String>(
          MaterialPageRoute(builder: (_) => const QrScannerPage()),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 400));
        expect(channels.toSet(), hasLength(i + 1));
        expect(starts, channels);
        final current = channels.last;
        if (i > 0) {
          expect(await frame(channels[i - 1], 'stale'), isNull);
          expect(find.byType(QrScannerPage), findsOneWidget);
        }
        if (i.isEven) {
          expect(await frame(current, 'raw-$i'), isNotNull);
        } else {
          await tester.pageBack();
        }
        await frame(current, 'during transition');
        await tester.pumpAndSettle();
        expect(await result, i.isEven ? 'raw-$i' : null);
        expect(find.text('Settings'), findsOneWidget);
        expect(disposals, hasLength(i + 1));
        // A null reply means there is no handler, not a handler that catches
        // writes to a closed stream and returns a success/error envelope.
        expect(await frame(current, 'after dispose'), isNull);
        expect(tester.takeException(), isNull);
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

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
