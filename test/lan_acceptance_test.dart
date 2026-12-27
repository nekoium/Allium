import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tools/lan_check/fixture.dart';
import '../tools/lan_check/windows.dart';

void main() {
  const external = String.fromEnvironment('ALLIUM_LAN_RUN');
  if (external.isNotEmpty) return windowsCheck(external);
  test('LAN acceptance: compare both codes, transfer both ways, upgrade and revoke', () async {
    final tmp = await Directory('.tmp').create(recursive: true);
    final root = await tmp.createTemp('lan-');
    final host = Endpoint(Directory('${root.path}/host'), phone: false);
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
  }, timeout: const Timeout(Duration(minutes: 18)));
}
