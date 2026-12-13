import 'dart:io';

import 'package:path/path.dart' as p;

class LowSpace implements Exception {
  const LowSpace();
  @override
  String toString() => 'Not enough storage. Free space and retry.';
}

/// Available space already excludes bytes written. Reserve only outstanding
/// bytes, and release the reservation on every exit including cancellation.
class DiskSpace {
  Future<int?> Function(Directory)? available;
  Future<bool> Function(int)? adjust;
  final _reserved = <String, int>{};

  Future<T> run<T>(
    Directory directory,
    int bytes,
    Future<T> Function(void Function(int)) write,
  ) async {
    final volume = p.rootPrefix(directory.absolute.path).toLowerCase();
    final free = await available?.call(directory);
    final reserved = _reserved[volume] ?? 0;
    if (free != null && bytes > free - reserved) throw const LowSpace();
    final native = adjust;
    if (native != null && !await native(bytes)) throw const LowSpace();
    var nativeRemaining = bytes;
    var remaining = bytes;
    _reserved[volume] = reserved + remaining;
    void release(int n) {
      if (n > remaining) n = remaining;
      _reserved[volume] = _reserved[volume]! - n;
      remaining -= n;
      if (native != null && nativeRemaining - remaining >= 4 * 1024 * 1024) {
        native(remaining - nativeRemaining).ignore();
        nativeRemaining = remaining;
      }
    }

    try {
      return await write(release);
    } on FileSystemException catch (error) {
      if (const {28, 39, 112}.contains(error.osError?.errorCode)) {
        throw const LowSpace();
      }
      rethrow;
    } finally {
      _reserved[volume] = _reserved[volume]! - remaining;
      if (native != null && nativeRemaining > 0) await native(-nativeRemaining);
    }
  }
}
