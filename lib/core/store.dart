import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'image_import.dart';
import 'model.dart';

class CardStore {
  CardStore(this.directory, this.deviceId, {double Function()? clock})
    : clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch.toDouble());
  final Directory directory;
  final String deviceId;
  final double Function() clock;
  final Map<String, CardRecord> _records = {};
  final changes = StreamController<void>.broadcast();
  final received = StreamController<CardRecord>.broadcast();
  Future<void> _pending = Future.value();
  AppConfig config = AppConfig();
  final _pendingFiles = <String>{};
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
    } else {
      if (await marker.exists()) await marker.delete();
      _cancelled.remove(name);
    }
    changes.add(null);
  });

  Future<void> _track(CardRecord card) async {
    if (card.size == null) return;
    final name = card.file!;
    if ((await attachmentFile(name).stat()).size == card.size) {
      _pendingFiles.remove(name);
    } else {
      _pendingFiles.add(name);
    }
  }

  List<CardRecord> get records => List.unmodifiable(_records.values);
  List<CardRecord> get cards =>
      _records.values.where((c) => !c.deleted && !c.expired(clock())).toList()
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
        record.file == null ||
        pending(record)) {
      throw const FormatException('File is no longer in the inbox');
    }
    final dir = _exportDirectory(record.id);
    await dir.create(recursive: true);
    final copy = File(p.join(dir.path, record.name!));
    if (!await copy.exists()) {
      final temp = File(p.join(dir.path, '${const Uuid().v4()}.tmp'));
      try {
        await attachmentFile(record.file!).copy(temp.path);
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
    var persisted = false;
    if (await file.exists()) {
      final data =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      if (data[deviceId] != null) {
        config = AppConfig.fromJson(Map<String, dynamic>.from(data[deviceId]));
        persisted = true;
      }
    }
    // Skip the atomic write + flush on cold launch when nothing changed.
    if (!persisted || config.autoEnableBackgroundSync()) await saveConfig();
    await scan();
  }

  Future<void> saveConfig() => _serial(() async {
    config.autoEnableBackgroundSync();
    final file = File(p.join(directory.path, 'config.json'));
    Map<String, dynamic> data = {};
    // A malformed config is surfaced, never overwritten with silent defaults.
    if (await file.exists()) {
      data = Map<String, dynamic>.from(jsonDecode(await file.readAsString()));
    }
    data[deviceId] = config.toJson();
    await atomicWrite(file, utf8.encode(jsonEncode(data)));
    changes.add(null);
  });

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

  Future<CardRecord> addText(String text) => _serial(() async {
    if (text.trim().isEmpty || text.length > maxTextLength) {
      throw const FormatException('Invalid text');
    }
    final card = CardRecord(
      id: const Uuid().v4(),
      kind: 'text',
      timestamp: clock(),
      revision: 1,
      writer: deviceId,
      text: text,
    );
    await _write(card);
    changes.add(null);
    return card;
  });

  Future<CardRecord> addImage(List<int> bytes) => _serial(() async {
    final name = await _putImage(await importImage(bytes));
    final card = CardRecord(
      id: const Uuid().v4(),
      kind: 'image',
      timestamp: clock(),
      revision: 1,
      writer: deviceId,
      image: name,
    );
    await _write(card);
    changes.add(null);
    return card;
  });

  Future<CardRecord> addAttachment(
    File source, {
    String? name,
    int? confirmedSize,
    double? timestamp,
  }) async {
    final started = timestamp ?? clock();
    if (confirmedSize != null &&
        (config.mode != 'lan' ||
            confirmedSize <= maxFileBytes ||
            confirmedSize > maxLanFileBytes)) {
      throw const FormatException('Invalid large file confirmation');
    }
    final file = await _putAttachment(source.openRead(), size: confirmedSize);
    return _serial(() async {
      if (confirmedSize != null && config.mode != 'lan') {
        throw const FormatException('Large files require LAN mode');
      }
      final card = CardRecord(
        id: const Uuid().v4(),
        kind: 'file',
        timestamp: started,
        size: confirmedSize,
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
    bool Function() stopped,
  ) async {
    final name = card.file!;
    await _putAttachment(
      bytes,
      expected: name,
      size: card.size!,
      progress: progress,
      stopped: stopped,
    );
    _pendingFiles.remove(name);
    changes.add(null);
  }

  Future<void> putAttachment(String name, Stream<List<int>> bytes) async {
    // Network input must not hold the lock used by local card edits and expiry.
    await _putAttachment(bytes, expected: name);
  }

  Future<String> _putAttachment(
    Stream<List<int>> bytes, {
    String? expected,
    int? size,
    void Function(int)? progress,
    bool Function()? stopped,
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
              if (stopped?.call() == true) throw StateError('Cancelled');
              if (size == null && elapsed.elapsed.inSeconds >= 120) {
                throw TimeoutException('File transfer timed out');
              }
              length += chunk.length;
              if (length > (size ?? maxFileBytes)) {
                throw RangeError('File exceeds allowed size');
              }
              await output.writeFrom(chunk);
              progress?.call(length);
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
      final file = attachmentFile(name);
      if ((await file.stat()).size != length) {
        if (stopped?.call() == true) throw StateError('Cancelled');
        try {
          await temp.rename(file.path);
        } on FileSystemException {
          if ((await file.stat()).size != length) {
            rethrow; // A concurrent transfer won.
          }
        }
      }
      return name;
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<String> _putImage(List<int> bytes, [String? expected]) async {
    if (bytes.length > maxImageBytes) {
      throw const FormatException('Image exceeds 20 MB');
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
