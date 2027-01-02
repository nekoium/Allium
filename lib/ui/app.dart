import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:window_manager/window_manager.dart';

import '../controller.dart';
import '../core/model.dart';
import '../core/space.dart';
import 'files.dart';
import 'card.dart';
import 'settings.dart';
import 'theme.dart';

class AlliumApp extends StatelessWidget {
  const AlliumApp({super.key, required this.controller});
  final AppController controller;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Allium',
    debugShowCheckedModeBanner: false,
    theme: alliumTheme(),
    home: InboxPage(controller: controller),
  );
}

class InboxPage extends StatefulWidget {
  const InboxPage({super.key, required this.controller});
  final AppController controller;
  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  final previews = RecentPreviews();
  final query = TextEditingController();
  final searchFocus = FocusNode();
  StreamSubscription<Object>? errors;
  bool settings = false;
  AppController get app => widget.controller;
  @override
  void initState() {
    super.initState();
    app.addListener(_refresh);
    app.platform.confirmLarge = _confirmLarge;
    errors = app.errors.stream.listen(_error);
    query.addListener(_refresh);
    if (app.platform.isMac) {
      app.platform.inboxCanBlur = () =>
          mounted && _current && !_editing && !(_suspended && _wasEditing);
      FocusManager.instance.addListener(_rememberEditor);
      FocusManager.instance.addEarlyKeyEventHandler(_macKey);
    } else {
      HardwareKeyboard.instance.addHandler(_key);
    }
  }

  Future<bool> _confirmLarge(String name, int bytes) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (context) => Dialog(
            insetPadding: const EdgeInsets.all(16),
            constraints: const BoxConstraints(maxWidth: 320),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            backgroundColor: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Send large file?',
                    style: TextStyle(
                      fontSize: 20,
                      height: 1.3,
                      fontWeight: FontWeight.w500,
                      color: aubergine,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          fileIcon,
                          const SizedBox(width: 8),
                          Expanded(child: Text(name)),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 29, top: 4),
                    child: Text(
                      fileSize(bytes),
                      style: const TextStyle(fontSize: 13, color: secondary),
                    ),
                  ),
                  const SizedBox(height: 16),
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    spacing: 8,
                    overflowAlignment: OverflowBarAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Send'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ) ??
        false;
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _notice(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
          persist: false,
          actionOverflowThreshold: .42,
          duration: const Duration(seconds: 4),
        ),
      );
  }

  void _error(Object error) => _notice(userMessage(error));

  Future<void> _download(CardRecord card) => app.run(() async {
    final path = await app.platform.download(card);
    if (app.platform.isIOS) {
      if (path.isNotEmpty) _notice('Saved to Files');
      return;
    }
    _notice(
      'Saved to Downloads',
      action: SnackBarAction(
        label: app.platform.isWindows || app.platform.isMac
            ? 'Open folder'
            : 'Open',
        onPressed: () => app.run(() => app.platform.openDownload(path)),
      ),
    );
  });

  bool get _current => ModalRoute.of(context)?.isCurrent == true;
  EditableText? get _editor => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<EditableText>();
  bool get _editing => searchFocus.hasFocus || _editor != null;

  // Desktop Flutter temporarily moves focus to the root scope on app
  // deactivation, before AppKit asks whether this panel should hide. Keep the
  // previous intent until Flutter restores focus; normal focus changes count.
  bool _wasEditing = false;
  bool get _suspended =>
      WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed &&
      FocusManager.instance.primaryFocus == FocusManager.instance.rootScope;

  void _rememberEditor() {
    if (!_suspended) _wasEditing = _editing;
  }

  Future<void> _paste() =>
      app.run(() => app.platform.createCard(app.platform.paste));

  // Route before Flutter's default Escape/DismissIntent. A dialog or a native
  // picker owns its keys; a draft in the inbox survives an explicit hide.
  KeyEventResult _macKey(KeyEvent event) {
    if (event is! KeyDownEvent || !_current || app.platform.modal) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (event.logicalKey == LogicalKeyboardKey.escape &&
        !app.platform.pairingPrompt &&
        (_editor?.controller.value.composing.isCollapsed ?? true)) {
      unawaited(app.run(app.platform.hidePanel));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyV &&
        keyboard.isMetaPressed &&
        !keyboard.isShiftPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isControlPressed &&
        !_editing &&
        !settings &&
        !app.platform.pairingPrompt) {
      unawaited(_paste());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _key(KeyEvent event) {
    if (!Platform.isWindows || event is! KeyDownEvent || !_current) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      unawaited(windowManager.hide());
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyV &&
        HardwareKeyboard.instance.isControlPressed &&
        !_editing &&
        !settings) {
      unawaited(app.run(app.platform.paste));
      return true;
    }
    return false;
  }

  Future<void> _submit() async {
    if (query.text.trim().isEmpty) return;
    final text = query.text;
    await app.run(() async {
      await app.platform.createCard(() => app.store.addText(text));
      if (mounted && query.text == text) query.clear();
    });
  }

  @override
  void dispose() {
    if (app.platform.isMac) {
      FocusManager.instance.removeListener(_rememberEditor);
      FocusManager.instance.removeEarlyKeyEventHandler(_macKey);
      app.platform.inboxCanBlur = null;
    } else {
      HardwareKeyboard.instance.removeHandler(_key);
    }
    app.platform.confirmLarge = null;
    app.removeListener(_refresh);
    app.setSettingsVisible(false);
    unawaited(errors?.cancel());
    query.removeListener(_refresh);
    previews.clear();
    query.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  void _closeSettings() {
    app.setSettingsVisible(false);
    setState(() => settings = false);
  }

  Widget _header() {
    final row = Row(
      children: [
        if (settings) ...[
          IconButton(
            tooltip: 'Back',
            onPressed: _closeSettings,
            icon: const Icon(Icons.arrow_back),
          ),
          const SizedBox(width: 4),
          const Text(
            'Settings',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w400),
          ),
        ] else ...[
          SvgPicture.asset('assets/allium.svg', width: 27, height: 27),
          const SizedBox(width: 9),
          const Text(
            'Allium',
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w500,
              color: aubergine,
            ),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Settings',
            onPressed: () {
              searchFocus.unfocus();
              app.setSettingsVisible(true);
              setState(() => settings = true);
            },
            icon: const Icon(Icons.settings, size: 22),
          ),
        ],
      ],
    );
    final desktop = app.platform.isWindows || app.platform.isMac;
    final header = Container(
      height: desktop ? 68 : 58,
      padding: EdgeInsets.fromLTRB(settings ? 8 : 20, desktop ? 8 : 0, 12, 0),
      child: row,
    );
    if (app.platform.isMac) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => unawaited(app.run(app.platform.dragPanel)),
        child: header,
      );
    }
    return Platform.isWindows ? DragToMoveArea(child: header) : header;
  }

  Widget _search() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: searchSurface,
        borderRadius: BorderRadius.circular(26),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 6, 6, 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const SizedBox(
              height: 40,
              child: Icon(Icons.search, size: 21, color: secondary),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Focus(
                // Only the editor should receive focus, not its key-handler wrapper.
                canRequestFocus: false,
                onKeyEvent: (_, event) {
                  if ((app.platform.isWindows || app.platform.isMac) &&
                      event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.enter &&
                      !HardwareKeyboard.instance.isShiftPressed &&
                      query.value.composing.isCollapsed) {
                    unawaited(_submit());
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: TextField(
                  controller: query,
                  focusNode: searchFocus,
                  minLines: 1,
                  maxLines: 4,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  style: const TextStyle(fontSize: 15, height: 22 / 15),
                  textAlignVertical: TextAlignVertical.center,
                  decoration: const InputDecoration(
                    hintText: 'Search',
                    hintStyle: TextStyle(color: secondary),
                    isCollapsed: true,
                    contentPadding: EdgeInsets.symmetric(vertical: 9),
                    border: InputBorder.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            if (query.text.isEmpty) ...[
              IconButton(
                tooltip: 'Paste',
                onPressed: _paste,
                icon: const Icon(Icons.content_paste, color: plum, size: 21),
              ),
              IconButton(
                tooltip: 'Attach',
                onPressed: () => app.run(app.platform.attach),
                icon: const Icon(Icons.attach_file, size: 21),
              ),
            ] else ...[
              IconButton(
                tooltip: 'Create card',
                onPressed: _submit,
                icon: const Icon(Icons.keyboard_return, color: plum, size: 21),
              ),
              IconButton(
                tooltip: 'Clear',
                onPressed: () {
                  query.clear();
                  searchFocus.unfocus();
                },
                icon: const Icon(Icons.close, size: 21),
              ),
            ],
          ],
        ),
      ),
    ),
  );
  Widget _stream() {
    final all = app.store.cards;
    final keyword = query.text.toLowerCase().trim();
    final cards = keyword.isEmpty
        ? all
        : all
              .where(
                (c) => (c.text ?? c.lookupName ?? '').toLowerCase().contains(
                  keyword,
                ),
              )
              .toList();
    return ReorderableListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      buildDefaultDragHandles: false,
      itemCount: cards.length,
      proxyDecorator: (child, _, animation) =>
          Material(color: Colors.transparent, child: child),
      onReorderItem: (oldIndex, newIndex) {
        final card = cards[oldIndex];
        final target = newIndex >= cards.length
            ? all.length - 1
            : all.indexWhere((c) => c.id == cards[newIndex].id);
        unawaited(app.run(() => app.store.move(card.id, target)));
      },
      itemBuilder: (context, index) {
        final card = cards[index];
        final body = Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: InboxCard(
            key: ValueKey('content-${card.id}'),
            card: card,
            store: app.store,
            previews: previews,
            focusSuspended: app.platform.isMac ? () => _suspended : null,
            index: index,
            onError: _error,
            progress: card.size == null ? null : app.progress(card.file!),
            retrying: card.size != null && app.retrying(card.file!),
            onRetry: () => app.run(() => app.retryTransfer(card)),
            onCancel: app.store.pending(card) && app.store.config.mode == 'lan'
                ? () => app.run(() => app.cancelTransfer(card))
                : null,
            onCopy:
                card.kind == 'text' ||
                    app.platform.isWindows ||
                    app.platform.isMac
                ? () => app.copy(card)
                : null,
            copying: app.copying == card,
            copied: app.copied == card,
            onDownload:
                card.file != null ||
                    ((app.platform.isAndroid || app.platform.isApple) &&
                        card.kind == 'image')
                ? () => _download(card)
                : null,
            onShare: app.platform.canShare
                ? () => app.run(() => app.platform.share(card))
                : null,
            onDelete: () => app.run(() => app.store.delete(card.id)),
            onEdit: (text) => app.run(() => app.store.edit(card.id, text)),
          ),
        );
        return ReorderableDelayedDragStartListener(
          key: ValueKey(card.id),
          index: index,
          enabled: keyword.isEmpty,
          child: body,
        );
      },
    );
  }

  Widget _pairingPrompt() {
    final pairing = app.pairing;
    final session = pairing.pending!;
    final code = session.code(app.store.deviceId);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Pair with ${session.peer.name}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 6),
          Center(
            child: Text(
              code,
              semanticsLabel: 'Verification code $code',
              style: const TextStyle(
                fontSize: 16,
                letterSpacing: 1,
                color: plum,
              ),
            ),
          ),
          Center(
            child: Text(
              session.allowed
                  ? 'Waiting for the other device to confirm'
                  : 'Compare codes on both devices',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: secondary),
            ),
          ),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            children: [
              if (session.allowed)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              TextButton(
                onPressed: () => app.run(pairing.cancel),
                child: Text(session.incoming ? 'Reject' : 'Cancel'),
              ),
              TextButton(
                onPressed: session.allowed ? null : pairing.allow,
                child: const Text('Allow'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !settings,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && settings) _closeSettings();
    },
    child: Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _header(),
            if (app.pairing.pending != null)
              Flexible(child: SingleChildScrollView(child: _pairingPrompt())),
            if (!settings) _search(),
            Expanded(
              child: settings ? SettingsPage(controller: app) : _stream(),
            ),
          ],
        ),
      ),
    ),
  );
}

String userMessage(Object error) {
  final reason = switch (error) {
    FormatException() => error.message,
    PlatformException() => error.message,
    String() => error,
    _ => null,
  };
  if (error is PlatformException && error.code == 'identity' ||
      error is StateError &&
          const {
            'Protected identity missing',
            'Cannot access protected Allium identity',
            'Identity verification failed',
          }.contains(error.message) ||
      reason == 'Cannot restore this device identity') {
    return 'Cannot open the device identity. Restore access to the original account and app files, then restart Allium.';
  }
  if (error is LowSpace || reason == const LowSpace().toString()) {
    return 'Not enough space';
  }
  if (error is PlatformException) {
    return switch (error.code) {
      'open' => 'Cannot open download',
      'settings' => 'Cannot open settings',
      'clipboard' => 'Clipboard unavailable',
      'hotkey' => 'Shortcut unavailable',
      'startup' => 'Cannot access startup settings',
      'share' => 'Cannot share file',
      _ => 'Cannot access file',
    };
  }
  if (error is FileSystemException) return 'Cannot access file';
  if (error is SocketException || error is TimeoutException) {
    return 'Connection lost';
  }
  const safe = {
    'Choose a separate sync folder',
    'Background sending unavailable. Keep Allium open to finish.',
    'Background sending paused. Keep Allium open to resume.',
    'Device still paired. Check local storage and try removing it again.',
    'Content synced. Could not remove old pairing data. Check folder access and retry.',
    'Cannot open link',
    'Unsupported image',
    'Folder files cannot exceed 20 MiB',
    'File size changed',
    'Large files require LAN mode',
    'Cannot import file',
    'Invalid Allium QR',
    'Update Allium on both devices and scan again',
    'Check device identity and update Allium on both devices',
    'Remove the old device before pairing again',
    'Pairing expired',
    'This is your device',
    'Too many peers',
    'Device identity changed',
    'Device key changed',
    'LAN pairing is unavailable',
  };
  return safe.contains(reason) ? reason! : 'Something went wrong. Try again.';
}
