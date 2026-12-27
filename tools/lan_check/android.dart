import 'dart:convert';
import 'dart:io';

import 'package:allium/controller.dart';
import 'package:allium/core/identity.dart';
import 'package:allium/core/store.dart';
import 'package:allium/core/sync.dart';
import 'package:allium/platform.dart';
import 'package:allium/ui/app.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'fixture.dart';

Future<void> checkKeystore(CardStore store) async {
  final bytes = await store.privateFile.readAsBytes();
  if (latin1.decode(bytes).contains('PRIVATE KEY')) {
    throw StateError('Plain identity');
  }
  bytes.last ^= 1;
  try {
    await protectIdentity(bytes, false);
    throw StateError('Tampered record accepted');
  } on PlatformException catch (error) {
    if (error.code != 'identity') rethrow;
  }
}

Future<void> checkFolder(CardStore store, Directory support) async {
  final generation = await native.invokeMethod<int>('folderGeneration');
  if (generation == null) throw StateError('No active folder pass');
  final folder = AndroidSyncFolder(
    'content://dev.nekoium.allium.lancheck.docs/tree/root',
    generation,
  );
  final docs = Directory('${support.path}/fixture-docs');
  final config = File('${docs.path}/config.json');
  final legacy = await config.readAsBytes();
  if (!store.cards.any((c) => c.text == 'Legacy note') ||
      store.config.peers.isNotEmpty ||
      !store.config.needsPairing) {
    throw StateError('Migration');
  }
  final attachment = store.cards.singleWhere((c) => c.name == 'legacy.txt');
  if (await store.attachmentFile(attachment.file!).readAsString() !=
      'Legacy payload') {
    throw StateError('Missing legacy payload');
  }
  final original = File('${docs.path}/files/${attachment.file}');
  for (var i = 0; i < 2; i++) {
    if (i == 1) await config.writeAsBytes(legacy);
    final card = await store.addText('SAF pass ${i + 1}');
    await syncFolder(store, folder);
    if (await config.exists() ||
        !await File('${docs.path}/cards/${card.id}.json').exists() ||
        await original.readAsString() != 'Legacy payload') {
      throw StateError('SAF cleanup or publication');
    }
  }
  await config.writeAsString('unrelated');
  await folder.removeLegacyConfig(legacy);
  try {
    await folder.delete('config.json');
    throw StateError('Generic delete accepted');
  } on PlatformException catch (error) {
    if (error.code != 'files') rethrow;
  }
  await syncFolder(store, folder);
  if (await config.readAsString() != 'unrelated') {
    throw StateError('Lost unrelated file');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kDebugMode || !Platform.isAndroid) {
    throw StateError('Debug emulator only');
  }
  final support = await getApplicationSupportDirectory();
  final local = await privateDirectory(support);
  if (!local.path.endsWith('/dev.nekoium.allium.lancheck/no_backup')) {
    throw StateError('Refusing non-fixture package');
  }
  final endpoint = Endpoint(Directory('${local.path}/lan-check'), phone: true);
  try {
    if (await endpoint.file('closed').exists()) {
      await endpoint.reconnect(
        check: (store) async {
          await checkKeystore(store);
          await endpoint.signal('reopened');
        },
      );
    } else {
      await endpoint.initial(
        attach: (store) async {
          await checkKeystore(store);
          await checkFolder(store, support);
          await endpoint.signal('migrated');
          final app = AppController(store, PlatformServices(store));
          runApp(AlliumApp(controller: app));
          return app.pairing;
        },
      );
    }
  } catch (error, stack) {
    await endpoint.signal(
      'failed',
      '${error is PlatformException ? error.code : error.runtimeType} '
          '${stack.toString().split('\n').where((line) => line.contains('lan_check') || line.contains('package:allium/')).take(5).join(' ')}',
    );
    rethrow;
  }
}
