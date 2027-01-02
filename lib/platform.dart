import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'cli.dart';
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
  bool get isIOS => Platform.isIOS;
  bool get isMac => Platform.isMacOS;
  bool get isApple => isIOS || isMac;
  bool get canShare => isAndroid || isApple;
  final errors = StreamController<Object>.broadcast();
  final events = StreamController<String>.broadcast();
  bool pairingPrompt = false;
  bool modal = false;
  bool Function()? inboxCanBlur;
  DateTime? keepVisibleUntil;
  int _creating = 0;

  bool get canHideOnBlur =>
      !modal &&
      !pairingPrompt &&
      _creating == 0 &&
      !(keepVisibleUntil?.isAfter(DateTime.now()) ?? false) &&
      inboxCanBlur?.call() == true;

  // Protect the full async import as well as the first moment of inspection.
  Future<void> createCard(Future<void> Function() action) async {
    if (!isMac) return action();
    _creating++;
    try {
      await action();
      keepVisibleUntil = DateTime.now().add(const Duration(seconds: 1));
    } finally {
      _creating--;
    }
  }

  Future<void> hidePanel() => native.invokeMethod<void>('hideFloatingWindow');
  Future<void> dragPanel() => native.invokeMethod<void>('dragFloatingWindow');
  Future<bool> Function(String, int)? confirmLarge;
  Future<void> _dialogs = Future.value();
  bool _notifierReady = false;
  bool _desktopReady = false;
  void Function(bool)? backgroundChanged;
  Future<SendScope?> Function()? beginSend;
  void Function(SendScope, CardRecord?)? finishSend;

  Future<bool> startSending() async =>
      await native.invokeMethod<bool>('backgroundSend') == true;

  Future<void> setBackgroundSession(bool start) async {
    final running = await native.invokeMethod<bool>('backgroundSync', start);
    if (start && running != true) {
      throw StateError('Android could not start background sync');
    }
  }

  Future<void> backgroundActivity() =>
      native.invokeMethod<void>('backgroundActivity');

  Future<void> initialize() async {
    native.setMethodCallHandler((call) async {
      if (call.method == 'cli' && isWindows) {
        return runCli(store, (call.arguments as List).cast<String>());
      } else if (call.method == 'canHideOnBlur' && isMac) {
        return canHideOnBlur;
      } else if (call.method == 'backgroundChanged') {
        backgroundChanged?.call(call.arguments == true);
        events.add('systemChanged');
      } else if (call.method == 'activated') {
        // The Windows runner already restored the window before notifying us.
        events.add(call.arguments as String? ?? 'open');
      } else if (call.method == 'showWindow') {
        await show();
      } else if (call.method == 'toggleWindow') {
        await toggle();
      } else if (call.method == 'droppedFiles') {
        await createCard(
          () => _importPaths((call.arguments as List).cast<String>()),
        );
      } else if (call.method == 'importFiles') {
        await importStaged((call.arguments as List).cast<Map>());
      } else if (call.method == 'importSharedText' && isIOS) {
        final entry = call.arguments as Map;
        await _runImport(
          () => store.addText(
            entry['text'] as String,
            timestamp: (entry['started'] as num).toDouble(),
          ),
        );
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
      if (!startHidden) await _prepareWindow();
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
      // On Apple platforms only the user's switch can trigger a prompt.
      if (!isApple && store.config.notifications) await requestNotifications();
    } catch (e) {
      errors.add(e);
    }
    if (isApple || Platform.isAndroid) {
      await native.invokeMethod<void>('initImports');
    }
  }

  Future<String> deviceName() async {
    final name = Platform.isAndroid || isApple
        ? await native.invokeMethod<String>('deviceName')
        : Platform.localHostname;
    return (name == null || name.trim().isEmpty)
        ? 'Allium'
        : name.trim().substring(0, name.trim().length.clamp(0, 80));
  }

  Future<void> requestNotifications() async {
    if (Platform.isAndroid || isApple) {
      await native.invokeMethod<void>('requestNotifications');
      if (isApple && !events.isClosed) events.add('systemChanged');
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
            sourceName: entry['sourceName'] as String?,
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
    String? sourceName,
    bool image = false,
    bool staged = false,
    double? timestamp,
  }) async {
    final started = timestamp ?? store.clock();
    // Display names supplied by share providers are untrusted, not paths.
    final original = imageBasename(sourceName ?? name);
    if (name.contains('/') || name.contains(r'\')) name = 'Allium-file';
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
        await _normalizeImage(
          bytes,
          name,
          sourceName: original,
          timestamp: isIOS ? timestamp : null,
        );
        return;
      } on FormatException catch (error) {
        if (error.message != 'Unsupported image') rethrow;
      }
    }
    await _saveApproved(
      length,
      (activity) => store.addAttachment(
        file,
        imagePreview: isImage,
        imageName: original,
        name: name,
        timestamp: started,
        confirmedSize: length > maxFileBytes ? length : null,
        staged: staged,
        activity: activity,
      ),
    );
  }

  // Only the explicit large-file Send confirmation authorizes this pass.
  // Promote before hashing, while the initiating Activity is still visible.
  Future<void> _saveApproved(
    int length,
    Future<CardRecord> Function(void Function()? activity) save,
  ) async {
    final scope = isAndroid && length > maxFileBytes
        ? await beginSend?.call()
        : null;
    CardRecord? card;
    try {
      card = await save(scope?.activity);
    } finally {
      if (scope != null) finishSend?.call(scope, card);
    }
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

  Future<void> _normalizeImage(
    Uint8List bytes,
    String name, {
    String? sourceName,
    double? timestamp,
  }) async {
    final normalized = await importImage(bytes);
    if (normalized.length <= maxFileBytes) {
      await store.addInlineImage(
        normalized,
        name: sourceName,
        timestamp: timestamp,
      );
      return;
    }
    // Even a smaller BMP can expand past the threshold during conversion.
    final png = p.setExtension(name, '.png');
    if (await _approve(png, normalized.length)) {
      await _saveApproved(
        normalized.length,
        (activity) => store.addLargeImage(
          normalized,
          png,
          sourceName: sourceName,
          activity: activity,
        ),
      );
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
      await _saveApproved(
        bytes.length,
        (activity) => store.addLargeImage(bytes, name, activity: activity),
      );
    }
  }

  Future<void> paste() async {
    if (isWindows || isMac) {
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
      if (isAndroid || isIOS) {
        await native.invokeMethod<void>('pickFiles');
      } else {
        final result = await FilePicker.pickFiles(allowMultiple: true);
        await createCard(
          () => _importPaths(result?.paths.nonNulls.toList() ?? []),
        );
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

  // Export an independent, correctly named copy, never the content-addressed
  // original: another app may retain or modify the file it receives.
  Future<File> _export(CardRecord card) => store.exportAttachment(card);

  Future<void> share(CardRecord card) async {
    if (card.kind == 'text') {
      return native.invokeMethod<void>('share', {'text': card.text});
    }
    final file = isApple ? await _export(card) : _cardFile(card);
    await native.invokeMethod<void>('share', {
      'path': file.absolute.path,
      'name': _cardFileName(card),
    });
  }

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
    if (isMac && card.kind != 'text') {
      final sequence = await native.invokeMethod<int>('clipboardSequence');
      final file = await _export(card);
      _requireCurrent(id);
      return native.invokeMethod<void>('copyFile', {
        'path': file.absolute.path,
        'image': card.kind == 'image',
        'sequence': sequence,
      });
    }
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
    if (isIOS) {
      final exported = await _export(card);
      return await native.invokeMethod<String>('download', {
            'path': exported.absolute.path,
            'name': name,
          }) ??
          '';
    }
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
      return Platform.isAndroid || isApple
          ? await native.invokeMethod<String>('chooseFolder')
          : await FilePicker.getDirectoryPath();
    } finally {
      modal = false;
      if (Platform.isWindows) await show();
    }
  }

  Future<void> syncSelectedFolder(
    String selection, {
    bool Function()? cancelled,
  }) async {
    if (isAndroid) {
      final generation = await native.invokeMethod<int>('folderGeneration');
      if (generation == null || cancelled?.call() == true) return;
      try {
        await syncFolder(
          store,
          AndroidSyncFolder(selection, generation),
          cancelled: cancelled,
        );
      } on PlatformException catch (error) {
        if (error.code != 'folder_cancelled') rethrow;
      }
      return;
    }
    if (!isApple) {
      return syncFolder(
        store,
        DirectorySyncFolder(Directory(selection)),
        cancelled: cancelled,
      );
    }
    // The bookmark stays device-local. Never treat a synced string as a path.
    final path = await native.invokeMethod<String>('beginFolder', selection);
    if (path == null) throw const FormatException('Folder unavailable');
    try {
      await syncFolder(store, DirectorySyncFolder(Directory(path)));
    } finally {
      await native.invokeMethod<void>('endFolder');
    }
  }

  // Each request runs in one native UI-thread turn, including the foreground
  // check. A queued blur must not hide a window that has since reactivated.
  Future<void> show() => _openWindow('showFloatingWindow');

  Future<void> toggle() async {
    if (!modal) await _openWindow('toggleFloatingWindow');
  }

  // The Windows plugin uses activating SetWindowPos calls for the title bar,
  // size and centering. Defer these until an explicit open on a tray launch.
  Future<void>? _preparing;
  bool _prepared = false;
  Future<void> _prepareWindow() async {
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
    _prepared = true;
  }

  Future<void> _openWindow(String method) async {
    if (Platform.isWindows && !_prepared) {
      await (_preparing ??= _prepareWindow().whenComplete(
        () => _preparing = null,
      ));
    }
    await native.invokeMethod<void>(method);
  }

  @override
  void onWindowFocus() {
    if (!events.isClosed) events.add('systemChanged');
  }

  @override
  void onWindowBlur() {
    if (!modal && !pairingPrompt) {
      unawaited(native.invokeMethod<void>('hideIfExternal'));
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
  AndroidSyncFolder(this.tree, this.generation);
  final String tree;
  final int generation;
  Map<String, Object> get _pass => {'tree': tree, 'generation': generation};
  @override
  Future<List<String>> list(String subdirectory) async =>
      (await native.invokeListMethod<String>('list', {
        ..._pass,
        'path': subdirectory,
      })) ??
      [];
  @override
  Future<List<int>?> read(String relativePath) =>
      native.invokeMethod<Uint8List>('read', {..._pass, 'path': relativePath});
  @override
  Future<void> write(String relativePath, List<int> bytes) =>
      native.invokeMethod<void>('write', {
        ..._pass,
        'path': relativePath,
        'bytes': Uint8List.fromList(bytes),
      });
  @override
  Future<void> delete(String relativePath) =>
      native.invokeMethod<void>('delete', {..._pass, 'path': relativePath});

  @override
  Future<void> removeLegacyConfig(List<int> expected) =>
      native.invokeMethod<void>('removeLegacyConfig', {
        ..._pass,
        'digest': Uint8List.fromList(sha256.convert(expected).bytes),
      });

  @override
  Future<Stream<List<int>>?> readAttachment(String name) async {
    final path = await native.invokeMethod<String>('readAttachment', {
      ..._pass,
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
        ..._pass,
        'name': name,
        'source': source.absolute.path,
      });

  @override
  Future<void> pruneAttachments(Set<String> retained) =>
      native.invokeMethod<void>('pruneAttachments', {
        ..._pass,
        'retained': retained.toList(),
      });
}
