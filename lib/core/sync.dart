import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'model.dart';
import 'store.dart';

const maxMetadataBytes = 32 * 1024 * 1024;

enum PeerConnectionState { waiting, syncing, synced, offline }

class PeerConnectionStatus {
  const PeerConnectionStatus({
    this.state = PeerConnectionState.waiting,
    this.address,
    this.lastSynced,
    this.reason,
  });
  final PeerConnectionState state;
  final String? address, reason;
  final DateTime? lastSynced;
  int? get _syncedMinute => lastSynced == null
      ? null
      : lastSynced!.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute;
}

class _PeerConnection {
  _PeerConnection(this.peer, this.address);
  final Peer peer;
  final String address;
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 3)
    ..idleTimeout = const Duration(seconds: 2);
  late List<CardRecord> incoming;

  Future<List<int>> request(
    String method,
    String path, {
    List<int>? body,
    int limit = maxMetadataBytes,
  }) async {
    final req = await client
        .openUrl(method, Uri.parse('$address$path'))
        .timeout(const Duration(seconds: 4));
    req.followRedirects = false; // Never forward credentials to redirects.
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${peer.key}');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.contentLength = body.length;
      req.add(body);
    }
    final res = await req.close().timeout(const Duration(seconds: 5));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
        res.statusCode == 401 ? 'Key rejected' : 'HTTP ${res.statusCode}',
      );
    }
    return readLimited(res, limit).timeout(const Duration(seconds: 10));
  }

  void close() => client.close(force: true);
}

class PeerSync extends ChangeNotifier {
  PeerSync(this.store, {DateTime Function()? clock})
    : clock = clock ?? DateTime.now;
  final CardStore store;
  final DateTime Function() clock;
  HttpServer? _server;
  bool _busy = false, _closed = false;
  final Map<String, String> errors = {};
  final Map<String, PeerConnectionStatus> _statuses = {};
  final Set<_PeerConnection> _connections = {};
  Future<void> Function(HttpRequest)? pairingHandler;
  int get port => _server!.port;
  String _peerId(Peer peer) => peer.id ?? peer.address;
  PeerConnectionStatus statusFor(Peer peer) =>
      _statuses[_peerId(peer)] ?? const PeerConnectionStatus();

  void _status(Peer peer, PeerConnectionStatus status) {
    if (_closed) return;
    final previous = statusFor(peer);
    _statuses[_peerId(peer)] = status;
    if (previous.state != status.state ||
        previous.address != status.address ||
        previous.reason != status.reason ||
        previous._syncedMinute != status._syncedMinute) {
      notifyListeners();
    }
  }

  String _reason(Object error) => switch (error) {
    TimeoutException() => 'Timed out',
    SocketException() => 'Unreachable',
    HttpException() => error.message,
    FormatException() => 'Invalid response',
    _ => 'Sync failed',
  };

  Future<_PeerConnection> _connect(Peer peer) {
    if (_closed) return Future.error(StateError('Sync closed'));
    final result = Completer<_PeerConnection>();
    final candidates = peer.addresses
        .map((a) => _PeerConnection(peer, a))
        .toList();
    _connections.addAll(candidates);
    var remaining = candidates.length;
    for (final connection in candidates) {
      unawaited(() async {
        try {
          connection.incoming = decodeRecords(
            await connection.request('GET', '/v1/records'),
          );
          if (result.isCompleted) {
            connection.close();
            _connections.remove(connection);
            return;
          }
          // Only the winner may exchange data; cancel stalled/failed alternatives.
          for (final other in candidates) {
            if (other != connection) {
              other.close();
              _connections.remove(other);
            }
          }
          result.complete(connection);
        } catch (error, stack) {
          connection.close();
          _connections.remove(connection);
          if (--remaining == 0 && !result.isCompleted) {
            result.completeError(error, stack);
          }
        }
      }());
    }
    return result.future;
  }

  /// A valid authenticated response, not an untrusted UDP packet, proves reachability.
  Future<String?> verifyPeer(Peer peer) async {
    _PeerConnection? connection;
    try {
      connection = await _connect(peer);
      return connection.address;
    } catch (_) {
      return null;
    } finally {
      connection?.close();
      _connections.remove(connection);
    }
  }

  Future<void> start({InternetAddress? address, int? port}) async {
    try {
      _server = await HttpServer.bind(
        address ?? InternetAddress.anyIPv4,
        port ?? 9527,
      );
    } on SocketException {
      if (port != null) rethrow;
      _server = await HttpServer.bind(address ?? InternetAddress.anyIPv4, 0);
    }
    _server!.listen((request) {
      unawaited(_serve(request));
    });
  }

  Future<void> _serve(HttpRequest request) async {
    try {
      if (request.uri.path.startsWith('/v1/pair/') && pairingHandler != null) {
        await pairingHandler!(request);
      } else if (request.headers.value(HttpHeaders.authorizationHeader) !=
          'Bearer ${store.config.key}') {
        request.response.statusCode = HttpStatus.unauthorized;
      } else if (request.uri.path == '/v1/records' && request.method == 'GET') {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode(store.records.map((r) => r.toJson()).toList()),
        );
      } else if (request.uri.path == '/v1/records' &&
          request.method == 'POST') {
        final records = decodeRecords(
          await readLimited(request, maxMetadataBytes),
        );
        await store.merge(records);
        request.response.statusCode = HttpStatus.noContent;
      } else if (request.method == 'PUT' &&
          request.uri.path.startsWith('/v1/images/')) {
        final name = request.uri.path.substring('/v1/images/'.length);
        if (!imagePattern.hasMatch(name)) {
          throw const FormatException('Invalid image name');
        }
        await store.putImage(name, await readLimited(request, maxImageBytes));
        request.response.statusCode = HttpStatus.noContent;
      } else if (request.method == 'GET' &&
          request.uri.path.startsWith('/v1/images/')) {
        final name = request.uri.path.substring('/v1/images/'.length);
        final file = store.imageFile(name);
        // Only blobs referenced by a live record are exposed.
        if (!store.cards.any((c) => c.image == name) || !await file.exists()) {
          request.response.statusCode = HttpStatus.notFound;
        } else {
          request.response.headers.contentType = ContentType.binary;
          await request.response.addStream(file.openRead());
        }
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
    } on FormatException {
      request.response.statusCode = HttpStatus.badRequest;
    } on RangeError {
      request.response.statusCode = HttpStatus.requestEntityTooLarge;
    } catch (_) {
      request.response.statusCode = HttpStatus.internalServerError;
    } finally {
      try {
        await request.response.close();
      } catch (_) {
        /* Client disconnected. */
      }
    }
  }

  Future<void> sync() async {
    if (_busy || _closed || store.config.mode != 'lan') return;
    _busy = true;
    final peers = store.config.peers.toList();
    final ids = peers.map(_peerId).toSet();
    _statuses.removeWhere((id, _) => !ids.contains(id));
    errors.removeWhere((address, _) => !peers.any((p) => p.address == address));
    try {
      await Future.wait(peers.map(_syncPeer));
    } finally {
      _busy = false;
    }
  }

  Future<void> _syncPeer(Peer peer) async {
    final previous = statusFor(peer);
    if (previous.state == PeerConnectionState.waiting) {
      _status(
        peer,
        const PeerConnectionStatus(state: PeerConnectionState.syncing),
      );
    }
    _PeerConnection? connection;
    try {
      connection = await _connect(peer);
      final incoming = connection.incoming;
      final request = connection.request;
      for (final card in incoming) {
        if (card.deleted || card.expired(store.clock()) || card.image == null) {
          continue;
        }
        final old = store.records.where((r) => r.id == card.id).firstOrNull;
        if (old != null && winner(old, card).deleted) continue;
        if (!await store.imageFile(card.image!).exists()) {
          await store.putImage(
            card.image!,
            await request(
              'GET',
              '/v1/images/${card.image}',
              limit: maxImageBytes,
            ),
          );
        }
      }
      await store.merge(incoming);
      final remoteImages = incoming
          .where((c) => !c.deleted)
          .map((c) => c.image)
          .toSet();
      for (final card in store.cards) {
        if (card.image != null &&
            !remoteImages.contains(card.image) &&
            await store.imageFile(card.image!).exists()) {
          await request(
            'PUT',
            '/v1/images/${card.image}',
            body: await store.imageFile(card.image!).readAsBytes(),
          );
        }
      }
      await request(
        'POST',
        '/v1/records',
        body: utf8.encode(
          jsonEncode(store.records.map((r) => r.toJson()).toList()),
        ),
      );
      errors.remove(peer.address);
      _status(
        peer,
        PeerConnectionStatus(
          state: PeerConnectionState.synced,
          address: connection.address,
          lastSynced: clock(),
        ),
      );
    } catch (error) {
      // A sleeping peer is expected; keep local content and retry independently.
      final reason = _reason(error);
      errors[peer.address] = reason;
      _status(
        peer,
        PeerConnectionStatus(
          state: PeerConnectionState.offline,
          lastSynced: previous.lastSynced,
          reason: reason,
        ),
      );
    } finally {
      connection?.close();
      _connections.remove(connection);
    }
  }

  Future<void> close() async {
    _closed = true;
    for (final connection in _connections.toList()) {
      connection.close();
    }
    _connections.clear();
    await _server?.close(force: true);
    dispose();
  }
}

Future<List<int>> readLimited(Stream<List<int>> stream, int limit) async {
  final bytes = <int>[];
  await for (final chunk in stream.timeout(const Duration(seconds: 10))) {
    if (bytes.length + chunk.length > limit) {
      throw RangeError('Request too large');
    }
    bytes.addAll(chunk);
  }
  return bytes;
}

List<CardRecord> decodeRecords(List<int> bytes) {
  final value = jsonDecode(utf8.decode(bytes));
  if (value is! List || value.length > 10000) {
    throw const FormatException('Invalid record list');
  }
  return value.map(CardRecord.fromJson).toList();
}

/// Same JSON records and original images, over a filesystem or Android SAF tree.
abstract class SyncFolder {
  Future<List<String>> list(String subdirectory);
  Future<List<int>?> read(String relativePath);
  Future<void> write(String relativePath, List<int> bytes);
  Future<void> delete(String relativePath);
}

class DirectorySyncFolder implements SyncFolder {
  DirectorySyncFolder(this.directory);
  final Directory directory;
  @override
  Future<List<String>> list(String subdirectory) async {
    final dir = Directory('${directory.path}/$subdirectory');
    await dir.create(recursive: true);
    return dir
        .list(followLinks: false)
        .where((e) => e is File)
        .map((e) => e.uri.pathSegments.last)
        .toList();
  }

  @override
  Future<List<int>?> read(String relativePath) async {
    final file = File('${directory.path}/$relativePath');
    if (!await file.exists()) return null;
    if (await file.length() > maxMetadataBytes) {
      throw RangeError('File too large');
    }
    return file.readAsBytes();
  }

  @override
  Future<void> write(String relativePath, List<int> bytes) =>
      atomicWrite(File('${directory.path}/$relativePath'), bytes);

  @override
  Future<void> delete(String relativePath) async {
    final file = File('${directory.path}/$relativePath');
    if (await file.exists()) await file.delete();
  }
}

Future<void> syncFolder(CardStore store, SyncFolder folder) async {
  final incoming = <CardRecord>[];
  for (final name in await folder.list('cards')) {
    if (!name.endsWith('.json') ||
        !idPattern.hasMatch(name.substring(0, name.length - 5))) {
      continue;
    }
    try {
      final bytes = await folder.read('cards/$name');
      if (bytes == null) continue;
      final card = CardRecord.fromJson(jsonDecode(utf8.decode(bytes)));
      if ('${card.id}.json' != name) continue;
      if (card.expired(store.clock())) {
        // Expired records (and tombstones) are purged from the shared folder.
        await folder.delete('cards/$name');
        continue;
      }
      if (!card.deleted &&
          !card.expired(store.clock()) &&
          card.image != null &&
          !await store.imageFile(card.image!).exists()) {
        final image = await folder.read('images/${card.image}');
        // Metadata can precede the original image during a Syncthing transfer.
        if (image != null) await store.putImage(card.image!, image);
      }
      incoming.add(card);
    } on FormatException {
      // Leave partial/conflict JSON untouched; retry on the next scan.
    }
  }
  await store.merge(incoming);
  // Preserve other devices' settings without adopting them on this device.
  final configBytes = await folder.read('config.json');
  Map<String, dynamic> config = {};
  if (configBytes != null) {
    config = Map<String, dynamic>.from(jsonDecode(utf8.decode(configBytes)));
  }
  config[store.deviceId] = store.config.toJson();
  final ownConfig = File('${store.directory.path}/config.json');
  await atomicWrite(ownConfig, utf8.encode(jsonEncode(config)));
  await folder.write('config.json', utf8.encode(jsonEncode(config)));
  for (final card in store.records) {
    if (!card.deleted &&
        card.image != null &&
        await store.imageFile(card.image!).exists()) {
      if (await folder.read('images/${card.image}') == null) {
        await folder.write(
          'images/${card.image}',
          await store.imageFile(card.image!).readAsBytes(),
        );
      }
    }
    if (card.expired(store.clock())) continue;
    await folder.write('cards/${card.id}.json', utf8.encode(card.canonical));
  }
}
