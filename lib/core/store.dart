import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'identity.dart';
import 'image_import.dart';
import 'model.dart';
import 'partial.dart';
import 'space.dart';

class CardStore {
  CardStore(
    this.directory,
    this.deviceId, {
    double Function()? clock,
    this.protect = protectIdentity,
    File? privateFile,
  }) : privateFile = privateFile ?? File(p.join(directory.path, '.identity')),
       clock =
           clock ?? (() => DateTime.now().millisecondsSinceEpoch.toDouble());
  final File privateFile;
  final Protect protect;
  late final LanIdentity identity;
  String? _verified;
  final Directory directory;
  final space = DiskSpace();
  final _writing = <String>{};
  final failures = <String, String>{};
  PartialFile partial(CardRecord card) =>
      PartialFile(attachmentFile(card.file!), card.size!);
  final String deviceId;
  final double Function() clock;
  final Map<String, CardRecord> _records = {};
  final changes = StreamController<void>.broadcast();
  final received = StreamController<CardRecord>.broadcast();
  Future<void> _pending = Future.value();
  AppConfig config = AppConfig();
  final _pendingFiles = <String>{};
  final _previewable = <String>{};
  // Preserve card identity between rebuilds (e.g. while copying an image).
  final _imageCards = Expando<CardRecord>();

  Future<void> _checkPreview(CardRecord card) async {
    final name = card.file!;
    if (card.imagePreview &&
        !_previewable.contains(name) &&
        await canPreviewImage(attachmentFile(name))) {
      _previewable.add(name);
    }
  }

  final _cancelled = <String>{};
  bool pending(CardRecord card) =>
      card.size != null && _pendingFiles.contains(card.file);
  bool cancelled(String name) => _cancelled.contains(name);
  bool stillNeeded(CardRecord card) {
    final live = _records[card.id];
    return live != null && live.file == card.file && !live.expired(clock());
  }

  File _marker(String name) => File('${attachmentFile(name).path}.cancelled');

  Future<void> setCancelled(String name, bool value) => _serial(() async {
    final marker = _marker(name);
    if (value) {
      _cancelled.add(name);
      await marker.create();
      if (!_writing.contains(name)) {
        for (final card in cards.where(
          (c) => c.file == name && c.size != null,
        )) {
          try {
            await partial(card).discard();
          } on FileSystemException {
            // A recovery scan can still have these files open on Windows.
            // The cancellation marker excludes them from the next sweep.
          }
        }
      }
    } else {
      if (await marker.exists()) await marker.delete();
      _cancelled.remove(name);
    }
    failures.remove(name);
    changes.add(null);
  });

  Future<void> _track(CardRecord card) async {
    if (card.size == null) return;
    final name = card.file!;
    if ((await attachmentFile(name).stat()).size == card.size) {
      _pendingFiles.remove(name);
      await _checkPreview(card);
    } else {
      _pendingFiles.add(name);
    }
  }

  List<CardRecord> get records => List.unmodifiable(_records.values);
  List<CardRecord> get cards =>
      _records.values
          .where((c) => !c.deleted && !c.expired(clock()))
          .map(
            (c) =>
                c.imagePreview && !pending(c) && _previewable.contains(c.file)
                ? (_imageCards[c] ??= c.asImage())
                : c,
          )
          .toList()
        ..sort((a, b) {
          final t = b.timestamp.compareTo(a.timestamp);
          return t != 0 ? t : a.id.compareTo(b.id);
        });
  File imageFile(String name) {
    if (!imagePattern.hasMatch(name)) {
      throw const FormatException('Invalid image name');
    }
    return File(p.join(directory.path, 'images', name));
  }

  File attachmentFile(String name) {
    if (!filePattern.hasMatch(name)) {
      throw const FormatException('Invalid attachment hash');
    }
    return File(p.join(directory.path, 'files', name));
  }

  Directory _exportDirectory(String id) =>
      Directory(p.join(directory.path, 'exports', id));

  Future<File> exportAttachment(CardRecord card) async {
    final record = _records[card.id];
    if (record == null ||
        record.deleted ||
        record.expired(clock()) ||
        (record.file == null && record.image == null) ||
        pending(record)) {
      throw const FormatException('File is no longer in the inbox');
    }
    final dir = _exportDirectory(record.id);
    await dir.create(recursive: true);
    final name =
        record.name ?? 'Allium-${record.id}.${record.image!.split('.').last}';
    final copy = File(p.join(dir.path, name));
    if (!await copy.exists()) {
      final temp = File(p.join(dir.path, '${const Uuid().v4()}.tmp'));
      try {
        final source = record.file != null
            ? attachmentFile(record.file!)
            : imageFile(record.image!);
        await space.run(
          dir,
          await source.length(),
          (_) => source.copy(temp.path),
        );
        await temp.rename(copy.path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
    }
    if (!stillNeeded(record)) throw const FormatException('File expired');
    return copy;
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> open() async {
    await Directory(p.join(directory.path, 'cards')).create(recursive: true);
    await Directory(p.join(directory.path, 'images')).create(recursive: true);
    for (final name in ['files', 'exports']) {
      await Directory(p.join(directory.path, name)).create(recursive: true);
    }
    await for (final entry in Directory(
      p.join(directory.path, 'files'),
    ).list()) {
      if (entry.path.endsWith('.cancelled')) {
        final name = p.basenameWithoutExtension(entry.path);
        if (filePattern.hasMatch(name)) _cancelled.add(name);
      }
    }
    final file = File(p.join(directory.path, 'config.json'));
    final legacy = await file.exists() ? await file.readAsString() : null;
    const marker = '{"localIdentity":2}';
    if (await privateFile.exists()) {
      _verified = await _readPrivate(privateFile);
      final data = jsonDecode(_verified!);
      if (data['schema'] != 2 || data['device'] != deviceId) {
        throw const FormatException('Cannot restore this device identity');
      }
      identity = LanIdentity(data['certificate'], data['privateKey']);
      config = AppConfig.fromJson(data['settings']);
    } else {
      if (legacy != null) {
        final data = jsonDecode(legacy) as Map<String, dynamic>;
        if (data.containsKey('localIdentity')) {
          throw StateError('Protected identity missing');
        }
        final old = data[deviceId];
        if (old is Map<String, dynamic>) {
          config = AppConfig.fromJson({
            ...old,
            'peers': [],
            'needsPairing': old['peers'] is List && old['peers'].isNotEmpty,
          });
        }
      }
      identity = LanIdentity.generate();
    }
    if (_verified == null) {
      await saveConfig();
    }
    // A crash before this final step resumes from the verified private record.
    if (legacy != marker) await atomicWrite(file, utf8.encode(marker));
    await scan();
  }

  Future<String> _readPrivate(File file) async =>
      utf8.decode(await protect(await file.readAsBytes(), false));

  Future<void> saveConfig() => _serial(() async {
    await _persist(config.toJson(), verifyInstalled: true);
    changes.add(null);
  });

  Future<void> forgetPeer(Peer peer) => _serial(() async {
    // Rediscovery may replace the address while we wait. Match the grant,
    // not a mutable endpoint or a later pairing with the same device ID.
    bool matches(Peer p) => p.pin == peer.pin && p.key == peer.key;
    if (!config.peers.any(matches)) return;
    final settings = config.toJson();
    settings['peers'] = [
      for (final p in config.peers)
        if (!matches(p)) p.toJson(),
    ];
    await _persist(settings, verifyInstalled: false);
    config.peers.removeWhere(matches);
    changes.add(null);
  });

  Future<void> _persist(
    Map<String, dynamic> settings, {
    required bool verifyInstalled,
  }) async {
    final record = jsonEncode({
      'schema': 2,
      'device': deviceId,
      'certificate': identity.certificate,
      'privateKey': identity.privateKey,
      'settings': settings,
    });
    if (_verified != record) {
      final staged = File('${privateFile.path}.${const Uuid().v4()}.tmp');
      try {
        await staged.parent.create(recursive: true);
        await staged.writeAsBytes(
          await protect(utf8.encode(record), true),
          flush: true,
        );
        if (await _readPrivate(staged) != record) {
          throw StateError('Identity verification failed');
        }
        // The staged bytes have already passed OS unseal and exact readback.
        // Rename is the revocation commit point: no fallible work after it.
        await staged.rename(privateFile.path);
      } catch (_) {
        if (await staged.exists()) await staged.delete();
        rethrow;
      }
      if (verifyInstalled && await _readPrivate(privateFile) != record) {
        throw StateError('Identity verification failed');
      }
      _verified = record;
    }
  }

  Future<void> _write(CardRecord card) async {
    await atomicWrite(
      File(p.join(directory.path, 'cards', '${card.id}.json')),
      utf8.encode(card.canonical),
    );
    await _track(card);
    _records[card.id] = card;
  }

  Future<void> scan() => _serial(() async {
    await for (final file in Directory(
      p.join(directory.path, 'cards'),
    ).list(followLinks: false)) {
      if (file is! File ||
          !p.basename(file.path).endsWith('.json') ||
          !idPattern.hasMatch(p.basenameWithoutExtension(file.path))) {
        continue;
      }
      try {
        if (await file.length() > maxTextLength * 4 + 4096) continue;
        final card = CardRecord.fromJson(jsonDecode(await file.readAsString()));
        if (p.basenameWithoutExtension(file.path) != card.id) continue;
        if (card.expired(clock())) {
          // 24 hours after creation a card, or its deletion tombstone, is purged.
          final live = _records[card.id];
          if (live == null || live.expired(clock())) {
            _records.remove(card.id);
            await _deleteCard(card.id);
          } else {
            await _write(live);
          }
          continue;
        }
        final current = _records[card.id];
        final next = current == null ? card : winner(current, card);
        if (current == null || next.canonical != current.canonical) {
          await _track(next);
          _records[card.id] = next;
          if (current == null && !next.deleted && !next.expired(clock())) {
            received.add(next);
          }
        }
        // Heal an externally replaced loser without touching unrelated records.
        if (next.canonical != card.canonical) await _write(next);
      } on FormatException {
        // Syncthing can expose an incomplete JSON before its atomic replacement.
      } on FileSystemException {
        // A file can disappear while a concurrent directory sync replaces it.
      } on TypeError {
        // Invalid external types never replace a validated in-memory record.
      }
    }
    await _expire();
    changes.add(null);
  });

  Future<CardRecord> addText(String text, {double? timestamp}) =>
      _serial(() async {
        if (text.trim().isEmpty || text.length > maxTextLength) {
          throw const FormatException('Invalid text');
        }
        final card = CardRecord(
          id: const Uuid().v4(),
          kind: 'text',
          timestamp: timestamp ?? clock(),
          revision: 1,
          writer: deviceId,
          text: text,
        );
        await _write(card);
        changes.add(null);
        return card;
      });

  Future<CardRecord> addImage(List<int> bytes, {String? name}) async =>
      addInlineImage(await importImage(bytes), name: name);

  Future<CardRecord> addInlineImage(
    List<int> bytes, {
    double? timestamp,
    String? name,
  }) => _serial(() async {
    final blob = await _putImage(bytes);
    final card = CardRecord(
      id: const Uuid().v4(),
      kind: 'image',
      timestamp: timestamp ?? clock(),
      revision: 1,
      writer: deviceId,
      image: blob,
      imageName: imageBasename(name),
    );
    await _write(card);
    changes.add(null);
    return card;
  });

  Future<CardRecord> addLargeImage(
    List<int> bytes,
    String name, {
    String? sourceName,
    void Function()? activity,
  }) async {
    final staging = Directory(p.join(directory.path, 'staging'));
    await staging.create(recursive: true);
    final temp = File(p.join(staging.path, '${const Uuid().v4()}.tmp'));
    try {
      await space.run(directory, bytes.length, (_) => temp.writeAsBytes(bytes));
      return await addAttachment(
        temp,
        activity: activity,
        name: name,
        staged: true,
        confirmedSize: bytes.length,
        imagePreview: true,
        imageName: sourceName,
      );
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<CardRecord> addAttachment(
    File source, {
    String? name,
    int? confirmedSize,
    void Function()? activity,
    bool imagePreview = false,
    String? imageName,
    bool staged = false,
    double? timestamp,
  }) async {
    final started = timestamp ?? clock();
    if (confirmedSize != null &&
        (config.mode != 'lan' || confirmedSize <= maxFileBytes)) {
      throw const FormatException('Invalid large file confirmation');
    }
    final String file;
    if (staged &&
        p.equals(source.parent.path, p.join(directory.path, 'staging'))) {
      final size = await source.length();
      if (confirmedSize == null ? size > maxFileBytes : size != confirmedSize) {
        throw const FormatException('File size changed');
      }
      final bytes = source.openRead().map((chunk) {
        activity?.call();
        return chunk;
      });
      file = '${await sha256.bind(bytes).single}.bin';
      if (await source.length() != size) {
        throw const FormatException('File size changed');
      }
      await _publish(source, file, size);
    } else {
      file = await space.run(
        directory,
        confirmedSize ?? await source.length(),
        (release) => _putAttachment(
          source.openRead(),
          size: confirmedSize,
          written: (bytes) {
            release(bytes);
            activity?.call();
          },
        ),
      );
    }
    return _serial(() async {
      if (confirmedSize != null && config.mode != 'lan') {
        throw const FormatException('Large files require LAN mode');
      }
      final card = CardRecord(
        id: const Uuid().v4(),
        kind: 'file',
        timestamp: started,
        size: confirmedSize,
        imagePreview: imagePreview && confirmedSize != null,
        imageName: imagePreview && confirmedSize != null
            ? imageBasename(imageName)
            : null,
        revision: 1,
        writer: deviceId,
        file: file,
        name: safeFileName(name ?? p.basename(source.path)),
      );
      await _write(card);
      changes.add(null);
      return card;
    });
  }

  Future<void> receiveLarge(
    CardRecord card,
    Stream<List<int>> bytes,
    void Function(int) progress,
    bool Function() stopped, {
    int offset = 0,
    void Function()? received,
    Future<void>? abort,
  }) async {
    final name = card.file!;
    final part = partial(card);
    if (!_writing.add(name)) throw StateError('Already receiving');
    try {
      var previous = offset;
      await space.run(directory, card.size! - offset, (release) async {
        await part.append(
          offset,
          bytes,
          (count) {
            release(count - previous);
            previous = count;
            progress(count);
          },
          stopped,
          abort,
        );
      });
      received?.call();
      final digest = await sha256
          .bind(
            part.data.openRead().map((chunk) {
              if (stopped()) throw StateError('Transfer stopped');
              return chunk;
            }),
          )
          .single;
      if ('$digest.bin' != name || await part.data.length() != card.size) {
        throw const FormatException('File verification failed');
      }
      if (stopped()) throw StateError('Transfer stopped');
      await _publish(part.data, name, card.size!);
      // A normal file and an image may share one content-addressed transfer.
      final preview = _records.values
          .where((c) => c.file == name && c.imagePreview)
          .firstOrNull;
      if (preview != null) await _checkPreview(preview);
      _pendingFiles.remove(name);
      failures.remove(name);
      changes.add(null);
      await part.discard();
    } on FormatException {
      await part.discard();
      rethrow;
    } finally {
      _writing.remove(name);
      if (cancelled(name) || !stillNeeded(card)) await part.discard();
    }
  }

  Future<void> putAttachment(String name, Stream<List<int>> bytes) async {
    // Network input must not hold the lock used by local card edits and expiry.
    await _putAttachment(bytes, expected: name);
  }

  Future<String> _putAttachment(
    Stream<List<int>> bytes, {
    String? expected,
    int? size,
    void Function(int)? written,
  }) async {
    final temp = File(
      p.join(directory.path, 'files', '${const Uuid().v4()}.tmp'),
    );
    try {
      final output = await temp.open(mode: FileMode.write);
      final elapsed = Stopwatch()..start();
      var length = 0;
      final digest = await sha256
          .bind(
            bytes.timeout(const Duration(seconds: 10)).asyncMap((chunk) async {
              if (size == null && elapsed.elapsed.inSeconds >= 120) {
                throw TimeoutException('File transfer timed out');
              }
              length += chunk.length;
              if (length > (size ?? maxFileBytes)) {
                throw RangeError('File exceeds allowed size');
              }
              await output.writeFrom(chunk);
              written?.call(chunk.length);
              return chunk;
            }),
          )
          .single
          .whenComplete(output.close);
      if (size != null && length != size) {
        throw const FormatException('File size changed');
      }
      final name = '$digest.bin';
      if (expected != null && name != expected) {
        throw const FormatException('File hash mismatch');
      }
      await _publish(temp, name, length);
      return name;
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<void> _publish(File temp, String name, int length) async {
    final file = attachmentFile(name);
    if ((await file.stat()).size == length) return;
    try {
      await temp.rename(file.path);
    } on FileSystemException {
      if ((await file.stat()).size != length) rethrow;
    }
  }

  Future<String> _putImage(List<int> bytes, [String? expected]) async {
    if (bytes.length > maxImageBytes) {
      throw const FormatException('Invalid inline image size');
    }
    final name = '${sha256.convert(bytes)}.${imageExtension(bytes)}';
    if (expected != null && name != expected) {
      throw const FormatException('Image hash mismatch');
    }
    final file = imageFile(name);
    if (!await file.exists()) await atomicWrite(file, bytes);
    return name;
  }

  Future<void> putImage(String name, List<int> bytes) => _serial(() async {
    await _putImage(bytes, name);
  });

  Future<void> edit(String id, String text) => _serial(() async {
    final card = _records[id];
    if (card == null || card.deleted || card.expired(clock())) return;
    if (card.kind != 'text' || text.length > maxTextLength) {
      throw const FormatException('Invalid text');
    }
    await _write(card.change(text: text, writer: deviceId));
    changes.add(null);
  });

  Future<void> delete(String id) => _serial(() async {
    final card = _records[id];
    if (card == null || card.deleted || card.expired(clock())) return;
    await _write(card.change(deleted: true, writer: deviceId));
    await _cleanImages();
    await _cleanAttachments();
    changes.add(null);
  });

  Future<void> move(String id, int index) => _serial(() async {
    final card = _records[id];
    if (card == null || card.deleted || card.expired(clock())) return;
    final list = cards.where((c) => c.id != id).toList();
    index = index.clamp(0, list.length);
    final timestamp = timestampBetween(
      index > 0 ? list[index - 1].timestamp : null,
      index < list.length ? list[index].timestamp : null,
      clock(),
    );
    await _write(card.change(timestamp: timestamp, writer: deviceId));
    await _expire();
    changes.add(null);
  });

  Future<void> merge(Iterable<CardRecord> incoming) => _serial(() async {
    for (var card in incoming) {
      // Expired incoming records are never resurrected or tombstoned.
      if (card.expired(clock())) continue;
      final old = _records[card.id];
      if (old != null) card = winner(old, card);
      if (old?.canonical == card.canonical) continue;
      await _write(card);
      if (old == null && !card.deleted) received.add(card);
    }
    await _expire();
    changes.add(null);
  });

  Future<void> expire() => _serial(() async {
    await _expire();
    changes.add(null);
  });
  Future<void> _expire() async {
    for (final card in _records.values.toList()) {
      if (card.expired(clock())) {
        _records.remove(card.id);
        await _deleteCard(card.id);
      }
    }
    await _cleanImages();
    await _cleanAttachments();
  }

  Future<void> _cleanAttachments() async {
    final live = cards;
    final used = live.map((c) => c.file).toSet();
    _pendingFiles.retainAll(used.nonNulls);
    _previewable.removeWhere((name) => !used.contains(name));
    failures.removeWhere((name, _) => !_pendingFiles.contains(name));
    final keep = {
      for (final card in live.where(pending))
        if (!cancelled(card.file!)) '${card.file}.${card.size}',
    };
    for (final name in _cancelled.difference(used.nonNulls.toSet())) {
      final marker = _marker(name);
      if (await marker.exists()) await marker.delete();
      _cancelled.remove(name);
    }
    final exports = live.where((c) => c.file != null).map((c) => c.id).toSet();
    await for (final entry in Directory(
      p.join(directory.path, 'files'),
    ).list(followLinks: false)) {
      final name = p.basename(entry.path);
      if (entry is File &&
          (name.endsWith('.part') || name.endsWith('.blocks'))) {
        final base = p.basenameWithoutExtension(name);
        final hash = p.basenameWithoutExtension(base);
        if (filePattern.hasMatch(hash) &&
            !_writing.contains(hash) &&
            !keep.contains(base)) {
          try {
            await entry.delete();
          } on FileSystemException {
            // May be open during recovery; try again on the next scan.
          }
        }
      }
      if (entry is File &&
          (filePattern.hasMatch(name) || name.endsWith('.tmp')) &&
          !used.contains(name) &&
          DateTime.now().difference(await entry.lastModified()).inMinutes >=
              5) {
        await entry.delete();
      }
    }
    await for (final entry in Directory(
      p.join(directory.path, 'exports'),
    ).list(followLinks: false)) {
      final id = p.basename(entry.path);
      if (entry is Directory &&
          idPattern.hasMatch(id) &&
          !exports.contains(id)) {
        await entry.delete(recursive: true);
      }
    }
  }

  Future<void> _deleteCard(String id) async {
    final file = File(p.join(directory.path, 'cards', '$id.json'));
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Retried on the next scan.
    }
  }

  Future<void> _cleanImages() async {
    final used = _records.values
        .where((c) => !c.deleted)
        .map((c) => c.image)
        .toSet();
    await for (final file in Directory(
      p.join(directory.path, 'images'),
    ).list(followLinks: false)) {
      if (file is File &&
          imagePattern.hasMatch(p.basename(file.path)) &&
          !used.contains(p.basename(file.path))) {
        // Keep unattached incoming blobs briefly until their metadata arrives.
        if (DateTime.now().difference(await file.lastModified()).inMinutes >=
            5) {
          await file.delete();
        }
      }
    }
  }

  Future<void> close() async {
    await _pending;
    await changes.close();
    await received.close();
  }
}

Future<void> atomicWrite(File file, List<int> bytes) async {
  await file.parent.create(recursive: true);
  final temp = File('${file.path}.${const Uuid().v4()}.tmp');
  try {
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}
