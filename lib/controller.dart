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
    WidgetsBinding.instance.addObserver(this);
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
      unawaited(run(platform.updateBackgroundSync));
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

  Future<void> forgetPeer(Peer peer) => _scheduleConfiguration(peer);

  Future<void> configureSync() => _scheduleConfiguration(null);

  Future<void> _scheduleConfiguration(Peer? revoke) {
    final next = (_configuration ?? Future<void>.value()).then(
      (_) => _configureSync(revoke),
    );
    _configuration = next.catchError((Object _) {});
    return next;
  }

  Future<void> _configureSync(Peer? revoke) async {
    if (_closed) return;
    if (revoke != null) {
      try {
        await store.forgetPeer(revoke);
      } catch (_) {
        throw const FormatException(
          'Device still paired. Check local storage and try removing it again.',
        );
      }
    }
    // Do not interrupt any transfers until revocation has committed.
    await pairing.stop();
    _lan?.removeListener(_syncChanged);
    await _lan?.close();
    _lan = null;
    if (revoke == null) await store.saveConfig();
    if (store.config.mode == 'lan') {
      try {
        final lan = PeerSync(store)..pairingHandler = pairing.handle;
        await lan.start();
        if (_closed) {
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
    if (_busy || _closed) return;
    _busy = true;
    _syncRequested = false;
    try {
      await store.scan();
      if (store.config.mode == 'lan') {
        await _lan?.sync();
      } else if (store.config.folder != null) {
        await platform.syncSelectedFolder(store.config.folder!);
      }
      _reportedFolderError = null;
    } catch (e) {
      if (_reportedFolderError != e.toString()) {
        errors.add(e);
        _reportedFolderError = e.toString();
      }
    } finally {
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
    _active = state == AppLifecycleState.resumed;
    unawaited(run(_updateDiscovery));
    if (_active) {
      unawaited(run(() => platform.updateBackgroundSync(force: true)));
      unawaited(tick());
    }
  }

  Future<void> close() async {
    _closed = true;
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
