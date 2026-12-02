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

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> open() async {
    await Directory(p.join(directory.path, 'cards')).create(recursive: true);
    await Directory(p.join(directory.path, 'images')).create(recursive: true);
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
