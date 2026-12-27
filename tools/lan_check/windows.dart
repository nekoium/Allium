// The Windows endpoint renders a Flutter frame offscreen. No native runner,
// notifications, desktop window, tray registration or foreground input.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:allium/controller.dart';
import 'package:allium/platform.dart';
import 'package:allium/ui/app.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

class _Loopback extends HttpOverrides {}

class _Silent extends PlatformServices {
  _Silent(super.store);
  @override
  Future<void> notifyPairing(String name) async {}
  @override
  Future<void> clearPairingNotification() async {}
}

void windowsCheck(String id) {
  testWidgets('Windows acceptance endpoint', (tester) async {
    if (!Platform.isWindows || !RegExp(r'^[a-f0-9]{16}$').hasMatch(id)) {
      throw StateError('Isolated Windows endpoint required');
    }
    final root = Directory('.tmp/lan-$id');
    final host = Endpoint(Directory('${root.path}/host'), phone: false);
    late AppController app;
    late Future<void> session;
    await tester.runAsync(() async {
      if (await File('${root.path}/driver').readAsString() != id) {
        throw StateError('Wrong fixture');
      }
      final fonts =
          '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
      for (final (family, name) in [
        ('Roboto', 'Roboto-Regular.ttf'),
        ('MaterialIcons', 'MaterialIcons-Regular.otf'),
      ]) {
        final font = FontLoader(family)
          ..addFont(
            File('$fonts/$name').readAsBytes().then(ByteData.sublistView),
          );
        await font.load();
      }
      session = HttpOverrides.runWithHttpOverrides(
        () => host.initial(
          attach: (store) async {
            app = AppController(store, _Silent(store));
            return app.pairing;
          },
        ),
        _Loopback(),
      );
      await Future.any([session, host.wait('comparison')]);
    });
    final key = GlobalKey();
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(760, 1096);
    addTearDown(tester.view.reset);
    try {
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: AlliumApp(controller: app),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Pair with Android'), findsOneWidget);
      await tester.runAsync(() async {
        final render =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await render.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('${root.path}/windows.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    await tester.runAsync(() async {
      await session;
      await HttpOverrides.runWithHttpOverrides(host.reconnect, _Loopback());
    });
  }, timeout: const Timeout(Duration(minutes: 18)));
}
