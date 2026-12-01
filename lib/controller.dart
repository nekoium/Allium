import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'core/store.dart';
import 'core/sync.dart';
import 'platform.dart';

class AppController extends ChangeNotifier with WidgetsBindingObserver {
  AppController(this.store, this.platform) {
    WidgetsBinding.instance.addObserver(this);
  }
  final CardStore store;
  final PlatformServices platform;
  final errors = StreamController<Object>.broadcast();
  PeerSync? _lan;
  Timer? _timer;
  StreamSubscription<void>? _changes;
  StreamSubscription<Object>? _platformErrors;
  bool _busy = false, _closed = false;
  String? _reportedFolderError;

  Future<void> start() async {
    _changes = store.changes.stream.listen((_) {
      notifyListeners();
      if (!_busy) unawaited(tick());
    });
    _platformErrors = platform.errors.stream.listen(errors.add);
    await platform.initialize();
    await configureSync();
    _timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(tick()),
    );
  }

  Future<void> configureSync() async {
    await _lan?.close();
    _lan = null;
    await store.saveConfig();
    if (store.config.mode == 'lan') {
      try {
        _lan = PeerSync(store);
        await _lan!.start();
      } catch (e) {
        errors.add(e);
      }
    }
    unawaited(tick());
  }

  Future<void> tick() async {
    if (_busy || _closed) return;
    _busy = true;
    try {
      await store.scan();
      if (store.config.mode == 'lan') {
        await _lan?.sync();
      } else if (store.config.folder != null) {
        await syncFolder(store, platform.folder(store.config.folder!));
      }
      _reportedFolderError = null;
    } catch (e) {
      if (_reportedFolderError != e.toString()) {
        errors.add(e);
        _reportedFolderError = e.toString();
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      errors.add(e);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(tick());
  }

  Future<void> close() async {
    _closed = true;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    await _changes?.cancel();
    await _platformErrors?.cancel();
    await _lan?.close();
    await platform.dispose();
    await store.close();
    await errors.close();
  }
}
