import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'core/model.dart';
import 'core/notifications.dart';
import 'core/pairing.dart';
import 'core/store.dart';
import 'core/sync.dart';
import 'platform.dart';

class AppController extends ChangeNotifier with WidgetsBindingObserver {
  AppController(this.store, this.platform) {
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    if (Platform.isAndroid) {
      final state = binding.lifecycleState;
      _active = state == AppLifecycleState.resumed;
      _visible = _active || state == AppLifecycleState.inactive;
    }
    pairing.addListener(_pairingChanged);
  }
  final CardStore store;
  final PlatformServices platform;
  CardRecord? copying, copied;
  int _copyRequest = 0;
  Timer? _copyReset;

  Future<void> copy(CardRecord card) async {
    final request = ++_copyRequest;
    _copyReset?.cancel();
    copied = null;
    copying = card;
    notifyListeners();
    try {
      await platform.copy(card);
      if (_closed || request != _copyRequest) return;
      copied = card;
      _copyReset = Timer(const Duration(milliseconds: 1500), () {
        copied = null;
        notifyListeners();
      });
    } catch (error) {
      if (!_closed && request == _copyRequest) errors.add(error);
    } finally {
      if (!_closed && request == _copyRequest) {
        copying = null;
        notifyListeners();
      }
    }
  }

  final errors = StreamController<Object>.broadcast();
  late final pairing = PairingService(
    store,
    onError: errors.add,
    verifyPeer: (peer) async => _lan?.verifyPeer(peer),
    onRediscovered: () async {
      _syncRequested = true;
      await tick();
    },
  );
  PeerConnectionStatus peerStatus(Peer peer) =>
      _lan?.statusFor(peer) ?? const PeerConnectionStatus();
  void _syncChanged() {
    if (!_closed) notifyListeners();
  }

  bool _settingsVisible = false, _active = true;
  bool _visible = true, _session = false, _folderBusy = false;
  int _generation = 0;
  bool get _canSync =>
      !_closed && (!platform.isAndroid || _visible || _session);

  Future<void> setBackgroundSession(bool start) async {
    if (!platform.isAndroid || _closed) return;
    if (start && (!_active || !store.config.hasActiveSync || _session)) return;
    await platform.setBackgroundSession(start);
  }

  void _sessionChanged(bool running) {
    if (_closed || _session == running) return;
    final wasAllowed = _canSync;
    _session = running;
    _generation++;
    if (_canSync != wasAllowed) {
      unawaited(run(() => _queueConfiguration(false)));
    } else if (running) {
      unawaited(tick());
    }
  }

  void _poll() {
    if (_session && (_folderBusy || _lan?.transferring == true)) {
      unawaited(run(platform.backgroundActivity));
    }
    unawaited(tick());
  }

  String? _notifiedPairing;
  late final _notifications = NotificationBatcher((batch) {
    unawaited(run(() => platform.notifyCards(batch)));
  });

  void _pairingChanged() {
    if (_closed) return;
    final pending = pairing.pending;
    platform.pairingPrompt = pending != null;
    if (pending?.incoming == true && _notifiedPairing != pending!.token) {
      _notifiedPairing = pending.token;
      if (Platform.isWindows || platform.isMac || !_active) {
        unawaited(run(() => platform.notifyPairing(pending.peer.name)));
      }
    } else if (pending == null && _notifiedPairing != null) {
      _notifiedPairing = null;
      unawaited(run(platform.clearPairingNotification));
    }
    notifyListeners();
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
  int? progress(String name) => _lan?.progress(name);
  bool retrying(String name) => _lan?.retrying(name) ?? false;
  Future<void> cancelTransfer(CardRecord card) async {
    if (store.pending(card)) await _lan?.cancel(card.file!);
  }

  Future<void> retryTransfer(CardRecord card) async {
    if (!store.pending(card)) return;
    await _lan?.retry(card.file!);
    await tick();
  }

  Future<void>? _configuration;
  Timer? _timer;
  StreamSubscription<void>? _changes;
  StreamSubscription<CardRecord>? _received;
  StreamSubscription<Object>? _platformErrors;
  bool _busy = false, _closed = false, _syncRequested = false;
  String? _reportedFolderError;

  Future<void> start() async {
    _received = store.received.stream.listen(_notifications.add);
    _changes = store.changes.stream.listen((_) {
      notifyListeners();
      if (_session && !store.config.hasActiveSync) {
        unawaited(run(() => setBackgroundSession(false)));
      }
      if (!_busy) unawaited(tick());
    });
    _platformErrors = platform.errors.stream.listen(errors.add);
    platform.backgroundChanged = _sessionChanged;
    await platform.initialize();
    await configureSync();
  }

  Future<void> configureSync() async {
    if (_session) await setBackgroundSession(false);
    await _queueConfiguration(true);
  }

  Future<void> forgetPeer(Peer peer) => _queueConfiguration(false, peer);

  Future<void> _queueConfiguration(bool save, [Peer? revoke]) {
    _generation++;
    final next = (_configuration ?? Future<void>.value()).then(
      (_) => _configureSync(save, revoke),
    );
    _configuration = next.catchError((Object _) {});
    return next;
  }

  Future<void> _configureSync(bool save, Peer? revoke) async {
    if (_closed) return;
    if (revoke != null) {
      try {
        await store.forgetPeer(revoke);
      } catch (_) {
        throw const FormatException(
          'Device still paired. Check local storage and try removing it again.',
        );
      }
      if (_session) await setBackgroundSession(false);
    }
    _timer?.cancel();
    final lan = _lan;
    _lan = null;
    lan?.removeListener(_syncChanged);
    await Future.wait([pairing.stop(), if (lan != null) lan.close()]);
    if (save) await store.saveConfig();
    if (!_canSync) return;
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    if (store.config.mode == 'lan') {
      try {
        final lan = PeerSync(store)..pairingHandler = pairing.handle;
        await lan.start();
        if (!_canSync) {
          await lan.close();
          return;
        }
        _lan = lan;
        lan.addListener(_syncChanged);
        await _updateDiscovery();
      } catch (e) {
        errors.add(e);
      }
    }
    unawaited(tick());
  }

  Future<void> tick() async {
    if (_busy || !_canSync) return;
    final generation = _generation;
    bool cancelled() => !_canSync || generation != _generation;
    _busy = true;
    _syncRequested = false;
    try {
      await store.scan();
      if (cancelled()) return;
      var complete = false;
      if (store.config.mode == 'lan') {
        final lan = _lan;
        await lan?.sync();
        complete = lan?.caughtUp == true;
      } else if (store.config.folder != null) {
        _folderBusy = true;
        await platform.syncSelectedFolder(
          store.config.folder!,
          cancelled: cancelled,
        );
        complete = true;
      }
      if (complete && _session && !cancelled()) {
        await setBackgroundSession(false);
      }
      _reportedFolderError = null;
    } catch (e) {
      if (_reportedFolderError != e.toString()) {
        errors.add(e);
        _reportedFolderError = e.toString();
      }
    } finally {
      _folderBusy = false;
      _busy = false;
      if (_syncRequested && !_closed) unawaited(tick());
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
    final wasAllowed = _canSync;
    _active = state == AppLifecycleState.resumed;
    _visible = _active || state == AppLifecycleState.inactive;
    if (wasAllowed != _canSync) {
      unawaited(run(() => _queueConfiguration(false)));
    } else if (_canSync) {
      unawaited(run(_updateDiscovery));
      if (_active) unawaited(tick());
    }
  }

  Future<void> close() async {
    _closed = true;
    platform.backgroundChanged = null;
    if (_session) await run(() => platform.setBackgroundSession(false));
    _copyReset?.cancel();
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _notifications.close();
    await _received?.cancel();
    await _changes?.cancel();
    await _platformErrors?.cancel();
    if (_configuration != null) await _configuration;
    pairing.removeListener(_pairingChanged);
    await pairing.close();
    _lan?.removeListener(_syncChanged);
    await _lan?.close();
    await platform.dispose();
    await store.close();
    await errors.close();
  }
}
