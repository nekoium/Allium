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

  SendScope? _send;
  Future<bool>? _promotion;
  bool _pausedSend = false;

  void _reportPausedSend() {
    if (!_pausedSend || !_active || _closed) return;
    _pausedSend = false;
    errors.add(
      const FormatException(
        'Background sending paused. Keep Allium open to resume.',
      ),
    );
  }

  Future<SendScope?> _beginSend() async {
    if (_closed ||
        !platform.isAndroid ||
        store.config.mode != 'lan' ||
        store.config.peers.isEmpty) {
      return null;
    }
    if (_active) {
      final replacingManual = _session && _send == null;
      final scope = _send ??= SendScope(store.config.peers);
      scope.preparing++;
      _generation++;
      try {
        if (await (_promotion ??= platform.startSending())) {
          if (_closed || _send != scope) return null;
          if (replacingManual) unawaited(run(() => _queueConfiguration(false)));
          return scope;
        }
      } catch (_) {
        // Promotion is optional. Never discard an explicitly chosen file.
      }
      if (_send == scope) {
        _send = null;
        _promotion = null;
      }
    }
    if (!_active) {
      _pausedSend = true;
    } else if (!_closed) {
      errors.add(
        const FormatException(
          'Background sending unavailable. Keep Allium open to finish.',
        ),
      );
    }
    return null;
  }

  void _finishSend(SendScope scope, CardRecord? card) {
    // A late import must never revive a stopped or timed-out session.
    if (_closed || scope != _send) return;
    scope.preparing--;
    if (card != null) scope.ids.add(card.id);
    _generation++;
    if (scope.preparing == 0 && scope.ids.isEmpty) {
      unawaited(run(() => setBackgroundSession(false)));
    } else {
      _syncRequested = true;
      unawaited(tick());
    }
  }

  Future<void> setBackgroundSession(bool start) async {
    if (!platform.isAndroid || _closed) return;
    if (start &&
        (!_active ||
            !store.config.hasActiveSync ||
            _session ||
            _send != null)) {
      return;
    }
    await platform.setBackgroundSession(start);
  }

  void _sessionChanged(bool running) {
    if (_closed || _session == running) return;
    final wasAllowed = _canSync;
    final scoped = _send != null;
    if (!running) {
      if (_send case final scope?
          when !scope.completed &&
              (scope.ids.isNotEmpty || scope.preparing > 0)) {
        _pausedSend = true;
        _reportPausedSend();
      }
      _send = null;
      _promotion = null;
    }
    _session = running;
    _generation++;
    // Recreate sockets on entry and exit: existing unscoped requests cannot
    // continue as background work under a single Send authorization.
    if (scoped || _canSync != wasAllowed) {
      unawaited(run(() => _queueConfiguration(false)));
    } else if (running) {
      unawaited(tick());
    }
  }

  void _poll() {
    final send = _send;
    if (_session &&
        (send?.progressed ?? (_folderBusy || _lan?.transferring == true))) {
      if (send != null) send.progressed = false;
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
    if (_closed || _send != null) return;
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
  int? progress(String name) =>
      _lan?.progress(name) ?? _lan?.pausedProgress(name);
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
    platform.beginSend = _beginSend;
    platform.finishSend = _finishSend;
    await platform.initialize();
    await configureSync();
  }

  Future<void> configureSync() async {
    if (_session || _send != null) await setBackgroundSession(false);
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
        final lan = PeerSync(store, sendOnly: _session ? _send : null);
        if (lan.sendOnly == null) lan.pairingHandler = pairing.handle;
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
        if (lan == null ||
            lan.sendOnly != _send ||
            (_send?.ids.isEmpty ?? false)) {
          return;
        }
        await lan.sync();
        complete = lan.caughtUp;
      } else if (store.config.folder != null) {
        _folderBusy = true;
        await platform.syncSelectedFolder(
          store.config.folder!,
          cancelled: cancelled,
        );
        complete = true;
      }
      if (complete && _session && !cancelled()) {
        _send?.completed = true;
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
    _reportPausedSend();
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
    platform.beginSend = null;
    platform.finishSend = null;
    if (_session || _send != null) {
      await run(() => platform.setBackgroundSession(false));
    }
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
