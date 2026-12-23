// Separate entry point in the disposable archive only. No control socket.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:allium/controller.dart';
import 'package:allium/core/model.dart';
import 'package:allium/main.dart' show openInbox;
import 'package:allium/platform.dart';
import 'package:allium/ui/app.dart';
import 'package:allium/ui/card.dart';
import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';

final side = Platform.isIOS ? 'Phone' : 'Mac';

class _Services extends PlatformServices {
  _Services(super.store);
  @override
  Future<String> deviceName() async => 'Live $side';
  @override
  Future<void> notifyPairing(String name) async {}
  @override
  Future<void> clearPairingNotification() async {}
  @override
  Future<void> requestNotifications() async {}
}

final boundary = GlobalKey();
late AppController app;
late Directory box;
final errors = <String>[];
final trace = <Map<String, Object>>[];
void traceFocus() {
  trace.add({
    'at': DateTime.now().microsecondsSinceEpoch,
    'event': 'focus',
    'canBlur': app.platform.canHideOnBlur,
  });
}

Iterable<EditableText> get fields =>
    elements.map((e) => e.widget).whereType<EditableText>();
String digest(List<int> data) => sha256.convert(data).toString();
String tag(String value) => digest(utf8.encode(value));

Iterable<Element> tree(Element node) sync* {
  yield node;
  final children = <Element>[];
  node.visitChildren(children.add);
  for (final child in children) {
    yield* tree(child);
  }
}

Iterable<Element> get elements => tree(boundary.currentContext! as Element);
bool visible(Element element) {
  final render = element.findRenderObject();
  if (render is! RenderBox ||
      !render.attached ||
      !render.hasSize ||
      render.size.isEmpty) {
    return false;
  }
  final root = boundary.currentContext!.findRenderObject()! as RenderBox;
  return (Offset.zero & root.size).contains(
    render.localToGlobal(render.size.center(Offset.zero)),
  );
}

String? label(Element e) {
  final w = e.widget;
  return w is RichText && visible(e) ? w.text.toPlainText() : null;
}

Future<Object?> state() async {
  final s = app.store, p = app.pairing;
  final code = p.pending?.code(s.deviceId);
  final painted = <String>[];
  for (final e in elements.where((e) => e.widget is InboxCard)) {
    final c = (e.widget as InboxCard).card;
    if (tree(e).any((child) {
      final widget = child.widget;
      if (c.image != null) {
        return widget is RawImage && widget.image != null && visible(child);
      }
      return label(child) == (c.text ?? c.name);
    })) {
      painted.add(c.id);
    }
  }
  final cards = <Object>[];
  for (final c in s.cards) {
    final file = c.file != null
        ? s.attachmentFile(c.file!)
        : c.image != null
        ? s.imageFile(c.image!)
        : null;
    cards.add({
      'id': c.id,
      'value': c.text ?? c.name ?? 'image',
      'revision': c.revision,
      'shown': painted.contains(c.id),
      'sha': file == null
          ? tag(c.text!)
          : await file.exists()
          ? digest(await file.readAsBytes())
          : null,
    });
  }
  return {
    'self': tag(s.deviceId),
    'lan': s.config.mode == 'lan' && p.running,
    'nearby': p.nearby.map((d) => tag(d.id)).toList(),
    'peers': s.config.peers.map((d) => tag(d.id!)).toList(),
    'pending': code != null,
    'code': code != null && elements.any((e) => label(e) == code)
        ? tag(code)
        : null,
    'cards': cards,
    'canBlur': app.platform.canHideOnBlur,
    'errors': errors.toList(),
    'editor': elements
        .where(
          (e) =>
              e.widget is EditableText &&
              (e.widget as EditableText).focusNode.hasFocus,
        )
        .length,
    'modal': elements.any((e) => label(e) == 'Send'),
    'fields': fields.map((w) => w.controller.text).toList(),
    'trace': trace.toList(),
    if (Platform.isMacOS)
      'window': await native.invokeMethod('liveWindow', 'state'),
  };
}

Future<Object?> command(Map<String, dynamic> request) async {
  final op = request['op'] as String;
  final arg = request['arg'] as String;
  final p = app.pairing, s = app.store;
  switch (op) {
    case 'state':
      return state();
    case 'discover':
      await p.setDiscovering(true);
    case 'pair':
      final peer = p.nearby.singleWhere((d) => tag(d.id) == arg);
      unawaited(
        p.pair(peer).catchError((Object e) {
          errors.add(e.runtimeType.toString());
        }),
      );
    case 'cancel':
      await p.cancel();
    case 'reject':
      await p.reject();
    case 'allow':
      if (tag(p.pending!.code(s.deviceId)) != arg) throw StateError('mismatch');
      p.allow();
    case 'text':
      await app.platform.createCard(() async {
        await s.addText(arg);
      });
    case 'expiring':
      await s.addText(arg, timestamp: s.clock() - ttlMs + 12000);
    case 'edit':
      await s.edit(request['id'] as String, arg);
    case 'delete':
      await s.delete(arg);
    case 'image':
      await s.addImage(base64Decode(arg));
    case 'files':
      for (final name in ['map', 'notes']) {
        final f = File('${box.path}/$name.txt');
        await f.writeAsString('$side $name\n' * 512);
        await s.addAttachment(f, name: '$side-$name.txt');
      }
    case 'limits':
      var refused = 0;
      try {
        await s.addText('x' * (maxTextLength + 1));
      } on FormatException {
        refused++;
      }
      try {
        await p.connectQr('allium://pair?v=1&data=invalid');
      } on FormatException {
        refused++;
      }
      return refused;
    case 'search':
      final field = elements
          .map((e) => e.widget)
          .whereType<EditableText>()
          .first;
      field.focusNode.requestFocus();
    case 'draft':
      final e = elements.whereType<StatefulElement>().singleWhere(
        (e) =>
            e.widget is EditableText &&
            (e.widget as EditableText).focusNode.hasFocus,
      );
      (e.state as EditableTextState).userUpdateTextEditingValue(
        TextEditingValue(
          text: arg,
          selection: TextSelection.collapsed(offset: arg.length),
        ),
        SelectionChangedCause.keyboard,
      );
    case 'reset':
      fields.first.controller.clear();
      trace.clear();
      await native.invokeMethod('liveWindow', 'reset');
    case 'unfocus':
      FocusManager.instance.primaryFocus?.unfocus();
    case 'editor':
      final line = elements.firstWhere((e) => label(e) == arg);
      line.findAncestorWidgetOfExactType<GestureDetector>()!.onTap!();
    case 'modal':
      unawaited(app.platform.confirmLarge!('Live.txt', 100000000).then((_) {}));
    case 'dismiss':
      Navigator.of(elements.firstWhere((e) => label(e) == 'Send')).pop(false);
    case 'native':
      return native.invokeMethod('liveWindow', arg);
    case 'menu':
      final menu = await native.invokeMethod<List<int>>('liveWindow', 'menu');
      await File('${box.path}/menu.png').writeAsBytes(menu!);
    case 'capture':
      final root =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await root.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await File('${box.path}/frame.png')
          .writeAsBytes(data!.buffer.asUint8List());
      final bytes = await native.invokeMethod<List<int>>(
        'liveWindow',
        'capture',
      );
      await File('${box.path}/window.png').writeAsBytes(bytes!);
    case 'quit':
      await app.close();
      exit(0);
    default:
      throw ArgumentError();
  }
  return true;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (await native.invokeMethod<bool>('liveCheck') != true) {
    throw StateError('Not a live archive');
  }
  box = await Directory('${Directory.systemTemp.path}/Live').create();
  final support = await getApplicationSupportDirectory();
  final store = await openInbox(Directory('${support.path}/Live'));
  store.config.notifications = false;
  app = AppController(store, _Services(store));
  app.errors.stream.listen((e) => errors.add(e.runtimeType.toString()));
  runApp(
    RepaintBoundary(
      key: boundary,
      child: AlliumApp(controller: app),
    ),
  );
  await WidgetsBinding.instance.endOfFrame;
  await app.start();
  if (Platform.isMacOS) {
    FocusManager.instance.addListener(traceFocus);
    await app.platform.show();
  }
  final incoming = File('${box.path}/command');
  while (true) {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    if (!await incoming.exists()) continue;
    final request =
        jsonDecode(await incoming.readAsString()) as Map<String, dynamic>;
    await incoming.delete();
    final reply = <String, Object?>{'seq': request['seq']};
    try {
      reply['result'] = await command(request);
    } catch (e) {
      reply['error'] = e.runtimeType.toString();
    }
    final temp = await File('${box.path}/next')
        .writeAsString(jsonEncode(reply));
    await temp.rename('${box.path}/reply');
  }
}
