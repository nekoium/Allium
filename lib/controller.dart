import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'core/pairing.dart';
import 'core/store.dart';
import 'core/sync.dart';
import 'platform.dart';

class AppController extends ChangeNotifier with WidgetsBindingObserver {
  AppController(this.store, this.platform) {
    WidgetsBinding.instance.addObserver(this);
    pairing.addListener(_pairingChanged);
  }
  final CardStore store;
  final PlatformServices platform;
  final errors = StreamController<Object>.broadcast();
  late final pairing = PairingService(store, onError: errors.add);
  bool _settingsVisible = false, _active = true;
  void _pairingChanged() {
    if (!_closed) notifyListeners();
  }

  void setSettingsVisible(bool value) {
    _settingsVisible = value;
    unawaited(run(_updateDiscovery));
  }

  Future<void> _updateDiscovery() async {
    if (_closed) return;
    final lan = _lan;
    if (lan != null && store.config.mode == 'lan') {
      final name = await platform.deviceName();
      if (_closed || lan != _lan) return;
      await pairing.start(lan.port, name);
    }
    if (_closed) return;
    await pairing.setDiscovering(
      _settingsVisible && _active && _lan != null && store.config.mode == 'lan',
    );
  }

  PeerSync? _lan;
  Future<void>? _configuration;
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

  Future<void> configureSync() {
    final next = (_configuration ?? Future<void>.value()).then(
      (_) => _configureSync(),
    );
    _configuration = next.catchError((Object _) {});
    return next;
  }

  Future<void> _configureSync() async {
    if (_closed) return;
    await pairing.setDiscovering(false);
    await _lan?.close();
    _lan = null;
    await store.saveConfig();
    if (store.config.mode == 'lan') {
      try {
        _lan = PeerSync(store)..pairingHandler = pairing.handle;
        await _lan!.start();
        await _updateDiscovery();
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
      if (!_closed) errors.add(e);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    unawaited(run(_updateDiscovery));
    if (_active) unawaited(tick());
  }

  Future<void> close() async {
    _closed = true;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    await _changes?.cancel();
    await _platformErrors?.cancel();
    if (_configuration != null) await _configuration;
    pairing.removeListener(_pairingChanged);
    await pairing.close();
    await _lan?.close();
    await platform.dispose();
    await store.close();
    await errors.close();
  }
}
