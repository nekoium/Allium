import 'dart:io';

import 'package:allium/core/identity.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'fixture.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kDebugMode || !Platform.isAndroid) {
    throw StateError('Debug emulator only');
  }
  final local = await privateDirectory(await getApplicationSupportDirectory());
  if (!local.path.endsWith('/dev.nekoium.allium.lancheck/no_backup')) {
    throw StateError('Refusing non-fixture package');
  }
  final endpoint = Endpoint(Directory('${local.path}/lan-check'), phone: true);
  try {
    if (await endpoint.file('closed').exists()) {
      await endpoint.reconnect();
    } else {
      await endpoint.initial();
    }
  } catch (error) {
    await endpoint.signal('failed', error.runtimeType.toString());
    rethrow;
  }
}
