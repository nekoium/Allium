import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'core/model.dart';
import 'core/space.dart';
import 'core/store.dart';

typedef _Result = Map<String, Object?>;

class _Failure implements Exception {
  const _Failure(this.code, this.reason);
  final int code;
  final String reason;
}

const _usage = _Failure(2, 'usage');
const _missing = _Failure(3, 'not_found');
const _confirm = _Failure(4, 'confirmation_required');

/// The first byte is the exit code. The runner forwards only the remaining
/// UTF-8 payload, never Flutter logs, to the caller's stdout or stderr.
Future<String> runCli(CardStore store, List<String> request) async {
  final args = request.skip(1).toList();
  final json = args.isNotEmpty && args.last == '--json';
  if (json) args.removeLast();
  final sent = <_Result>[];
  String reply(int code, _Result body) =>
      '$code${json ? jsonEncode(body) : const JsonEncoder.withIndent('  ').convert(body)}';
  String error(_Failure failure) => reply(failure.code, {
    'error': failure.reason,
    if (sent.isNotEmpty) 'sent': sent,
  });
  try {
    if (args.isEmpty) throw _usage;
    final command = args.removeAt(0);
    final cli = _Inbox(store, request.first);
    final result = switch (command) {
      'status' when args.isEmpty => {
        'mode': store.config.mode,
        'configured': store.config.hasActiveSync,
        'cards': store.cards.length,
        'pending': store.cards.where(store.pending).length,
      },
      'send' => await cli.send(args, sent),
      'list' || 'search' => cli.list(args, search: command == 'search'),
      'get' || 'delete' => await cli.byId(command, args),
      _ => throw _usage,
    };
    return reply(0, result);
  } on _Failure catch (e) {
    return error(e);
  } on LowSpace {
    return error(const _Failure(5, 'low_space'));
  } on FormatException {
    return error(const _Failure(2, 'invalid_input'));
  } on FileSystemException {
    return error(const _Failure(5, 'io_error'));
  } catch (_) {
    return error(const _Failure(5, 'operation_failed'));
  }
}

class _Inbox {
  _Inbox(this.store, this.cwd);
  final CardStore store;
  final String cwd;

  File path(String value) {
    if (value.trim().isEmpty || value.startsWith('--')) throw _usage;
    return File(p.normalize(p.join(cwd, value)));
  }

  _Result card(CardRecord c, {bool full = false}) => {
    'id': c.id,
    'type': c.kind,
    'timestamp': c.timestamp,
    'expires': c.timestamp + ttlMs,
    'pending': store.pending(c),
    if (c.lookupName != null) 'name': c.lookupName,
    if (c.text != null)
      'text': full ? c.text : String.fromCharCodes(c.text!.runes.take(120)),
  };

  _Result list(List<String> args, {required bool search}) {
    var query = '';
    if (search) {
      if (args.isEmpty || args.first.trim().isEmpty) throw _usage;
      query = args.removeAt(0).toLowerCase();
    }
    String? type;
    int? limit;
    DateTime? since;
    while (args.length >= 2) {
      final flag = args.removeAt(0);
      final value = args.removeAt(0);
      switch (flag) {
        case '--type'
            when type == null &&
                const ['image', 'file', 'text'].contains(value):
          type = value;
        case '--limit' when limit == null:
          limit = int.tryParse(value);
          if (limit == null || limit <= 0) throw _usage;
        case '--since' when since == null:
          since = DateTime.tryParse(value);
          if (since == null) throw _usage;
        default:
          throw _usage;
      }
    }
    if (args.isNotEmpty) throw _usage;
    final matches = store.cards.where(
      (c) =>
          (type == null || c.kind == type) &&
          (since == null || c.timestamp >= since.millisecondsSinceEpoch) &&
          (c.text ?? c.lookupName ?? '').toLowerCase().contains(query),
    );
    return {
      'cards': (limit == null ? matches : matches.take(limit))
          .map(card)
          .toList(),
    };
  }

  Future<_Result> send(List<String> args, List<_Result> sent) async {
    if (args.length == 2 && args.first == '--text') {
      sent.add(card(await store.addText(args.last)));
    } else {
      final confirmed = args.remove('--confirm-large');
      if (args.isEmpty || args.length.isOdd) throw _usage;
      final inputs = <({File file, bool image, int size})>[];
      for (var i = 0; i < args.length; i += 2) {
        if (args[i] != '--file' && args[i] != '--image') throw _usage;
        final file = path(args[i + 1]);
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file) throw _missing;
        if (stat.size > maxFileBytes) {
          if (store.config.mode != 'lan') {
            throw const _Failure(2, 'folder_limit');
          }
          if (!confirmed) throw _confirm;
        }
        inputs.add((file: file, image: args[i] == '--image', size: stat.size));
      }
      for (final input in inputs) {
        final large = input.size > maxFileBytes;
        final imageName = input.image ? p.basename(input.file.path) : null;
        if (input.image && !large) {
          final handle = await input.file.open();
          final bytes = await handle
              .read(input.size + 1)
              .whenComplete(handle.close);
          if (bytes.length != input.size) {
            throw const _Failure(5, 'source_changed');
          }
          sent.add(card(await store.addImage(bytes, name: imageName)));
        } else {
          final record = await store.addAttachment(
            input.file,
            confirmedSize: large ? input.size : null,
            imagePreview: input.image,
            imageName: imageName,
          );
          sent.add(card(store.cards.firstWhere((c) => c.id == record.id)));
        }
      }
    }
    return {'sent': sent, 'delivery': 'local'};
  }

  Future<_Result> byId(String command, List<String> args) async {
    if (args.isEmpty || !idPattern.hasMatch(args.first)) throw _usage;
    final id = args.removeAt(0);
    if (command == 'delete') {
      if (args.isEmpty) throw _confirm;
      if (args.length != 1 || args.single != '--yes') throw _usage;
    } else if (args.isNotEmpty &&
        (args.length != 2 || args.first != '--export')) {
      throw _usage;
    }
    final record = store.cards.where((c) => c.id == id).firstOrNull;
    if (record == null) throw _missing;
    if (command == 'delete') {
      await store.delete(id);
      return {'deleted': id};
    }
    if (args.isNotEmpty) await export(record, path(args.last));
    return {
      'card': card(record, full: true),
      if (args.isNotEmpty) 'exported': true,
    };
  }

  Future<void> export(CardRecord record, File target) async {
    if (store.pending(record)) throw const _Failure(5, 'pending');
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const _Failure(5, 'destination_exists');
    }
    File? source;
    if (record.text == null) {
      source = await store.exportAttachment(record);
      final digest = await sha256.bind(source.openRead()).single;
      if ('$digest' != (record.file ?? record.image)!.split('.').first) {
        throw const _Failure(5, 'integrity_error');
      }
    }
    await target.create(exclusive: true);
    try {
      if (source != null) {
        await source.openRead().pipe(target.openWrite());
      } else {
        await target.writeAsString(record.text!);
      }
    } catch (_) {
      await target.delete();
      rethrow;
    }
  }
}
