import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'identity.dart';
import 'model.dart';
import 'space.dart';
import 'store.dart';

const maxMetadataBytes = 32 * 1024 * 1024;
const _filesCapability = 'x-allium-files';
const _large = 'x-allium-large-files';
const _wanted = 'x-allium-want-file';
const _resume = 'x-allium-resume';
const _offset = 'x-allium-offset';
const _written = 'x-allium-written';
const _sendOnly = 'x-allium-send-only';
const _legacyLimit =
    128 * 1024 * 1024; // v0.2.1 rejects the entire list above this.

String _range(int offset, int size) => 'bytes $offset-${size - 1}/$size';

// An OS or tunnel can buffer enough bytes to block a flush while the receiver
// is still writing. Only a strictly increasing, authenticated count can renew it.
Future<T> _untilIdle<T>(
  Future<T> operation,
  Duration gap,
  ValueListenable<int>? written,
) async {
  var last = written?.value;
  while (true) {
    try {
      return await operation.timeout(gap);
    } on TimeoutException {
      if (written == null || written.value == last) rethrow;
      last = written.value;
    }
  }
}

// Flush with backpressure. A healthy stream never has an overall deadline.
Future<void> _sendBytes(
  IOSink sink,
  File file,
  int offset, [
  void Function(int)? activity,
  ValueListenable<int>? written,
]) async {
  const gap = Duration(seconds: 30);
  final bytes = file.openRead(offset);
  if (sink is HttpResponse) {
    // Response flushes can succeed after a disconnect. Bind the source to
    // this response so socket cancellation and backpressure reach its reader.
    void refresh() => sink.deadline = gap;
    refresh();
    written?.addListener(refresh);
    try {
      await sink.addStream(
        bytes.map((chunk) {
          sink.deadline = gap;
          activity?.call(offset += chunk.length);
          return chunk;
        }),
      );
    } finally {
      written?.removeListener(refresh);
      sink.deadline = null;
    }
    return;
  }
  await for (final chunk in bytes.timeout(gap)) {
    sink.add(chunk);
    await _untilIdle(sink.flush(), gap, written);
    activity?.call(offset += chunk.length);
  }
}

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
  late final client = pinnedClient(peer.pin)
    ..connectionTimeout = const Duration(seconds: 3)
    ..idleTimeout = const Duration(seconds: 2);
  late List<CardRecord> incoming;
  bool supportsFiles = false, supportsLarge = false;
  bool resumable = false, transferring = false;
  bool offerOnly = false, minimalAck = false;
  int offset = 0;
  bool accepts(int size) =>
      supportsLarge && (resumable || size <= _legacyLimit);
  String? wanted;
  final written = <String, int>{};

  Future<HttpClientRequest> _open(String method, String path) async {
    // Legacy file and image requests can share the record-exchange socket.
    transferring =
        path.startsWith('/v1/files/') || path.startsWith('/v1/images/');
    final req = await client
        .openUrl(method, Uri.parse('$address$path'))
        .timeout(const Duration(seconds: 4));
    req.followRedirects = false; // Never forward credentials to redirects.
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${peer.key}');
    req.headers.set(_filesCapability, '1');
    req.headers.set(_large, '1');
    req.headers.set(_resume, '1');
    return req;
  }

  Future<HttpClientResponse> _response(
    HttpClientRequest req, [
    ValueListenable<int>? progress,
  ]) async {
    final res = await _untilIdle(
      req.close(),
      Duration(seconds: progress == null ? 5 : 30),
      progress,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
        res.statusCode == 401 ? 'Key rejected' : 'HTTP ${res.statusCode}',
      );
    }
    return res;
  }

  Future<HttpClientResponse?> downloadFile(
    String name, {
    int? size,
    int offset = 0,
  }) async {
    final req = await _open('GET', '/v1/files/$name');
    if (offset > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
    final res = await req.close().timeout(const Duration(seconds: 5));
    if (res.statusCode == HttpStatus.notFound) {
      await res.drain<void>().timeout(const Duration(seconds: 5));
      return null;
    }
    if (res.statusCode !=
            (offset > 0 ? HttpStatus.partialContent : HttpStatus.ok) ||
        (offset > 0 &&
            res.headers.value(HttpHeaders.contentRangeHeader) !=
                _range(offset, size!)) ||
        (size != null
            ? res.contentLength != size - offset
            : res.contentLength > maxFileBytes)) {
      throw const FormatException('Invalid file response');
    }
    return res;
  }

  Future<void> uploadFile(
    String name,
    File file, {
    int? size,
    int offset = 0,
    SendScope? scope,
  }) async {
    final length = await file.length();
    if (size == null ? length > maxFileBytes : length != size) {
      throw const FormatException('Unexpected file size');
    }
    final req = await _open('PUT', '/v1/files/$name');
    req.contentLength = length - offset;
    if (offset > 0) {
      req.headers.set(HttpHeaders.contentRangeHeader, _range(offset, length));
    }
    final progress = scope?.watch(peer.key, name);
    await _sendBytes(
      req,
      file,
      offset,
      scope?.outgoing(peer.key, name),
      progress,
    );
    await (await _response(
      req,
      progress,
    )).drain<void>().timeout(const Duration(seconds: 5));
  }

  Future<List<int>> request(
    String method,
    String path, {
    List<int>? body,
    int limit = maxMetadataBytes,
    bool scoped = false,
  }) async {
    final req = await _open(method, path);
    if (scoped) req.headers.set(_sendOnly, '1');
    if (scoped && method == 'POST') req.headers.set(_written, '1');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.contentLength = body.length;
      req.add(body);
    }
    final res = await _response(req);
    if (method == 'GET' && path == '/v1/records') {
      offerOnly = res.headers.value(_sendOnly) == '1';
      supportsFiles = res.headers.value(_filesCapability) == '1';
      supportsLarge = supportsFiles && res.headers.value(_large) == '1';
      resumable = supportsLarge && res.headers.value(_resume) == '1';
    } else if (method == 'POST' && supportsLarge) {
      wanted = res.headers.value(_wanted);
      if (scoped) {
        minimalAck = res.headers.value(_sendOnly) == 'ack';
        for (final pair
            in (res.headers[_written]?.singleOrNull ?? '').split(',').take(2)) {
          final parts = pair.split(':');
          if (parts.length == 2) {
            written[parts.first] = int.tryParse(parts.last) ?? 0;
          }
        }
      }
      if (resumable) {
        offset = int.tryParse(res.headers.value(_offset) ?? '0') ?? -1;
      }
    }
    return readLimited(res, limit).timeout(const Duration(seconds: 10));
  }

  void close() => client.close(force: true);
}

/// One foreground Send gesture (or overlapping explicit sends). Never persisted.
/// Card ids select metadata; hashes alone cannot distinguish two equal files.
class SendScope {
  SendScope(Iterable<Peer> peers) : grants = peers.map((p) => p.key).toSet();
  final Set<String> grants;
  final ids = <String>{};
  int preparing = 0;
  bool progressed = false, completed = false;
  void activity() => progressed = true;
  bool permits(CardRecord card) => ids.contains(card.id) && card.size != null;

  // A peer repeating the same Range must not keep the service alive.
  final _sent = <(String, String), int>{};
  void Function(int) outgoing(String grant, String file) => (end) {
    final key = (grant, file);
    if (end <= (_sent[key] ?? 0)) return;
    _sent[key] = end;
    activity();
  };

  final _highWater = <(String, String), ValueNotifier<int>>{};
  ValueNotifier<int> watch(String grant, String name) =>
      _highWater.putIfAbsent((grant, name), () => ValueNotifier(0));

  void noteWritten(String grant, CardRecord card, int count) {
    if (!grants.contains(grant) ||
        !permits(card) ||
        count <= 0 ||
        count > card.size!) {
      return;
    }
    final high = watch(grant, card.file!);
    if (count <= high.value) return;
    high.value = count;
    activity();
  }
}

class PeerSync extends ChangeNotifier {
  PeerSync(this.store, {DateTime Function()? clock, this.sendOnly})
    : clock = clock ?? DateTime.now;
  final CardStore store;
  final DateTime Function() clock;
  final SendScope? sendOnly;
  Iterable<Peer> get _peers =>
      store.config.peers.where((p) => sendOnly?.grants.contains(p.key) ?? true);
  Iterable<CardRecord> get _offers =>
      store.cards.where((card) => sendOnly?.permits(card) ?? true);
  Iterable<CardRecord> get _records =>
      sendOnly == null ? store.records : _offers;
  HttpServer? _server;
  bool _busy = false, _closed = false;
  int _fileUploads = 0, _servingFiles = 0;
  bool get transferring =>
      _receiving.isNotEmpty ||
      _sending.isNotEmpty ||
      _servingFiles > 0 ||
      _connections.any((connection) => connection.transferring);
  bool _awaitingPublication = false;
  bool get caughtUp =>
      !_busy &&
      !_awaitingPublication &&
      !transferring &&
      (sendOnly?.preparing ?? 0) == 0 &&
      !_offers.any(store.pending) &&
      _peers.every(
        (peer) => statusFor(peer).state == PeerConnectionState.synced,
      );
  // Independent sockets keep the two-second record exchange free during a transfer.
  final _receiving = <String, Future<void>>{};
  final _sending = <(String, String), Future<void>>{};
  final _abort = <String, void Function()>{};
  final _progress = <String, int>{};
  final _prepared = <String, int>{};
  final _attempts = <String, int>{};
  final _after = <String, ({DateTime retryAt, int written})>{};
  int? progress(String name) => _progress[name];
  int? pausedProgress(String name) => _after[name]?.written;
  bool retrying(String name) =>
      !_receiving.containsKey(name) && _after.containsKey(name);

  Future<void> cancel(String name) async {
    _after.remove(name);
    _attempts.remove(name);
    _abort[name]?.call();
    _prepared.remove(name);
    await store.setCancelled(name, true);
  }

  Future<void> retry(String name) async {
    _after.remove(name);
    _attempts.remove(name);
    await store.setCancelled(name, false);
  }

  bool _want(CardRecord card) =>
      !_closed &&
      store.pending(card) &&
      !store.cancelled(card.file!) &&
      !store.failures.containsKey(card.file) &&
      !(_after[card.file]?.retryAt.isAfter(clock()) ?? false) &&
      !_receiving.containsKey(card.file) &&
      _receiving.length < 2;

  Future<void> _receive(
    CardRecord card,
    Future<Stream<List<int>>?> Function(int)? open,
    bool resume, [
    void Function()? abort,
  ]) {
    final name = card.file!;
    final stop = Completer<void>();
    _abort[name] = () {
      if (!stop.isCompleted) stop.complete();
      abort?.call();
    };
    final timer = Stopwatch()..start();
    bool done() =>
        stop.isCompleted ||
        _closed ||
        store.cancelled(name) ||
        !store.stillNeeded(card);
    _progress[name] = 0;
    final task = () async {
      try {
        final saved = _prepared.remove(name);
        final offset = resume
            ? saved ?? await store.partial(card).recover(done)
            : 0;
        if (done()) return;
        // A POST must not wait for a multi-GB prefix scan. Advertise the
        // verified offset on the next exchange, or use it for a local pull.
        if (open == null) {
          _prepared[name] = offset;
          return;
        }
        _progress[name] = offset;
        final stream = await open(offset);
        if (done()) return;
        if (stream == null) throw const HttpException('File unavailable');
        await store.receiveLarge(
          card,
          stream,
          (count) {
            if (_closed || stop.isCompleted) return;
            _progress[name] = count;
            if (count == card.size || timer.elapsedMilliseconds >= 150) {
              timer.reset();
              notifyListeners();
            }
          },
          done,
          offset: offset,
          abort: stop.future,
          received: stream is HttpRequest
              ? () {
                  // A multi-GB final hash may take longer than the HTTP ack timeout.
                  // Only the subsequent record exchange advertises verified files.
                  stream.response.statusCode = HttpStatus.accepted;
                  stream.response.close().ignore();
                }
              : null,
        );
        _attempts.remove(name);
        _after.remove(name);
      } catch (error) {
        if (!done()) {
          final attempt = (_attempts[name] ?? 0) + 1;
          _attempts[name] = attempt;
          if (error is LowSpace ||
              error is FileSystemException ||
              error is FormatException ||
              attempt > 4) {
            store.failures[name] = switch (error) {
              LowSpace() => 'Not enough space',
              FileSystemException() => 'Cannot save file',
              FormatException() => 'Verification failed',
              _ => 'Connection lost',
            };
          } else {
            // Keep the last write visible while the sender is away. This is
            // never a resume offset: recover() must verify the journal first.
            _after[name] = (
              retryAt: clock().add(Duration(seconds: 1 << attempt)),
              written: _progress[name] ?? 0,
            );
          }
        }
        rethrow;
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
            (offset) => transfer.downloadFile(
              card.file!,
              size: card.size,
              offset: offset,
            ),
            peer.resumable,
            transfer.close,
          )
          .catchError((Object _) {
            /* The receiver owns the retry schedule. */
          })
          .whenComplete(transfer.close),
    );
  }

  void _push(_PeerConnection peer, String name) {
    final key = (_peerId(peer.peer), name);
    if (_closed || _sending.containsKey(key) || _sending.length >= 2) {
      return;
    }
    final card = _offers
        .where(
          (c) =>
              c.file == name &&
              c.size != null &&
              peer.accepts(c.size!) &&
              !store.pending(c),
        )
        .firstOrNull;
    if (card == null || peer.offset < 0 || peer.offset >= card.size!) return;
    final transfer = _PeerConnection(peer.peer, peer.address);
    _connections.add(transfer);
    _sending[key] = transfer
        .uploadFile(
          name,
          store.attachmentFile(name),
          size: card.size,
          offset: peer.offset,
          scope: sendOnly,
        )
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
    TlsException() => 'Check identity or update both devices',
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
    (Object, StackTrace)? authenticationFailure;
    for (final connection in candidates) {
      unawaited(() async {
        try {
          connection.incoming = decodeRecords(
            await connection.request(
              'GET',
              '/v1/records',
              scoped: sendOnly != null,
            ),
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
          // Preserve the actionable failure even when a stale IP times out last.
          if (error is TlsException ||
              (error is HttpException && error.message == 'Key rejected')) {
            authenticationFailure ??= (error, stack);
          }
          if (--remaining == 0 && !result.isCompleted) {
            final failure = authenticationFailure ?? (error, stack);
            result.completeError(failure.$1, failure.$2);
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
      _server = await HttpServer.bindSecure(
        address ?? InternetAddress.anyIPv4,
        port ?? store.config.port,
        store.identity.context,
      );
    } on SocketException {
      if (port != null) rethrow;
      _server = await HttpServer.bindSecure(
        address ?? InternetAddress.anyIPv4,
        0,
        store.identity.context,
      );
    }
    _server!.listen((request) {
      final payload =
          (request.uri.path.startsWith('/v1/files/') ||
              request.uri.path.startsWith('/v1/images/')) &&
          _authorized(request);
      if (payload) _servingFiles++;
      unawaited(
        _serve(request).whenComplete(() {
          if (payload) _servingFiles--;
        }),
      );
    });
  }

  bool _authorized(HttpRequest request) {
    final auth = request.headers[HttpHeaders.authorizationHeader]?.singleOrNull;
    return _peers.any((peer) => auth == 'Bearer ${peer.key}');
  }

  Future<void> _serve(HttpRequest request) async {
    final large = request.headers.value(_large) == '1';
    final resume = large && request.headers.value(_resume) == '1';
    bool accepts(int size) => large && (resume || size <= _legacyLimit);
    try {
      if (sendOnly != null &&
          request.uri.path != '/v1/records' &&
          !(request.method == 'GET' &&
              request.uri.path.startsWith('/v1/files/'))) {
        request.response.statusCode = HttpStatus.forbidden;
      } else if (request.uri.path.startsWith('/v2/pair/') &&
          pairingHandler != null) {
        await pairingHandler!(request);
      } else if (!_authorized(request)) {
        request.response.statusCode = HttpStatus.unauthorized;
      } else if (request.uri.path == '/v1/records' && request.method == 'GET') {
        request.response.headers.contentType = ContentType.json;
        request.response.headers.set(_filesCapability, '1');
        request.response.headers.set(_large, '1');
        request.response.headers.set(_resume, '1');
        if (sendOnly != null) request.response.headers.set(_sendOnly, '1');
        if (request.headers.value(_sendOnly) == '1') {
          // The sender needs capabilities, not our inbox. Acknowledge only
          // the exact records it offers in the subsequent POST.
          request.response.write('[]');
          return;
        }
        final files = request.headers.value(_filesCapability) == '1';
        final records = <CardRecord>[];
        for (final record in _records) {
          if (record.size != null &&
              (!accepts(record.size!) || store.pending(record))) {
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
        final body = await readLimited(request, maxMetadataBytes);
        if (sendOnly != null) {
          // The peer may POST its entire inbox after a pull. Never import it.
          request.response.statusCode = HttpStatus.noContent;
          return;
        }
        final records = decodeRecords(body);
        final ready = <CardRecord>[];
        for (final card in records) {
          if (card.size != null) {
            if (accepts(card.size!)) ready.add(card);
          } else if (card.file == null ||
              await store.attachmentFile(card.file!).exists()) {
            ready.add(card);
          }
        }
        await store.merge(ready);
        if (resume && request.headers[_written]?.singleOrNull == '1') {
          // Answer only for ids already supplied by this authenticated peer.
          // No other pending card, filename or hash is exposed.
          final counts = <String, int>{};
          final reported = <String>{};
          for (final card in ready) {
            final count = _progress[card.file];
            if (count != null &&
                count > 0 &&
                store.stillNeeded(card) &&
                reported.add(card.file!)) {
              counts[card.id] = count;
              if (counts.length == 2) break;
            }
          }
          if (counts.isNotEmpty) {
            request.response.headers.set(
              _written,
              counts.entries.map((e) => '${e.key}:${e.value}').join(','),
            );
          }
        }
        final offered = ready
            .where((c) => c.size != null)
            .map((c) => c.file)
            .toSet();
        for (final card in store.cards) {
          if (offered.contains(card.file) && _want(card)) {
            if (resume && !_prepared.containsKey(card.file)) {
              final exists = await store.partial(card).data.exists();
              if (!_want(card)) continue;
              if (exists) {
                unawaited(_receive(card, null, true).catchError((Object _) {}));
                continue;
              }
              _prepared[card.file!] = 0;
            }
            if (resume) {
              request.response.headers.set(_offset, _prepared[card.file!]!);
            }
            request.response.headers.set(_wanted, card.file!);
            break;
          }
        }
        if (resume && request.headers.value(_sendOnly) == '1') {
          final live = {for (final card in store.cards) card.id: card};
          final confirmed = <String>[];
          for (final offer in ready) {
            final card = live[offer.id];
            if (card != null &&
                card.size != null &&
                card.size == offer.size &&
                card.file == offer.file &&
                !store.pending(card) &&
                await store.attachmentFile(card.file!).exists()) {
              confirmed.add(card.id);
            }
          }
          request.response.headers.set(_sendOnly, 'ack');
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode(confirmed));
        } else {
          request.response.statusCode = HttpStatus.noContent;
        }
      } else if (request.uri.path.startsWith('/v1/files/')) {
        final name = request.uri.path.substring('/v1/files/'.length);
        final file = store.attachmentFile(name);
        if (request.method == 'PUT') {
          final range = request.headers.value(HttpHeaders.contentRangeHeader);
          if (request.contentLength > maxFileBytes || range != null) {
            final card = store.cards
                .where(
                  (c) => c.file == name && c.size != null && accepts(c.size!),
                )
                .firstOrNull;
            if (card == null ||
                request.contentLength <= 0 ||
                request.contentLength > card.size!) {
              throw RangeError('Request too large');
            }
            final start = card.size! - request.contentLength;
            if (!_want(card) ||
                (start == 0
                    ? range != null
                    : !resume || range != _range(start, card.size!)) ||
                (resume && start != _prepared[name])) {
              request.response.statusCode = HttpStatus.conflict;
              return;
            }
            // Cancelling the input subscription closes this dedicated upload.
            request.response.persistentConnection = false;
            try {
              await _receive(card, (_) async => request, resume);
            } catch (_) {
              if (request.response.statusCode != HttpStatus.accepted) rethrow;
            }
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
            _offers.any((c) => c.file == name && !store.pending(c)) &&
            await file.exists()) {
          request.response.headers.contentType = ContentType.binary;
          final length = await file.length();
          if (length > maxFileBytes && !accepts(length)) {
            throw RangeError('Unsupported size');
          }
          var start = 0;
          final range = request.headers.value(HttpHeaders.rangeHeader);
          if (range != null) {
            final match = RegExp(r'^bytes=([0-9]+)-$').firstMatch(range);
            start = match == null ? -1 : int.tryParse(match[1]!) ?? -1;
            if (!resume || start < 0 || start >= length) {
              request.response.statusCode = 416;
              return;
            }
            request.response.statusCode = HttpStatus.partialContent;
            request.response.headers.set(
              HttpHeaders.contentRangeHeader,
              _range(start, length),
            );
          }
          request.response.contentLength = length - start;
          try {
            final key = request.headers[HttpHeaders.authorizationHeader]!.single
                .substring(7);
            await _sendBytes(
              request.response,
              file,
              start,
              sendOnly?.outgoing(key, name),
              sendOnly?.watch(key, name),
            );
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
    final pending = store.cards.where(store.pending).map((c) => c.file).toSet();
    _prepared.removeWhere((key, _) => !pending.contains(key));
    _after.removeWhere((key, _) => !pending.contains(key));
    _attempts.removeWhere((key, _) => !pending.contains(key));
    _busy = true;
    _awaitingPublication = false;
    final peers = _peers.toList();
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
      if (connection.offerOnly) {
        // This peer is reachable but cannot accept our half of an exchange.
        // Waiting for its next normal pass must not renew the idle watchdog.
        _awaitingPublication = true;
        if (sendOnly != null) {
          _synced(peer, connection);
          return;
        }
      }
      if (sendOnly != null) {
        // A scoped session only consumes acknowledgements. In particular, do
        // not fetch images, pull files or merge unrelated records from GET.
        await _offer(connection, incoming);
        _synced(peer, connection);
        return;
      }
      final request = connection.request;
      final missing = <String>{};
      for (final card in incoming) {
        if (card.deleted || card.expired(store.clock())) continue;
        final old = store.records.where((r) => r.id == card.id).firstOrNull;
        if (old != null && winner(old, card).deleted) continue;
        if (card.size != null) {
          if (!connection.accepts(card.size!)) missing.add(card.id);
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
      if (connection.offerOnly) {
        // Do not push local images, attachments or metadata into a Send pass.
        _synced(peer, connection);
        return;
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
      await _offer(connection, incoming);
      _synced(peer, connection);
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

  Future<void> _offer(
    _PeerConnection connection,
    List<CardRecord> incoming,
  ) async {
    final offers = _records
        .where(
          (r) => r.size == null
              ? connection.supportsFiles || r.kind != 'file'
              : connection.accepts(r.size!) && !store.pending(r),
        )
        .toList();
    final response = await connection.request(
      'POST',
      '/v1/records',
      scoped: sendOnly != null && connection.resumable,
      body: utf8.encode(jsonEncode(offers.map((r) => r.toJson()).toList())),
    );
    if (connection.minimalAck) {
      final confirmed = (jsonDecode(utf8.decode(response)) as List)
          .whereType<String>()
          .toSet();
      incoming = offers.where((r) => confirmed.contains(r.id)).toList();
    }
    if (connection.written.isNotEmpty) {
      for (final card in _offers) {
        sendOnly?.noteWritten(
          connection.peer.key,
          card,
          connection.written[card.id] ?? 0,
        );
      }
    }
    if (connection.wanted case final name?) _push(connection, name);
    // A records POST may only start prefix recovery, and a 202 may still
    // precede verification. Only a subsequent live offer confirms the file.
    if (sendOnly != null || connection.supportsLarge) {
      final published = {
        for (final card in incoming)
          if (!card.deleted && !card.expired(store.clock()))
            (card.id, card.file, card.size),
      };
      _awaitingPublication |= _offers.any(
        (card) =>
            card.size != null &&
            !store.pending(card) &&
            (sendOnly != null || connection.accepts(card.size!)) &&
            !published.contains((card.id, card.file, card.size)),
      );
    }
  }

  void _synced(Peer peer, _PeerConnection connection) {
    errors.remove(peer.address);
    _status(
      peer,
      PeerConnectionStatus(
        state: PeerConnectionState.synced,
        reason:
            _offers.any(
              (c) =>
                  c.size != null &&
                  !store.pending(c) &&
                  !connection.accepts(c.size!),
            )
            ? 'Update this peer to receive larger files'
            : null,
        address: connection.address,
        lastSynced: clock(),
      ),
    );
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
  Future<void> removeLegacyConfig(List<int> expected);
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

  @override
  Future<void> removeLegacyConfig(List<int> expected) async {
    final file = File('${directory.path}/config.json');
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return;
    }
    if (listEquals(await read('config.json'), expected)) await file.delete();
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

Future<void> syncFolder(
  CardStore store,
  SyncFolder folder, {
  bool Function()? cancelled,
}) async {
  bool stopped() => cancelled?.call() ?? false;
  if (stopped()) return;
  if (folder is DirectorySyncFolder) {
    await folder.directory.create(recursive: true);
    final root = await folder.directory.resolveSymbolicLinks();
    final local = await store.directory.resolveSymbolicLinks();
    final privatePath = await store.privateFile.resolveSymbolicLinks();
    if (p.equals(root, local) ||
        p.isWithin(root, local) ||
        p.isWithin(local, root) ||
        p.isWithin(root, privatePath)) {
      throw const FormatException('Choose a separate sync folder');
    }
  }
  final incoming = <CardRecord>[];
  final retained = <String>{};
  for (final name in await folder.list('cards')) {
    if (stopped()) return;
    if (!name.endsWith('.json') ||
        !idPattern.hasMatch(name.substring(0, name.length - 5))) {
      continue;
    }
    try {
      final bytes = await folder.read('cards/$name');
      if (bytes == null) continue;
      if (stopped()) return;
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
  if (stopped()) return;
  await store.merge(incoming);
  for (final card in store.records) {
    if (stopped()) return;
    if (!card.deleted &&
        card.image != null &&
        await store.imageFile(card.image!).exists()) {
      if (await folder.read('images/${card.image}') == null && !stopped()) {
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
      if (stopped()) return;
      await folder.writeAttachment(name, file);
    }
    if (stopped()) return;
    await folder.write('cards/${card.id}.json', utf8.encode(card.canonical));
  }
  if (stopped()) return;
  await folder.pruneAttachments(retained);
  if (stopped()) return;
  // Legacy cleanup must never prevent sending cards and their originals. A
  // provider failure is surfaced after publication and retried on the next tick.
  try {
    final legacy = await folder.read('config.json');
    if (!stopped() && legacy != null && _legacyConfig(legacy)) {
      await folder.removeLegacyConfig(legacy);
    }
  } catch (error) {
    if (error is PlatformException && error.code == 'folder_cancelled') rethrow;
    if (stopped()) return;
    throw const FormatException(
      'Content synced. Could not remove old pairing data. Check folder access and retry.',
    );
  }
}

bool _legacyConfig(List<int> bytes) {
  const fields = {
    'mode',
    'notifications',
    'backgroundSync',
    'backgroundSyncChosen',
    'folder',
    'port',
    'key',
    'peers',
  };
  const peerFields = {'address', 'addresses', 'key', 'id', 'name'};
  bool key(dynamic value) =>
      value is String && pairingKeyPattern.hasMatch(value);
  try {
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map<String, dynamic> || data.isEmpty) return false;
    return data.entries.every((entry) {
      final old = entry.value;
      if (!idPattern.hasMatch(entry.key) ||
          old is! Map<String, dynamic> ||
          !old.keys.every(fields.contains) ||
          !key(old['key']) ||
          !{'lan', 'syncthing'}.contains(old['mode']) ||
          old['notifications'] is! bool ||
          old['port'] is! int ||
          old['port'] < 1 ||
          old['port'] > 65535 ||
          (old['folder'] != null && old['folder'] is! String) ||
          (old.containsKey('backgroundSync') &&
              old['backgroundSync'] is! bool) ||
          (old.containsKey('backgroundSyncChosen') &&
              old['backgroundSyncChosen'] is! bool)) {
        return false;
      }
      final peers = old['peers'];
      return peers is List &&
          peers.length <= 64 &&
          peers.every(
            (peer) =>
                peer is Map<String, dynamic> &&
                peer.keys.every(peerFields.contains) &&
                peer['address'] is String &&
                key(peer['key']),
          );
    });
  } on FormatException {
    return false;
  }
}
