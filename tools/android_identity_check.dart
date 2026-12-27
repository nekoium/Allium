// Debug-only Android executable. Never install it over a user's application.
// See docs/security/README.md for the throwaway application ID and procedure.
import 'dart:convert';
import 'dart:io';

import 'package:allium/core/identity.dart';
import 'package:allium/core/model.dart';
import 'package:allium/main.dart' show openInbox;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kDebugMode || !Platform.isAndroid) {
    throw StateError('Android debug only');
  }
  final support = await getApplicationSupportDirectory();
  final local = await privateDirectory(support);
  const scope = '/dev.nekoium.allium.identitycheck/';
  if (!support.path.contains(scope) ||
      !local.path.endsWith('${scope}no_backup')) {
    throw StateError('Isolated identitycheck application required');
  }
  final expected = File('${support.path}/expected-pin');
  final store = await openInbox(support, privateDirectory: local);
  try {
    if (!await expected.exists()) {
      store.config.peers.add(Peer('127.0.0.1:1', 't' * 32, pin: 'a' * 64));
      await store.saveConfig();
      await expected.writeAsString(store.identity.pin, flush: true);
      debugPrint('ALLIUM_IDENTITY_CREATED');
    } else {
      if (await expected.readAsString() != store.identity.pin ||
          store.config.peers.single.key != 't' * 32) {
        throw StateError('Identity changed on relaunch');
      }
      final sealed = await store.privateFile.readAsBytes();
      if (latin1.decode(sealed).contains('PRIVATE KEY') ||
          latin1.decode(sealed).contains('t' * 32)) {
        throw StateError('Private fields exposed');
      }
      sealed.last ^= 1;
      try {
        await protectIdentity(sealed, false);
        throw StateError('Modified identity accepted');
      } on PlatformException catch (error) {
        if (error.code != 'identity') rethrow;
      }
      debugPrint('ALLIUM_IDENTITY_REOPEN_OK');
    }
  } finally {
    await store.close();
  }
}
