import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'core/image_import.dart';
import 'core/model.dart';
import 'core/notifications.dart';
import 'core/store.dart';
import 'core/sync.dart';

const native = MethodChannel('dev.nekoium.allium/files');

class PlatformServices with WindowListener, TrayListener {
  PlatformServices(this.store, {this.startHidden = false});
  final CardStore store;
  final bool startHidden;
  bool get isWindows => Platform.isWindows;
  bool get isAndroid => Platform.isAndroid;
  bool get canShare => isAndroid;
  final errors = StreamController<Object>.broadcast();
  final events = StreamController<String>.broadcast();
  DateTime _keepVisibleUntil = DateTime.fromMillisecondsSinceEpoch(0);
  bool pairingPrompt = false;
  bool modal = false;
  Future<bool> Function(String, int)? confirmLarge;
  Future<void> _dialogs = Future.value();
  bool _notifierReady = false;
  bool _desktopReady = false;
  bool? _backgroundSync;

  Future<void> updateBackgroundSync({bool force = false}) async {
    if (!Platform.isAndroid) return;
    final enabled = store.config.backgroundSync && store.config.hasActiveSync;
    if (!force && enabled == _backgroundSync) return;
    // Retry a restricted background start on the next foreground resume only.
    _backgroundSync = enabled;
    try {
      await native.invokeMethod<bool>('backgroundSync', enabled);
    } catch (_) {
      _backgroundSync = null;
      rethrow;
    }
  }

  Future<void> initialize() async {
    native.setMethodCallHandler((call) async {
      if (call.method == 'backgroundChanged') {
        events.add('systemChanged');
      } else if (call.method == 'activated') {
        _keepVisibleUntil = DateTime.now().add(const Duration(seconds: 2));
        if (Platform.isWindows) await show();
        events.add(call.arguments as String? ?? 'open');
      } else if (call.method == 'showWindow') {
        await show();
      } else if (call.method == 'toggleWindow') {
        await toggle();
      } else if (call.method == 'droppedFiles') {
        await _importPaths((call.arguments as List).cast<String>());
      } else if (call.method == 'importFiles') {
        await importStaged((call.arguments as List).cast<Map>());
      } else if (call.method == 'importText') {
        await _runImport(() => store.addText(call.arguments as String));
      } else if (call.method == 'importError') {
        errors.add(call.arguments ?? 'Cannot import file');
      }
    });
    if (Platform.isWindows) {
      await windowManager.ensureInitialized();
      _desktopReady = true;
      windowManager.addListener(this);
      await windowManager.waitUntilReadyToShow(
        const WindowOptions(
          size: Size(380, 548),
          minimumSize: Size(340, 400),
          center: true,
          title: 'Allium',
          backgroundColor: Color(0xFFF8F7FA),
          skipTaskbar: true,
          titleBarStyle: TitleBarStyle.hidden,
        ),
      );
      await windowManager.setPreventClose(true);
      if (!startHidden) await show();
      try {
        await native.invokeMethod<void>('registerHotkey');
      } catch (e) {
        errors.add(e);
      }
      trayManager.addListener(this);
      await trayManager.setIcon('assets/allium.ico');
      await trayManager.setToolTip('Allium');
    }
    try {
      await native.invokeMethod<void>('initNotifications');
      _notifierReady = true;
      if (store.config.notifications) await requestNotifications();
    } catch (e) {
      errors.add(e);
    }
    if (Platform.isAndroid) await native.invokeMethod<void>('initImports');
  }

  Future<String> deviceName() async {
    final name = Platform.isAndroid
        ? await native.invokeMethod<String>('deviceName')
        : Platform.localHostname;
    return (name == null || name.trim().isEmpty)
        ? 'Allium'
        : name.trim().substring(0, name.trim().length.clamp(0, 80));
  }

  Future<void> requestNotifications() async {
    if (Platform.isAndroid) {
      await native.invokeMethod<void>('requestNotifications');
    }
  }

  Future<void> notifyCards(CardNotification notification) async {
    if (!store.config.notifications || !_notifierReady) return;
    final card = notification.card;
    try {
      String? imagePath;
      if (card.image != null) {
        final file = store.imageFile(card.image!);
        if (await file.exists()) {
          final root = await file.parent.resolveSymbolicLinks();
          final path = await file.resolveSymbolicLinks();
          if (path.startsWith('$root${Platform.pathSeparator}')) {
            imagePath = path;
          }
        }
      }
      await native.invokeMethod<void>('notify', {
        'title': 'Allium',
        'body': notification.body,
        'kind': card.kind,
        'cardId': card.id,
        'imagePath': ?imagePath,
      });
    } catch (e) {
      errors.add(e);
    }
  }

  Future<void> notifyPairing(String name) async {
    if (!_notifierReady) return;
    try {
      if (Platform.isWindows &&
          await windowManager.isVisible() &&
          await windowManager.isFocused()) {
        return;
      }
      await native.invokeMethod<void>('notifyPairing', {
        'title': 'Pair with Allium',
        'body': notificationText(
          '$name wants to pair · Open Allium to compare codes',
        ),
      });
    } catch (e) {
      errors.add(e);
    }
  }

  Future<void> clearPairingNotification() async {
    if (_notifierReady) {
      await native.invokeMethod<void>('clearPairingNotification');
    }
  }

  Future<void> _runImport(Future<void> Function() import) async {
    try {
      await import();
    } catch (e) {
      if (!errors.isClosed) errors.add(e);
    }
  }

  Future<void> _importPaths(List<String> paths) async {
    final queue = paths.iterator;
    Future<void> worker() async {
      while (queue.moveNext()) {
        final path = queue.current;
        final file = File(path);
        if (await FileSystemEntity.type(path, followLinks: false) ==
            FileSystemEntityType.file) {
          await _runImport(() => importFile(file, p.basename(path)));
        }
      }
    }

    await Future.wait([worker(), worker()]);
  }

  Future<void> importStaged(List<Map> entries) async {
    for (final entry in entries) {
      final file = File(entry['path'] as String);
      try {
        await _runImport(
          () => importFile(
            file,
            entry['name'] as String,
            timestamp: (entry['started'] as num?)?.toDouble(),
            image: entry['image'] == true,
            staged: true,
          ),
        );
      } finally {
        if (await file.exists()) await file.delete();
      }
    }
  }

  Future<void> importFile(
    File file,
    String name, {
    bool image = false,
    bool staged = false,
    double? timestamp,
  }) async {
    final started = timestamp ?? store.clock();
    final length = await file.length();
    final isImage =
        image ||
        RegExp(
          r'\.(png|jpe?g|gif|webp|bmp|heic|heif|avif|tiff?|ico)$',
          caseSensitive: false,
        ).hasMatch(name);
    if (!await _approve(name, length)) return;
    if (isImage && length <= maxFileBytes) {
      try {
        final input = await file.open();
        final bytes = await input.read(length + 1).whenComplete(input.close);
        if (bytes.length != length) {
          throw const FormatException('Image size changed');
        }
        await _normalizeImage(bytes, name);
        return;
      } on FormatException catch (error) {
        if (error.message != 'Unsupported image') rethrow;
      }
    }
    await store.addAttachment(
      file,
      imagePreview: isImage,
      name: name,
      timestamp: started,
      confirmedSize: length > maxFileBytes ? length : null,
      staged: staged,
    );
  }

  Future<bool> _approve(String name, int length) async {
    if (length <= maxFileBytes) return true;
    if (store.config.mode != 'lan') {
      throw const FormatException('Folder files cannot exceed 20 MiB');
    }
    final answer = _dialogs.then(
      (_) async => await confirmLarge?.call(name, length) ?? false,
    );
    _dialogs = answer.then<void>((_) {}, onError: (Object _) {});
    return answer;
  }

  Future<void> _normalizeImage(Uint8List bytes, String name) async {
    final normalized = await importImage(bytes);
    if (normalized.length <= maxFileBytes) {
      await store.addInlineImage(normalized);
      return;
    }
    // Even a smaller BMP can expand past the threshold during conversion.
    final png = p.setExtension(name, '.png');
    if (await _approve(png, normalized.length)) {
      await store.addLargeImage(normalized, png);
    }
  }

  Future<void> importClipboardImage(Uint8List bytes) async {
    if (bytes.length <= maxFileBytes) {
      await _normalizeImage(bytes, 'Clipboard image');
      return;
    }
    var name = 'Clipboard image';
    try {
      name = '$name.${imageExtension(bytes)}';
    } on FormatException {
      // Windows supplies a BMP. Other platform codecs can still preview
      // formats outside the inline transport whitelist without transcoding.
      if (bytes[0] == 0x42 && bytes[1] == 0x4d) name = '$name.bmp';
    }
    if (await _approve(name, bytes.length)) {
      await store.addLargeImage(bytes, name);
    }
  }

  Future<void> paste() async {
    if (isWindows) {
      // Reading our own delayed DIB on Flutter's platform thread would
      // block the finishImage call that supplies it.
      while (_pendingImage != null) {
        await _pendingImage!.future;
      }
      final paths =
          await native.invokeListMethod<String>('clipboardFiles') ?? [];
      if (paths.isNotEmpty) {
        await _importPaths(paths);
        return;
      }
    }
    if (isAndroid && await native.invokeMethod<bool>('pasteFiles') == true) {
      return;
    }
    final image = await Pasteboard.image;
    if (image != null && image.isNotEmpty) {
      await importClipboardImage(image);
      return;
    }
    final text = await Clipboard.getData(Clipboard.kTextPlain);
    if (text?.text?.trim().isNotEmpty ?? false) {
      await store.addText(text!.text!);
    }
  }

  Future<void> attach() async {
    modal = true;
    try {
      if (isAndroid) {
        await native.invokeMethod<void>('pickFiles');
      } else {
        final result = await FilePicker.pickFiles(allowMultiple: true);
        await _importPaths(result?.paths.nonNulls.toList() ?? []);
      }
    } finally {
      modal = false;
      if (isWindows) await show();
    }
  }

  File _cardFile(CardRecord card) {
    if (store.pending(card)) throw StateError('File not ready');
    return card.file != null
        ? store.attachmentFile(card.file!)
        : store.imageFile(card.image!);
  }

  String _cardFileName(CardRecord card) =>
      card.name ?? 'Allium-${card.id}.${card.image!.split('.').last}';

  Future<void> share(CardRecord card) => native.invokeMethod<void>(
    'share',
    card.kind == 'text'
        ? {'text': card.text}
        : {'path': _cardFile(card).absolute.path, 'name': _cardFileName(card)},
  );

  static final _user32 = DynamicLibrary.open('user32.dll');
  static final _sequence = _user32
      .lookupFunction<Uint32 Function(), int Function()>(
        'GetClipboardSequenceNumber',
      );

  int clipboardSequence() => _sequence();
  int _copyId = 0;
  Completer<void>? _pendingImage;

  void _requireCurrent(int id) {
    if (id != _copyId) throw PlatformException(code: 'clipboard');
  }

  Future<void> copy(CardRecord card) async {
    final id = ++_copyId;
    if (!isWindows) {
      await Clipboard.setData(ClipboardData(text: card.text!));
      return;
    }
    // Sample at the click, not after a channel round trip or file export.
    final sequence = clipboardSequence();
    if (card.kind == 'text') {
      await native.invokeMethod<void>('copyText', [sequence, card.text!]);
      return;
    }
    if (card.kind == 'file') {
      final exported = await store.exportAttachment(card);
      _requireCurrent(id);
      await native.invokeMethod<void>('copyFile', [
        sequence,
        exported.absolute.path,
      ]);
      return;
    }
    final file = _cardFile(card);
    final pending = _pendingImage = Completer<void>();
    ui.Codec? codec;
    ui.Image? image;
    var reserved = false;
    try {
      await native.invokeMethod<void>('beginImage', [id, sequence]);
      reserved = true;
      final bytes = await file.readAsBytes();
      _requireCurrent(id);
      codec = await ui.instantiateImageCodec(bytes);
      image = (await codec.getNextFrame()).image;
      _requireCurrent(id);
      final pixels = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      _requireCurrent(id);
      if (pixels == null) throw StateError('Cannot decode image');
      await native.invokeMethod<void>('finishImage', [
        id,
        image.width,
        image.height,
        Uint8List.sublistView(pixels),
      ]);
      reserved = false;
    } finally {
      image?.dispose();
      codec?.dispose();
      try {
        if (reserved) await native.invokeMethod<void>('cancelImage', id);
      } finally {
        pending.complete();
        if (_pendingImage == pending) _pendingImage = null;
      }
    }
  }

  Future<String> download(CardRecord card) async {
    final file = _cardFile(card);
    final name = _cardFileName(card);
    if (isAndroid) {
      return (await native.invokeMethod<String>('download', {
        'path': file.absolute.path,
        'name': name,
      }))!;
    }
    final directory = await getDownloadsDirectory();
    if (directory == null) throw StateError('Downloads folder unavailable');
    await directory.create(recursive: true);
    var target = File(p.join(directory.path, name));
    var suffix = 1;
    while (true) {
      try {
        await target.create(exclusive: true);
        break;
      } on PathExistsException {
        target = File(
          p.join(
            directory.path,
            '${p.basenameWithoutExtension(name)} ($suffix)${p.extension(name)}',
          ),
        );
        suffix++;
      }
    }
    try {
      await store.space.run(
        directory,
        await file.length(),
        (_) => file.copy(target.path),
      );
      return target.path;
    } catch (_) {
      await target.delete();
      rethrow;
    }
  }

  Future<({bool enabled, bool blocked})> startup() async {
    final state = (await native.invokeMapMethod<String, bool>('getStartup'))!;
    return (enabled: state['enabled']!, blocked: state['blocked']!);
  }

  Future<void> openDownload(String destination) => native.invokeMethod<void>(
    'openDownload',
    isWindows ? p.dirname(destination) : destination,
  );

  Future<void> openSettings(String section) =>
      native.invokeMethod<void>('openSettings', section);

  Future<Map<String, bool>> systemState() async =>
      (await native.invokeMapMethod<String, bool>('systemState'))!;

  Future<void> setStartup(bool enabled) =>
      native.invokeMethod<void>('setStartup', enabled);

  Future<String?> selectFolder() async {
    modal = true;
    try {
      return Platform.isAndroid
          ? await native.invokeMethod<String>('chooseFolder')
          : await FilePicker.getDirectoryPath();
    } finally {
      modal = false;
      if (Platform.isWindows) await show();
    }
  }

  SyncFolder folder(String path) => Platform.isAndroid
      ? AndroidSyncFolder(path)
      : DirectorySyncFolder(Directory(path));
  Future<void> show() async {
    _keepVisibleUntil = DateTime.now().add(const Duration(seconds: 2));
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> toggle() async {
    if (await windowManager.isVisible()) {
      await windowManager.hide();
    } else {
      await show();
    }
  }

  @override
  void onWindowFocus() {
    if (!events.isClosed) events.add('systemChanged');
  }

  @override
  void onWindowBlur() {
    if (!modal && !pairingPrompt && DateTime.now().isAfter(_keepVisibleUntil)) {
      unawaited(windowManager.hide());
    }
  }

  @override
  void onWindowClose() {
    unawaited(windowManager.hide());
  }

  @override
  void onTrayIconMouseDown() {
    unawaited(show());
  }

  Future<void> dispose() async {
    native.setMethodCallHandler(null);
    if (_desktopReady) {
      windowManager.removeListener(this);
      trayManager.removeListener(this);
      await trayManager.destroy();
    }
    await events.close();
    await errors.close();
  }
}

class AndroidSyncFolder implements SyncFolder {
  AndroidSyncFolder(this.tree);
  final String tree;
  @override
  Future<List<String>> list(String subdirectory) async =>
      (await native.invokeListMethod<String>('list', {
        'tree': tree,
        'path': subdirectory,
      })) ??
      [];
  @override
  Future<List<int>?> read(String relativePath) => native
      .invokeMethod<Uint8List>('read', {'tree': tree, 'path': relativePath});
  @override
  Future<void> write(String relativePath, List<int> bytes) =>
      native.invokeMethod<void>('write', {
        'tree': tree,
        'path': relativePath,
        'bytes': Uint8List.fromList(bytes),
      });
  @override
  Future<void> delete(String relativePath) =>
      native.invokeMethod<void>('delete', {'tree': tree, 'path': relativePath});

  @override
  Future<Stream<List<int>>?> readAttachment(String name) async {
    final path = await native.invokeMethod<String>('readAttachment', {
      'tree': tree,
      'name': name,
    });
    if (path == null) return null;
    return _openTemporary(File(path));
  }

  Stream<List<int>> _openTemporary(File file) async* {
    try {
      yield* file.openRead();
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  @override
  Future<void> writeAttachment(String name, File source) =>
      native.invokeMethod<void>('writeAttachment', {
        'tree': tree,
        'name': name,
        'source': source.absolute.path,
      });

  @override
  Future<void> pruneAttachments(Set<String> retained) =>
      native.invokeMethod<void>('pruneAttachments', {
        'tree': tree,
        'retained': retained.toList(),
      });
}
