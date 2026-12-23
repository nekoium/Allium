// Offline Finder / simulator demo only. Never use the normal profile or
// advertise a test device to existing peers. No automatic permission prompts.
import 'dart:io';

import 'package:allium/controller.dart';
import 'package:allium/core/model.dart';
import 'package:allium/main.dart' show openInbox;
import 'package:allium/platform.dart';
import 'package:allium/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

class _Offline extends AppController {
  _Offline(super.store, super.platform);

  @override
  Future<void> configureSync() => store.saveConfig();

  @override
  Future<void> tick() => store.scan();
}

class _PrivateServices extends PlatformServices {
  _PrivateServices(super.store);
  String? text;
  bool file = false;

  @override
  Future<void> copy(CardRecord card) async {
    if (card.kind == 'text') {
      text = card.text;
      file = false;
    } else if (isMac && card.kind == 'file') {
      await super.copy(card);
      file = true;
      text = null;
    }
  }

  @override
  Future<void> paste() async {
    if (file) {
      final paths = await native.invokeListMethod<String>('clipboardFiles');
      for (final path in paths ?? <String>[]) {
        final source = File(path);
        await importFile(source, source.uri.pathSegments.last);
      }
    } else if (text != null) {
      await store.addText(text!);
    }
  }

  @override
  Future<void> requestNotifications() async {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final hidden = await native.invokeMethod<bool>('acceptanceCheck');
  if (hidden == null) throw StateError('Not an acceptance build');
  final support = await getApplicationSupportDirectory();
  final root = Directory('${support.path}/Allium-Acceptance');
  final first = !await File('${root.path}/device-id').exists();
  final store = await openInbox(root);
  await native.invokeMethod<void>('excludeBackup', root.path);
  if (store.config.peers.isNotEmpty) throw StateError('Non-fixture profile');
  if (first) await store.addText('Allium · Saturday walk');
  final app = _Offline(store, _PrivateServices(store));
  runApp(AlliumApp(controller: app));
  await WidgetsBinding.instance.endOfFrame;
  await app.start();
  await WidgetsBinding.instance.endOfFrame;
  final marker =
      'ALLIUM_ACCEPTANCE_OK ${first ? 'new' : 'reopen'} '
      'frame cards=${store.cards.length} peers=0';
  if (Platform.isIOS) {
    await File('${Directory.systemTemp.path}/acceptance.log')
        .writeAsString(marker, flush: true);
  } else if (hidden) {
    stderr.writeln(marker);
    await stderr.flush();
    await app.close();
    exit(0);
  }
}
