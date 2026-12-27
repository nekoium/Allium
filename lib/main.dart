import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'controller.dart';
import 'core/identity.dart';
import 'core/model.dart';
import 'core/store.dart';
import 'platform.dart';
import 'ui/app.dart';
import 'ui/theme.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Render the first frame immediately; storage opens while it is visible.
  runApp(_Boot(startHidden: arguments.contains('--startup')));
}

Future<AppController> _open({required bool startHidden}) async {
  final support = await getApplicationSupportDirectory();
  final apple = Platform.isIOS || Platform.isMacOS;
  if (apple) {
    await support.create(recursive: true);
    await native.invokeMethod<void>('excludeBackup', support.path);
  }
  final local = await privateDirectory(support);
  final store = await openInbox(support, privateDirectory: local);
  return AppController(
    store,
    PlatformServices(store, startHidden: startHidden),
  );
}

Future<CardStore> openInbox(
  Directory support, {
  Directory? privateDirectory,
}) async {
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
    privateFile: File(
      p.join((privateDirectory ?? support).path, 'identity.v2'),
    ),
  );
  if (Platform.isAndroid) {
    store.space.adjust = (bytes) async =>
        await native.invokeMethod<bool>('reserveBytes', bytes) == true;
  } else if (Platform.isWindows || Platform.isIOS || Platform.isMacOS) {
    store.space.available = (directory) =>
        native.invokeMethod<int>('availableBytes', directory.absolute.path);
  }
  await store.open();
  return store;
}

class _Boot extends StatefulWidget {
  const _Boot({required this.startHidden});
  final bool startHidden;
  @override
  State<_Boot> createState() => _BootState();
}

class _BootState extends State<_Boot> {
  AppController? controller;
  Object? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_load());
    });
  }

  Future<void> _load() async {
    try {
      final value = await _open(startHidden: widget.startHidden);
      if (!mounted) {
        await value.close();
        return;
      }
      setState(() => controller = value);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(value.run(value.start));
      });
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = controller;
    if (ready != null) return AlliumApp(controller: ready);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: alliumTheme(),
      home: Scaffold(
        body: error == null
            ? null
            : SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: SelectableText(userMessage(error!)),
                  ),
                ),
              ),
      ),
    );
  }
}
