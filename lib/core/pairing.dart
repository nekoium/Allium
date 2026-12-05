import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'model.dart';
import 'store.dart';
import 'sync.dart';

const discoveryPort = 9528;
const pairingLifetime = Duration(minutes: 2);

List<String> localIpv4Addresses(
  Iterable<({String name, Iterable<InternetAddress> addresses})> interfaces,
) {
  final cellular = RegExp(r'^(rmnet|ccmni|pdp|seth)', caseSensitive: false);
  final local = interfaces.where((i) => !cellular.hasMatch(i.name)).toList();
  final virtual = RegExp(
    r'virtual|vethernet|wsl|docker|bridge|vmware|vbox|clash|tun|tap',
    caseSensitive: false,
  );
  return orderedIps(
    local
        .expand((i) => i.addresses)
        .where((a) => !a.isLoopback && !a.isLinkLocal)
        .map((a) => a.address),
    virtualIps: local
        .where((i) => virtual.hasMatch(i.name))
        .expand((i) => i.addresses)
        .map((a) => a.address)
        .toSet(),
  ).take(16).toList();
}

class DeviceInfo {
  DeviceInfo(this.id, this.name, List<String> ips, this.port)
    : ips = List.unmodifiable(orderedIps(ips)) {
    if (!idPattern.hasMatch(id) ||
        name.trim().isEmpty ||
        name.length > 80 ||
        name.runes.any((c) => c < 32 || c == 127) ||
        this.ips.isEmpty ||
        this.ips.length > 16 ||
        port < 1 ||
        port > 65535 ||
        this.ips.any((ip) {
          final address = InternetAddress.tryParse(ip);
          return address == null ||
              address.type != InternetAddressType.IPv4 ||
              address.address != ip ||
              ip == '0.0.0.0' ||
              address.rawAddress.first >= 224;
        })) {
      throw const FormatException('Invalid device');
    }
  }
  final String id, name;
  final List<String> ips;
  final int port;
  String get displayAddresses => ips.join(' · ');
  List<String> get addresses => ips.map((ip) => 'http://$ip:$port').toList();
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'ips': ips,
    'port': port,
  };
  factory DeviceInfo.fromJson(dynamic value) {
    if (value is! Map ||
        value['id'] is! String ||
        value['name'] is! String ||
        value['ips'] is! List ||
        !(value['ips'] as List).every((ip) => ip is String) ||
        value['port'] is! int) {
      throw const FormatException('Invalid device');
    }
    return DeviceInfo(
      value['id'],
      value['name'],
      List<String>.from(value['ips']),
      value['port'],
    );
  }
  Peer toPeer(String key) =>
      Peer(addresses.first, key, id: id, name: name, addresses: addresses);
  String qr(String key) {
    if (!pairingKeyPattern.hasMatch(key)) {
      throw const FormatException('Invalid key');
    }
    return 'allium://pair?v=1&data=${base64Url.encode(utf8.encode(jsonEncode({'device': toJson(), 'key': key})))}';
  }
}

(DeviceInfo, String) decodePairingQr(String value) {
  if (value.length > 8192) throw const FormatException('Invalid Allium QR');
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'allium' ||
      uri.host != 'pair' ||
      uri.path.isNotEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort ||
      uri.hasFragment ||
      uri.queryParameters['v'] != '1') {
    throw const FormatException('Invalid Allium QR');
  }
  try {
    final data = jsonDecode(
      utf8.decode(base64Url.decode(uri.queryParameters['data'] ?? '')),
    );
    final device = DeviceInfo.fromJson(data['device']);
    final key = data['key'];
    if (key is! String || !pairingKeyPattern.hasMatch(key)) {
      throw const FormatException('Invalid key');
    }
    return (device, key);
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException('Invalid Allium QR');
  }
}

String verificationCode(
  String token,
  String nonce,
  String initiator,
  String receiver,
) {
  final bytes = sha256
      .convert(utf8.encode(jsonEncode([token, nonce, initiator, receiver])))
      .bytes;
  final number =
      ((bytes[0] << 24) | (bytes[1] << 16) | (bytes[2] << 8) | bytes[3]) %
      1000000;
  final code = number.toString().padLeft(6, '0');
  return '${code.substring(0, 3)} ${code.substring(3)}';
}

class PairingSession {
  PairingSession(
    this.peer,
    this.token,
    this.nonce,
    this.incoming,
    this.expires,
  );
  final DeviceInfo peer;
  final String token, nonce;
  final bool incoming;
  final DateTime expires;
  bool allowed = false, complete = false;
  String code(String selfId) => verificationCode(
    token,
    nonce,
    incoming ? peer.id : selfId,
    incoming ? selfId : peer.id,
  );
}

class PairingService extends ChangeNotifier {
  PairingService(
    this.store, {
    required this.onError,
    this.verifyPeer,
    this.onRediscovered,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;
  final CardStore store;
  final void Function(Object) onError;
  final Future<String?> Function(Peer)? verifyPeer;
  final Future<void> Function()? onRediscovered;
  final Map<String, Future<void>> _rediscoveries = {};
  final Map<String, (String, DateTime)> _verifiedAttempts = {};
  final DateTime Function() clock;
  DeviceInfo? self;
  final Map<String, (DeviceInfo, DateTime)> _nearby = {};
  final List<RawDatagramSocket> _sockets = [];
  Timer? _timer, _maintenance;
  bool running = false;
  PairingSession? _session;
  bool discovering = false, _connecting = false, _closed = false;
  int _attempt = 0, _discoveryGeneration = 0, _beats = 0;
  int? _port;
  String? _name;
  bool _refreshing = false;
  PairingSession? get pending => _session?.complete == false ? _session : null;
  bool get busy => _connecting || pending != null;
  List<DeviceInfo> get nearby =>
      _nearby.values
          .where(
            (entry) =>
                clock().difference(entry.$2) < const Duration(seconds: 12),
          )
          .map((entry) => entry.$1)
          .where((device) => !isPaired(device))
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));
  bool isPaired(DeviceInfo device) => store.config.peers.any(
    (peer) =>
        peer.id == device.id || peer.addresses.any(device.addresses.contains),
  );

  Future<void> start(
    int port,
    String name, {
    InternetAddress? discoveryAddress,
  }) async {
    if (_closed) return;
    _port = port;
    _name = name;
    if (running) {
      await _updateSelf();
      return;
    }
    running = true;
    final generation = ++_discoveryGeneration;
    try {
      await _updateSelf();
      if (!running || _closed || generation != _discoveryGeneration) return;
      final receiver = await RawDatagramSocket.bind(
        discoveryAddress ?? InternetAddress.anyIPv4,
        discoveryPort,
        reuseAddress: true,
      );
      if (!running || _closed || generation != _discoveryGeneration) {
        receiver.close();
        return;
      }
      _listen(receiver);
      await _refreshSockets(generation);
      if (!running || _closed || generation != _discoveryGeneration) return;
      if (store.config.peers.isNotEmpty) _announce();
      _maintenance = Timer.periodic(const Duration(seconds: 3), (_) {
        _expireSession();
        _nearby.removeWhere(
          (_, entry) =>
              clock().difference(entry.$2) >= const Duration(seconds: 12),
        );
        if (++_beats % 5 == 0) {
          unawaited(
            _refreshSockets(generation)
                .then((_) {
                  if (running &&
                      generation == _discoveryGeneration &&
                      store.config.mode == 'lan' &&
                      store.config.peers.isNotEmpty) {
                    _announce();
                  }
                })
                .catchError((Object error) {
                  if (!_closed) onError(error);
                }),
          );
        }
        notifyListeners();
      });
    } catch (_) {
      if (generation == _discoveryGeneration) await stop();
      rethrow;
    }
    notifyListeners();
  }

  Future<void> _updateSelf() async {
    final generation = _discoveryGeneration;
    final name = _name!, port = _port!;
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    final ips = localIpv4Addresses(
      interfaces.map((i) => (name: i.name, addresses: i.addresses)),
    );
    if (_closed || generation != _discoveryGeneration) return;
    self = ips.isEmpty ? null : DeviceInfo(store.deviceId, name, ips, port);
    notifyListeners();
  }

  Future<void> setDiscovering(bool value) async {
    if (_closed || discovering == value) return;
    discovering = value;
    _timer?.cancel();
    _timer = null;
    _nearby.clear();
    if (value && running) {
      _announce();
      _timer = Timer.periodic(const Duration(seconds: 3), (_) => _announce());
    }
    notifyListeners();
  }

  void _expireSession() {
    if (_session != null && !clock().isBefore(_session!.expires)) {
      _session = null;
      _attempt++;
      _connecting = false;
    }
  }

  Future<void> stop() async {
    running = false;
    discovering = false;
    ++_discoveryGeneration;
    _timer?.cancel();
    _maintenance?.cancel();
    for (final socket in _sockets) {
      socket.close();
    }
    _sockets.clear();
    _nearby.clear();
    _verifiedAttempts.clear();
    self = null;
    await cancel();
    if (!_closed) notifyListeners();
  }

  Future<void> _refreshSockets(int generation) async {
    if (_refreshing || _port == null || _name == null) return;
    _refreshing = true;
    try {
      await _updateSelf();
      if (!running || _closed || generation != _discoveryGeneration) return;
      final ips = self?.ips ?? <String>[];
      for (final socket in _sockets.skip(1).toList()) {
        if (!ips.contains(socket.address.address)) {
          socket.close();
          _sockets.remove(socket);
        }
      }
      // Bind a sender per interface so non-default LANs receive broadcasts too.
      for (final ip in ips) {
        if (_sockets.any((socket) => socket.address.address == ip)) continue;
        try {
          final sender = await RawDatagramSocket.bind(ip, 0);
          if (!running || _closed || generation != _discoveryGeneration) {
            sender.close();
            return;
          }
          sender.broadcastEnabled = true;
          _listen(sender);
        } on SocketException {
          /* Retry an interface on the next refresh. */
        }
      }
    } finally {
      _refreshing = false;
    }
  }

  void _listen(RawDatagramSocket socket) {
    _sockets.add(socket);
    socket.listen(
      (event) {
        if (event != RawSocketEvent.read) return;
        Datagram? packet;
        while ((packet = socket.receive()) != null) {
          try {
            if (packet!.data.length > 8192) continue;
            final data = jsonDecode(utf8.decode(packet.data));
            final device = acceptAnnouncement(data);
            if (device != null && self != null && data['type'] == 'hello') {
              socket.send(_announcement('reply'), packet.address, packet.port);
            }
          } catch (_) {
            /* Ignore unrelated and malformed UDP traffic. */
          }
        }
      },
      onError: (Object error) {
        if (!_closed && running) onError(error);
      },
    );
  }

  DeviceInfo? acceptAnnouncement(dynamic data) {
    if (!running ||
        data is! Map ||
        data['allium'] != 1 ||
        !['hello', 'reply'].contains(data['type'])) {
      return null;
    }
    final device = DeviceInfo.fromJson(data['device']);
    if (device.id == store.deviceId) return null;
    if (store.config.peers.any((peer) => peer.id == device.id)) {
      unawaited(rediscover(device));
      return device; // Paired devices still need replies when Nearby is closed.
    }
    if (isPaired(device)) return null;
    if (discovering) {
      if (_nearby.length >= 64 && !_nearby.containsKey(device.id)) return null;
      _nearby[device.id] = (device, clock());
      notifyListeners();
    }
    return device;
  }

  Future<void> rediscover(DeviceInfo device) async {
    if (_closed ||
        !running ||
        store.config.mode != 'lan' ||
        verifyPeer == null) {
      return;
    }
    final peer = store.config.peers.where((p) => p.id == device.id).firstOrNull;
    if (peer == null) return;
    final added = device.addresses
        .where((a) => !peer.addresses.contains(a))
        .toList();
    if (added.isEmpty) return;
    if (_rediscoveries.containsKey(device.id)) return _rediscoveries[device.id];
    final signature = added.join(',');
    final previous = _verifiedAttempts[device.id];
    if (previous != null &&
        previous.$1 == signature &&
        clock().difference(previous.$2) < const Duration(seconds: 15)) {
      return;
    }
    _verifiedAttempts[device.id] = (signature, clock());
    final generation = _discoveryGeneration;
    final work = () async {
      try {
        final verified = await verifyPeer!(
          Peer(
            added.first,
            peer.key,
            id: peer.id,
            name: peer.name,
            addresses: added,
          ),
        );
        if (verified == null ||
            !added.contains(verified) ||
            _closed ||
            !running ||
            generation != _discoveryGeneration ||
            store.config.mode != 'lan') {
          return;
        }
        final index = store.config.peers.indexOf(peer);
        if (index < 0) return; // Removal/re-pairing during verification wins.
        final addresses = orderedAddresses([
          verified,
          ...peer.addresses.where(
            (a) => isTailscaleAddress(a) || device.addresses.contains(a),
          ),
        ]).take(16).toList();
        store.config.peers[index] = Peer(
          addresses.first,
          peer.key,
          id: peer.id,
          name: peer.name,
          addresses: addresses,
        );
        await store.saveConfig();
        if (!_closed && generation == _discoveryGeneration) {
          notifyListeners();
          await onRediscovered?.call();
        }
      } catch (error) {
        if (!_closed) onError(error);
      }
    }();
    _rediscoveries[device.id] = work;
    try {
      await work;
    } finally {
      _rediscoveries.remove(device.id);
    }
  }

  List<int> _announcement(String type) => utf8.encode(
    jsonEncode({'allium': 1, 'type': type, 'device': self!.toJson()}),
  );
  void _announce() {
    if (self == null) return;
    for (final socket in _sockets.skip(1)) {
      try {
        socket.send(
          _announcement('hello'),
          InternetAddress('255.255.255.255'),
          discoveryPort,
        );
      } on SocketException {
        /* Retry at the next heartbeat. */
      }
    }
  }

  String _secret() =>
      base64Url.encode(List.generate(24, (_) => Random.secure().nextInt(256)));
  void _ready() {
    if (self == null || !running || _closed) {
      throw const FormatException('LAN pairing is unavailable');
    }
    if (store.config.peers.length >= 64) {
      throw const FormatException('Too many peers');
    }
  }

  Map<String, dynamic> _object(dynamic value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid pairing request');
    }
    return value;
  }

  String _token(dynamic value) {
    if (value is! String || !RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(value)) {
      throw const FormatException('Invalid pairing token');
    }
    return value;
  }

  Future<void> handle(HttpRequest request) async {
    if (request.method != 'POST') {
      request.response.statusCode = HttpStatus.methodNotAllowed;
      return;
    }
    final data = _object(
      jsonDecode(utf8.decode(await readLimited(request, 16384))),
    );
    final route = request.uri.path;
    Map<String, dynamic> result;
    if (route == '/v1/pair/qr') {
      _ready();
      if (request.headers.value(HttpHeaders.authorizationHeader) !=
          'Bearer ${store.config.key}') {
        request.response.statusCode = HttpStatus.unauthorized;
        return;
      }
      final peer = DeviceInfo.fromJson(data['device']);
      await _save(peer, data['key']);
      result = {'device': self!.toJson(), 'key': store.config.key};
    } else if (route == '/v1/pair/request') {
      _ready();
      _expireSession();
      if (busy) {
        request.response.statusCode = HttpStatus.conflict;
        return;
      }
      final peer = DeviceInfo.fromJson(data['device']);
      if (peer.id == store.deviceId) {
        throw const FormatException('This is your device');
      }
      final token = _token(data['token']);
      _session = PairingSession(
        peer,
        token,
        _secret(),
        true,
        clock().add(pairingLifetime),
      );
      result = {'device': self!.toJson(), 'nonce': _session!.nonce};
      notifyListeners();
    } else {
      final session = _session;
      final token = _token(data['token']), nonce = _token(data['nonce']);
      if (session == null ||
          !session.incoming ||
          session.token != token ||
          session.nonce != nonce ||
          !clock().isBefore(session.expires)) {
        request.response.statusCode = HttpStatus.notFound;
        return;
      }
      if (route == '/v1/pair/status') {
        result = {
          'state': session.allowed ? 'allowed' : 'pending',
          if (session.allowed) 'key': store.config.key,
        };
      } else if (route == '/v1/pair/complete' && session.allowed) {
        await _save(session.peer, data['key']);
        session.complete = true;
        result = {'device': self!.toJson(), 'key': store.config.key};
        notifyListeners();
      } else if (route == '/v1/pair/cancel') {
        _session = null;
        result = {};
        notifyListeners();
      } else {
        request.response.statusCode = HttpStatus.forbidden;
        return;
      }
    }
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(result));
  }

  Future<void> _save(DeviceInfo device, dynamic key) async {
    if (device.id == store.deviceId || key is! String) {
      throw const FormatException('Invalid peer');
    }
    final peer = device.toPeer(key);
    final peers = store.config.peers;
    final existing = peers.indexWhere(
      (p) => p.id == peer.id || p.addresses.any(peer.addresses.contains),
    );
    if (existing < 0 && peers.length >= 64) {
      throw const FormatException('Too many peers');
    }
    if (existing < 0) {
      peers.add(peer);
    } else {
      peers[existing] = peer;
    }
    await store.saveConfig();
    _nearby.remove(device.id);
    notifyListeners();
  }

  Future<Map<String, dynamic>> _post(
    DeviceInfo device,
    String route,
    Map<String, dynamic> body, {
    String? key,
  }) async {
    Object? lastError;
    for (final address in device.addresses) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 2);
      try {
        final request = await client
            .postUrl(Uri.parse('$address/v1/pair/$route'))
            .timeout(const Duration(seconds: 3));
        request.followRedirects = false;
        request.headers.contentType = ContentType.json;
        if (key != null) {
          request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
        }
        request.write(jsonEncode(body));
        final response = await request.close().timeout(
          const Duration(seconds: 5),
        );
        final bytes = await readLimited(response, 16384);
        if (response.statusCode != HttpStatus.ok) {
          throw FormatException(
            response.statusCode == 409
                ? 'Device is busy'
                : 'Pairing ended (${response.statusCode})',
          );
        }
        return _object(jsonDecode(utf8.decode(bytes)));
      } on FormatException {
        rethrow;
      } catch (error) {
        lastError = error;
      } finally {
        client.close(force: true);
      }
    }
    throw HttpException('Device unreachable: ${lastError.runtimeType}');
  }

  Future<void> pair(DeviceInfo device) async {
    _ready();
    if (busy || device.id == store.deviceId) return;
    final attempt = ++_attempt;
    _connecting = true;
    notifyListeners();
    final token = _secret();
    PairingSession? session;
    try {
      final response = await _post(device, 'request', {
        'device': self!.toJson(),
        'token': token,
      });
      final remote = DeviceInfo.fromJson(response['device']);
      if (remote.id != device.id) {
        throw const FormatException('Device identity changed');
      }
      session = PairingSession(
        remote,
        token,
        _token(response['nonce']),
        false,
        clock().add(pairingLifetime),
      );
      if (_attempt != attempt || _closed) {
        await _post(remote, 'cancel', {'token': token, 'nonce': session.nonce});
        return;
      }
      _session = session;
      _connecting = false;
      notifyListeners();
      final credentials = {'token': token, 'nonce': session.nonce};
      while (_session == session && clock().isBefore(session.expires)) {
        final status = await _post(remote, 'status', credentials);
        if (_session != session) return;
        if (status['state'] == 'allowed') {
          if (status['key'] is! String ||
              !pairingKeyPattern.hasMatch(status['key'])) {
            throw const FormatException('Invalid peer key');
          }
          final done = await _post(remote, 'complete', {
            ...credentials,
            'key': store.config.key,
          });
          if (done['key'] != status['key']) {
            throw const FormatException('Device key changed');
          }
          await _save(remote, done['key']);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      if (_session == session) throw const FormatException('Pairing expired');
    } catch (_) {
      if (_attempt == attempt) rethrow;
    } finally {
      if (_attempt == attempt) {
        _session = null;
        _connecting = false;
        notifyListeners();
      }
    }
  }

  void allow() {
    final session = pending;
    if (session == null ||
        !session.incoming ||
        !clock().isBefore(session.expires)) {
      return;
    }
    session.allowed = true;
    notifyListeners();
  }

  Future<void> reject() => cancel();
  Future<void> cancel() async {
    final session = pending;
    _attempt++;
    _session = null;
    _connecting = false;
    if (!_closed) notifyListeners();
    if (session != null && !session.incoming) {
      try {
        await _post(session.peer, 'cancel', {
          'token': session.token,
          'nonce': session.nonce,
        });
      } catch (_) {
        /* The remote request expires even if cancellation cannot arrive. */
      }
    }
  }

  Future<void> connectQr(String value) async {
    _ready();
    if (busy) throw const FormatException('Pairing in progress');
    final (device, key) = decodePairingQr(value);
    if (device.id == store.deviceId) {
      throw const FormatException('This is your device');
    }
    _connecting = true;
    notifyListeners();
    try {
      final response = await _post(device, 'qr', {
        'device': self!.toJson(),
        'key': store.config.key,
      }, key: key);
      final remote = DeviceInfo.fromJson(response['device']);
      if (remote.id != device.id || response['key'] != key) {
        throw const FormatException('Device identity changed');
      }
      await _save(remote, key);
    } finally {
      _connecting = false;
      if (!_closed) notifyListeners();
    }
  }

  Future<void> close() async {
    await stop();
    _closed = true;
    await Future.wait(_rediscoveries.values.toList());
    dispose();
  }
}
