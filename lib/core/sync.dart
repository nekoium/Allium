import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'model.dart';
import 'store.dart';

const maxMetadataBytes = 32 * 1024 * 1024;
const _filesCapability = 'x-allium-files';
const _large = 'x-allium-large-files';
const _wanted = 'x-allium-want-file';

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
  bool supportsFiles = false, supportsLarge = false;
  String? wanted;

  Future<HttpClientRequest> _open(String method, String path) async {
    final req = await client
        .openUrl(method, Uri.parse('$address$path'))
        .timeout(const Duration(seconds: 4));
    req.followRedirects = false; // Never forward credentials to redirects.
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${peer.key}');
    req.headers.set(_filesCapability, '1');
    req.headers.set(_large, '1');
    return req;
  }

  Future<HttpClientResponse> _response(HttpClientRequest req) async {
    final res = await req.close().timeout(const Duration(seconds: 5));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
        res.statusCode == 401 ? 'Key rejected' : 'HTTP ${res.statusCode}',
      );
    }
    return res;
  }

  Future<HttpClientResponse?> downloadFile(String name, {int? size}) async {
    final req = await _open('GET', '/v1/files/$name');
    final res = await req.close().timeout(const Duration(seconds: 5));
    if (res.statusCode == HttpStatus.notFound) {
      await res.drain<void>().timeout(const Duration(seconds: 5));
      return null;
    }
    if (res.statusCode != HttpStatus.ok ||
        (size != null
            ? res.contentLength != size
            : res.contentLength > maxFileBytes)) {
      throw const FormatException('Invalid file response');
    }
    return res;
  }

  Future<void> uploadFile(String name, File file, {int? size}) async {
    final length = await file.length();
    if (size == null ? length > maxFileBytes : length != size) {
      throw const FormatException('Unexpected file size');
    }
    final req = await _open('PUT', '/v1/files/$name');
    req.contentLength = length;
    await req
        .addStream(file.openRead())
        .timeout(
          req.contentLength > maxFileBytes
              ? const Duration(minutes: 30)
              : const Duration(seconds: 30),
        );
    await (await _response(req))
        .drain<void>()
        .timeout(const Duration(seconds: 5));
  }

  Future<List<int>> request(
    String method,
    String path, {
    List<int>? body,
    int limit = maxMetadataBytes,
  }) async {
    final req = await _open(method, path);
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.contentLength = body.length;
      req.add(body);
    }
    final res = await _response(req);
    if (method == 'GET' && path == '/v1/records') {
      supportsFiles = res.headers.value(_filesCapability) == '1';
      supportsLarge = supportsFiles && res.headers.value(_large) == '1';
    } else if (method == 'POST' && supportsLarge) {
      wanted = res.headers.value(_wanted);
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
  int _fileUploads = 0;
  // Independent sockets keep the two-second record exchange free during a transfer.
  final _receiving = <String, Future<void>>{};
  final _sending = <(String, String), Future<void>>{};
  final _abort = <String, void Function()>{};
  final _progress = <String, int>{};
  int? progress(String name) => _progress[name];

  Future<void> cancel(String name) async {
    _abort[name]?.call();
    await store.setCancelled(name, true);
  }

  bool _want(CardRecord card) =>
      !_closed &&
      store.pending(card) &&
      !store.cancelled(card.file!) &&
      !_receiving.containsKey(card.file) &&
      _receiving.length < 2;

  Future<void> _receive(
    CardRecord card,
    Future<Stream<List<int>>?> Function() open, [
    void Function()? abort,
  ]) {
    final name = card.file!;
    var stopped = false;
    _abort[name] = () {
      stopped = true;
      abort?.call();
    };
    final timer = Stopwatch()..start();
    _progress[name] = 0;
    final task = () async {
      try {
        final stream = await open();
        if (stream == null || stopped) return;
        await store.receiveLarge(
          card,
          stream,
          (count) {
            if (_closed || stopped) return;
            _progress[name] = count;
            if (timer.elapsedMilliseconds >= 150) {
              timer.reset();
              notifyListeners();
            }
          },
          () =>
              stopped ||
              _closed ||
              store.cancelled(name) ||
              !store.stillNeeded(card),
        );
      } finally {
        _abort.remove(name);
        _receiving.remove(name);
        _progress.remove(name);
        if (!_closed) notifyListeners();
      }
    }();
    _receiving[name] = task;
    return task;
  }

  void _pull(_PeerConnection peer, CardRecord card) {
    if (!_want(card)) return;
    final transfer = _PeerConnection(peer.peer, peer.address);
    unawaited(
      _receive(
            card,
            () => transfer.downloadFile(card.file!, size: card.size),
            transfer.close,
          )
          .catchError((Object _) {
            /* Next record exchange restarts from zero. */
          })
          .whenComplete(transfer.close),
    );
  }

  void _push(_PeerConnection peer, String name) {
    final key = (_peerId(peer.peer), name);
    if (_closed || _sending.containsKey(key) || _sending.length >= 2) {
      return;
    }
    final card = store.cards
        .where((c) => c.file == name && c.size != null && !store.pending(c))
        .firstOrNull;
    if (card == null) return;
    final transfer = _PeerConnection(peer.peer, peer.address);
    _connections.add(transfer);
    _sending[key] = transfer
        .uploadFile(name, store.attachmentFile(name), size: card.size)
        .catchError((Object _) {
          // The receiver may cancel, or start a simultaneous pull.
        })
        .whenComplete(() {
          transfer.close();
          _connections.remove(transfer);
          _sending.remove(key);
        });
  }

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
        request.response.headers.set(_filesCapability, '1');
        request.response.headers.set(_large, '1');
        final large = request.headers.value(_large) == '1';
        final files = request.headers.value(_filesCapability) == '1';
        final records = <CardRecord>[];
        for (final record in store.records) {
          if (record.size != null && (!large || store.pending(record))) {
            continue;
          }
          if (record.kind != 'file' ||
              (files &&
                  (record.file == null ||
                      !record.expired(store.clock()) &&
                          await store.attachmentFile(record.file!).exists()))) {
            records.add(record);
          }
        }
        request.response.write(
          jsonEncode(records.map((r) => r.toJson()).toList()),
        );
      } else if (request.uri.path == '/v1/records' &&
          request.method == 'POST') {
        final records = decodeRecords(
          await readLimited(request, maxMetadataBytes),
        );
        final ready = <CardRecord>[];
        for (final card in records) {
          if (card.size != null) {
            if (request.headers.value(_large) == '1') ready.add(card);
          } else if (card.file == null ||
              await store.attachmentFile(card.file!).exists()) {
            ready.add(card);
          }
        }
        await store.merge(ready);
        final offered = ready
            .where((c) => c.size != null)
            .map((c) => c.file)
            .toSet();
        for (final card in store.cards) {
          if (offered.contains(card.file) && _want(card)) {
            request.response.headers.set(_wanted, card.file!);
            break;
          }
        }
        request.response.statusCode = HttpStatus.noContent;
      } else if (request.uri.path.startsWith('/v1/files/')) {
        final name = request.uri.path.substring('/v1/files/'.length);
        final file = store.attachmentFile(name);
        if (request.method == 'PUT') {
          if (request.contentLength > maxFileBytes) {
            final card = store.cards
                .where((c) => c.file == name && c.size == request.contentLength)
                .firstOrNull;
            if (request.headers.value(_large) != '1' || card == null) {
              throw RangeError('Request too large');
            }
            if (!_want(card)) {
              request.response.statusCode = HttpStatus.conflict;
              return;
            }
            // Cancelling the input subscription closes this dedicated upload.
            request.response.persistentConnection = false;
            await _receive(card, () async => request);
            request.response.statusCode = HttpStatus.noContent;
            return;
          }
          if (_fileUploads >= 4) {
            request.response.statusCode = HttpStatus.serviceUnavailable;
            return;
          }
          _fileUploads++;
          try {
            await store.putAttachment(name, request);
            request.response.statusCode = HttpStatus.noContent;
          } finally {
            _fileUploads--;
          }
        } else if (request.method == 'GET' &&
            store.cards.any((c) => c.file == name && !store.pending(c)) &&
            await file.exists()) {
          request.response.headers.contentType = ContentType.binary;
          final length = await file.length();
          if (length > maxFileBytes &&
              (request.headers.value(_large) != '1' ||
                  length > maxLanFileBytes)) {
            throw RangeError('Unsupported size');
          }
          request.response.contentLength = length;
          try {
            await request.response.addStream(file.openRead());
          } catch (_) {
            /* Receiver disconnected. Headers already sent. */
          }
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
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
      final missing = <String>{};
      for (final card in incoming) {
        if (card.deleted || card.expired(store.clock())) continue;
        final old = store.records.where((r) => r.id == card.id).firstOrNull;
        if (old != null && winner(old, card).deleted) continue;
        if (card.size != null) {
          if (!connection.supportsLarge) missing.add(card.id);
          continue;
        }
        if (card.file case final name?) {
          if (!await store.attachmentFile(name).exists()) {
            final stream = await connection.downloadFile(name);
            if (stream == null) {
              missing.add(card.id);
            } else {
              await store.putAttachment(name, stream);
            }
          }
        }
        if (card.image != null &&
            !await store.imageFile(card.image!).exists()) {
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
      await store.merge(incoming.where((card) => !missing.contains(card.id)));
      final supportsLarge = connection.supportsLarge;
      if (supportsLarge) {
        final offered = incoming
            .where((c) => c.size != null)
            .map((c) => c.file)
            .toSet();
        for (final card in store.cards) {
          if (offered.contains(card.file)) _pull(connection, card);
        }
      }
      final supportsFiles = connection.supportsFiles;
      final remoteImages = incoming
          .where((c) => !c.deleted)
          .map((c) => c.image)
          .toSet();
      final remoteFiles = incoming.map((c) => c.file).nonNulls.toSet();
      for (final card in store.cards) {
        if (card.size != null) continue;
        if (supportsFiles && card.file != null && remoteFiles.add(card.file!)) {
          final file = store.attachmentFile(card.file!);
          if (await file.exists()) {
            await connection.uploadFile(card.file!, file);
          }
        }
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
          jsonEncode(
            store.records
                .where(
                  (r) => r.size == null
                      ? supportsFiles || r.kind != 'file'
                      : supportsLarge && !store.pending(r),
                )
                .map((r) => r.toJson())
                .toList(),
          ),
        ),
      );
      if (connection.wanted case final name?) _push(connection, name);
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
    for (final stop in _abort.values.toList()) {
      stop();
    }
    await _server?.close(force: true);
    await Future.wait([
      ..._sending.values,
      ..._receiving.values.map((f) => f.catchError((Object _) {})),
    ]);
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
  Future<Stream<List<int>>?> readAttachment(String name);
  Future<void> writeAttachment(String name, File source);
  Future<void> pruneAttachments(Set<String> retained);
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

  File _attachment(String name) => File('${directory.path}/files/$name');

  @override
  Future<Stream<List<int>>?> readAttachment(String name) async {
    final file = _attachment(name);
    return await file.exists() ? file.openRead() : null;
  }

  @override
  Future<void> writeAttachment(String name, File source) async {
    final file = _attachment(name);
    if (await file.exists()) return;
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.${const Uuid().v4()}.tmp');
    try {
      await source.copy(temp.path);
      try {
        await temp.rename(file.path);
      } on FileSystemException {
        if (!await file.exists()) rethrow;
      }
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  @override
  Future<void> pruneAttachments(Set<String> retained) async {
    for (final name in await list('files')) {
      if (!filePattern.hasMatch(name) || retained.contains(name)) continue;
      final file = _attachment(name);
      try {
        if (DateTime.now().difference(await file.lastModified()).inMinutes >=
            5) {
          await file.delete();
        }
      } on PathNotFoundException {
        // A concurrent sync already removed it.
      }
    }
  }
}

Future<void> syncFolder(CardStore store, SyncFolder folder) async {
  final incoming = <CardRecord>[];
  final retained = <String>{};
  for (final name in await folder.list('cards')) {
    if (!name.endsWith('.json') ||
        !idPattern.hasMatch(name.substring(0, name.length - 5))) {
      continue;
    }
    try {
      final bytes = await folder.read('cards/$name');
      if (bytes == null) continue;
      final card = CardRecord.fromJson(jsonDecode(utf8.decode(bytes)));
      if ('${card.id}.json' != name || card.size != null) continue;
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
      if (card.file case final name?) {
        retained.add(name);
        if (!await store.attachmentFile(name).exists()) {
          final stream = await folder.readAttachment(name);
          if (stream == null) continue;
          await store.putAttachment(name, stream);
        }
      }
      incoming.add(card);
    } on RangeError {
      // Oversized attachments are never imported.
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
    if (card.expired(store.clock()) || card.size != null) continue;
    if (card.file case final name?) {
      final file = store.attachmentFile(name);
      if (!await file.exists()) continue;
      retained.add(name);
      if (await file.length() > maxFileBytes) continue;
      await folder.writeAttachment(name, file);
    }
    await folder.write('cards/${card.id}.json', utf8.encode(card.canonical));
  }
  await folder.pruneAttachments(retained);
}
