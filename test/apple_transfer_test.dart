import 'dart:async';
import 'dart:io';

import 'package:allium/platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

import '../tools/apple_transfer.dart';

class _Loopback extends HttpOverrides {}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  test(
    'both paired peers recover verified blocks after a dropped stream',
    () async {
      final root = await (await Directory(
        '.tmp',
      ).create()).createTemp('transfer-');
      final server = Completer<String>();
      final fixture = const Uuid().v4();
      final markers = <String>[];
      messenger.setMockMethodCallHandler(
        native,
        (call) async => call.method == 'availableBytes' ? 1 << 32 : null,
      );
      try {
        await HttpOverrides.runWithHttpOverrides(() async {
          await Future.wait([
            crossCheck(
              Directory('${root.path}/mac'),
              fixture,
              mac: true,
              report: markers.add,
              ready: server.complete,
            ),
            server.future
                .timeout(const Duration(seconds: 20))
                .then(
                  (endpoint) => crossCheck(
                    Directory('${root.path}/phone'),
                    fixture,
                    mac: false,
                    report: markers.add,
                    endpoint: endpoint,
                    ready: (_) => fail('Unexpected receiver'),
                  ),
                ),
          ]);
        }, _Loopback());
        for (final stage in ['DISCONNECT', 'RESUME', 'CROSS']) {
          for (final role in ['Mac', 'Phone']) {
            expect(
              markers.where((s) => s.startsWith('ALLIUM_${stage}_OK $role ')),
              hasLength(1),
            );
          }
        }
      } finally {
        messenger.setMockMethodCallHandler(native, null);
        await root.delete(recursive: true);
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
