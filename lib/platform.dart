import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'core/model.dart';
import 'core/store.dart';
import 'core/sync.dart';

const native = MethodChannel('dev.nekoium.allium/files');

class PlatformServices with WindowListener, TrayListener {
  PlatformServices(this.store);
  final CardStore store;
  final errors = StreamController<Object>.broadcast();
  StreamSubscription<List<SharedMediaFile>>? _sharing;
  StreamSubscription<CardRecord>? _received;
  bool modal = false;
  bool _notifierReady = false;
  bool _desktopReady = false;

  Future<void> initialize() async {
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
        () async {
          await windowManager.setPreventClose(true);
          await windowManager.show();
          await windowManager.focus();
        },
      );
      try {
        await hotKeyManager.register(
          HotKey(
            key: PhysicalKeyboardKey.space,
            modifiers: [HotKeyModifier.control, HotKeyModifier.shift],
            scope: HotKeyScope.system,
          ),
          keyDownHandler: (_) => unawaited(toggle()),
        );
      } catch (e) {
        errors.add(e);
      }
      trayManager.addListener(this);
      await trayManager.setIcon('assets/allium.ico');
      await trayManager.setToolTip('Allium');
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(key: 'open', label: 'Allium'),
            MenuItem.separator(),
            MenuItem(key: 'exit', label: 'Exit'),
          ],
        ),
      );
    }
    try {
      await native.invokeMethod<void>('initNotifications');
      _notifierReady = true;
      if (store.config.notifications) await requestNotifications();
    } catch (e) {
      errors.add(e);
    }
    _received = store.received.stream.listen((_) {
      unawaited(_notify());
    });
    if (Platform.isAndroid) {
      _sharing = ReceiveSharingIntent.instance.getMediaStream().listen((media) {
        unawaited(_consumeShare(media));
      }, onError: errors.add);
      await _consumeShare(
        await ReceiveSharingIntent.instance.getInitialMedia(),
      );
      await ReceiveSharingIntent.instance.reset();
    }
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

  Future<void> _notify() async {
    if (!store.config.notifications || !_notifierReady) return;
    try {
      await native.invokeMethod<void>('notify');
    } catch (e) {
      errors.add(e);
    }
  }

  Future<void> _consumeShare(List<SharedMediaFile> media) async {
    try {
      for (final item in media) {
        if (item.type == SharedMediaType.text ||
            item.type == SharedMediaType.url) {
          if (item.path.trim().isNotEmpty) await store.addText(item.path);
        } else if (item.type == SharedMediaType.image) {
          final file = File(item.path);
          if (await file.length() > maxImageBytes) {
            throw const FormatException('Image exceeds 20 MB');
          }
          await store.addImage(await file.readAsBytes());
        }
      }
    } catch (e) {
      errors.add(e);
    }
  }

  Future<void> paste() async {
    final image = await Pasteboard.image;
    if (image != null && image.isNotEmpty) {
      await store.addImage(image);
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
      final result = await FilePicker.pickFiles(
        type: FileType.image,
        allowMultiple: true,
      );
      for (final file in result?.files ?? <PlatformFile>[]) {
        if (file.size > maxImageBytes) {
          throw const FormatException('Image exceeds 20 MB');
        }
        if (file.path != null) {
          await store.addImage(await File(file.path!).readAsBytes());
        }
      }
    } finally {
      modal = false;
      if (Platform.isWindows) await show();
    }
  }

  Future<void> copyOrSave(CardRecord card) async {
    if (card.kind == 'text') {
      await Clipboard.setData(ClipboardData(text: card.text!));
      return;
    }
    final file = store.imageFile(card.image!);
    if (Platform.isAndroid) {
      await native.invokeMethod<void>('download', {
        'path': file.path,
        'name': 'Allium-${card.id}.${card.image!.split('.').last}',
      });
    } else {
      final bytes = await file.readAsBytes();
      // PNG is the interoperable native clipboard format (including Windows DIB).
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      try {
        await Pasteboard.writeImage(png!.buffer.asUint8List());
      } finally {
        frame.image.dispose();
        codec.dispose();
      }
    }
  }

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
  void onWindowBlur() {
    if (!modal) unawaited(windowManager.hide());
  }

  @override
  void onWindowClose() {
    unawaited(windowManager.hide());
  }

  @override
  void onTrayIconMouseDown() {
    unawaited(show());
  }

  @override
  void onTrayIconRightMouseDown() {
    unawaited(trayManager.popUpContextMenu());
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    if (menuItem.key == 'exit') {
      unawaited(windowManager.destroy());
    } else {
      unawaited(show());
    }
  }

  Future<void> dispose() async {
    await _sharing?.cancel();
    await _received?.cancel();
    if (_desktopReady) {
      windowManager.removeListener(this);
      trayManager.removeListener(this);
      await hotKeyManager.unregisterAll();
      await trayManager.destroy();
    }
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
}
