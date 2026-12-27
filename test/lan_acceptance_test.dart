import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tools/lan_check/fixture.dart';

void main() {
  test('LAN acceptance: compare both codes, transfer both ways, upgrade and revoke', () async {
    const external = String.fromEnvironment('ALLIUM_LAN_RUN');
    if (external.isNotEmpty && !RegExp(r'^[a-f0-9]{16}$').hasMatch(external)) {
      throw ArgumentError('Invalid fixture ID');
    }
    final tmp = await Directory('.tmp').create(recursive: true);
    final root = external.isEmpty
        ? await tmp.createTemp('lan-')
        : Directory('.tmp/lan-$external');
    final host = Endpoint(Directory('${root.path}/host'), phone: false);
    if (external.isNotEmpty) {
      if (!Platform.isWindows || !await File('${root.path}/driver').exists()) {
        throw StateError('Use the isolated Windows driver');
      }
      await host.initial();
      await host.reconnect();
      return;
    }
    addTearDown(() => root.delete(recursive: true));
    // Exercise the same gate sequence on host CI without claiming device coverage.
    final phone = Endpoint(Directory('${root.path}/phone'), phone: true);
    final windows = host.initial();
    await host.wait('endpoint');
    await phone.signal('endpoint', await host.file('endpoint').readAsString());
    final android = phone.initial();
    for (final e in [host, phone]) {
      await e.wait('comparison');
    }
    expect(
      await host.file('comparison').readAsString(),
      await phone.file('comparison').readAsString(),
    );
    for (final e in [host, phone]) {
      await e.signal('allow');
    }
    for (final e in [host, phone]) {
      await e.wait('received');
    }
    for (final e in [host, phone]) {
      await e.signal('both');
    }
    await Future.wait([windows, android]);
    final reopen = host.reconnect();
    await host.wait('listening');
    await phone.reconnect();
    await host.signal('finish');
    await reopen;
    expect(await host.file('done').exists(), isTrue);
    expect(await phone.file('done').exists(), isTrue);
  }, timeout: const Timeout(Duration(minutes: 6)));
}
