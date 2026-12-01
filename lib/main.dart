import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'controller.dart';
import 'core/model.dart';
import 'core/store.dart';
import 'platform.dart';
import 'ui/app.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final support = await getApplicationSupportDirectory();
    final identity = File(p.join(support.path, 'device-id'));
    await support.create(recursive: true);
    String deviceId;
    if (await identity.exists()) {
      deviceId = (await identity.readAsString()).trim();
      if (!idPattern.hasMatch(deviceId)) {
        throw const FormatException('Invalid device identity');
      }
    } else {
      deviceId = const Uuid().v4();
      await identity.writeAsString(deviceId, flush: true);
    }
    final store = CardStore(
      Directory(p.join(support.path, 'Allium')),
      deviceId,
    );
    await store.open();
    final controller = AppController(store, PlatformServices(store));
    runApp(AlliumApp(controller: controller));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(controller.run(controller.start));
    });
  } catch (e) {
    runApp(
      MaterialApp(
        theme: alliumTheme(),
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: SelectableText(e.toString()),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
