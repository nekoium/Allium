import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;

/// The content address and declared size identify both files. Never advertise
/// bytes until their block digest has been checked against disk after a stop.
class PartialFile {
  PartialFile(File target, this.size)
    : data = File('${target.path}.$size.part'),
      journal = File('${target.path}.$size.blocks');

  static const blockSize = 1024 * 1024;
  static const digestSize = 32;
  final File data, journal;
  final int size;

  Future<void> discard() async {
    for (final file in [journal, data]) {
      if (await file.exists()) await file.delete();
    }
  }

  Future<int> recover(bool Function() stopped) async {
    if (!await data.exists() ||
        !await journal.exists() ||
        await data.length() > size) {
      await discard();
      return 0;
    }
    final input = await data.open();
    var offset = 0;
    try {
      final hashes = await journal.open();
      try {
        // Keep at least one byte for the final request, even after a crash
        // between writing the last block and publishing the file.
        while (size - offset > blockSize) {
          if (stopped()) throw StateError('Transfer stopped');
          final expected = await hashes.read(digestSize);
          if (expected.length != digestSize) break;
          final bytes = await input.read(blockSize);
          if (bytes.length != blockSize ||
              !listEquals(sha256.convert(bytes).bytes, expected)) {
            break;
          }
          offset += blockSize;
        }
      } finally {
        await hashes.close();
      }
    } finally {
      await input.close();
    }
    return offset;
  }

  Future<void> append(
    int offset,
    Stream<List<int>> bytes,
    void Function(int) progress,
    bool Function() stopped, [
    Future<void>? abort,
  ]) async {
    if (offset < 0 || offset >= size || offset % blockSize != 0) {
      throw const FormatException('Invalid file offset');
    }
    final file = await data.open(mode: FileMode.append);
    try {
      final hashes = await journal.open(mode: FileMode.append);
      try {
        final hashLength = offset ~/ blockSize * digestSize;
        if (await file.length() < offset ||
            await hashes.length() < hashLength) {
          throw const FormatException('Partial file changed');
        }
        await file.truncate(offset);
        await file.setPosition(offset);
        await hashes.truncate(hashLength);
        await hashes.setPosition(hashLength);
        final block = Uint8List(blockSize);
        var used = 0;
        var count = offset;
        final input = StreamIterator(
          bytes.timeout(const Duration(seconds: 30)),
        );
        // A stalled PUT might not emit another chunk to check stopped().
        abort?.then((_) => input.cancel()).ignore();
        try {
          while (await input.moveNext()) {
            final chunk = input.current;
            if (stopped()) throw StateError('Transfer stopped');
            if (chunk.length > size - count) {
              throw const FormatException('Too many file bytes');
            }
            await file.writeFrom(chunk);
            for (var i = 0; i < chunk.length;) {
              final n = (chunk.length - i).clamp(0, blockSize - used);
              block.setRange(used, used + n, chunk, i);
              i += n;
              used += n;
              if (used == blockSize) {
                await hashes.writeFrom(sha256.convert(block).bytes);
                used = 0;
              }
            }
            count += chunk.length;
            progress(count);
          }
        } finally {
          await input.cancel();
        }
        if (count != size) throw const HttpException('Incomplete transfer');
        await file.flush();
      } finally {
        await hashes.close();
      }
    } finally {
      await file.close();
    }
  }
}
