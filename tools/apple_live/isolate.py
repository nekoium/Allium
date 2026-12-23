"""Constrain transport in a throwaway source archive, never in production."""
from pathlib import Path
import random

assert Path('.live-archive').exists() and not Path('.git').exists()
run = Path('.live-id').read_text().strip()
base = 'dev.nekoium.allium.live.' + run


def change(path, needle, replacement, count=1):
    file = Path(path)
    src = file.read_text()
    if src.count(needle) != count:
        raise ValueError(f'{path}: unexpected {needle}')
    file.write_text(src.replace(needle, replacement))


for name, count in [('Allium.entitlements', 1), ('InboxImport.swift', 1),
                    ('Runner.xcodeproj/project.pbxproj', 9)]:
    change('ios/' + name, 'dev.nekoium.allium', base + '.phone', count)
with open('macos/Runner/Configs/AppInfo.xcconfig', 'a') as config:
    config.write('\nPRODUCT_BUNDLE_IDENTIFIER = ' + base + '.mac\n')

# Real UDP hello/reply on two distinct receiving ports (same kernel),
# no discovery traffic on other interfaces, no direct HTTP endpoint handoff.
ports = random.SystemRandom().sample(range(30000, 48000), 4)
pair = 'lib/core/pairing.dart'
change(pair, 'const discoveryPort = 9528;',
       f'final discoveryPort = Platform.isIOS ? {ports[0]} : {ports[1]};')
change(pair, 'discoveryAddress ?? InternetAddress.anyIPv4', 'InternetAddress.loopbackIPv4')
change(pair, "InternetAddress('255.255.255.255'),\n          discoveryPort,",
       f'InternetAddress.loopbackIPv4,\n          Platform.isIOS ? {ports[1]} : {ports[0]},')
change(pair, '''final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    final ips = localIpv4Addresses(
      interfaces.map((i) => (name: i.name, addresses: i.addresses)),
    );''', "final ips = ['127.0.0.1'];")
# The receiver now shares the sender's address instead of binding ANY.
change(pair, '_sockets.any((socket)', '_sockets.skip(1).any((socket)')
change(pair, 'address.address != ip ||', "address.address != ip || ip != '127.0.0.1' ||")
change('lib/controller.dart', 'await lan.start();',
       f'await lan.start(address: InternetAddress.loopbackIPv4, port: Platform.isIOS ? {ports[2]} : {ports[3]});')
window = 'macos/Runner/MainFlutterWindow.swift'
for target, suffix in [(window, 'mac'), ('ios/Runner/AppDelegate.swift', 'phone')]:
    change(target, 'case "acceptanceCheck":',
           f'case "liveCheck": result(Bundle.main.bundleIdentifier == "{base}.{suffix}")\n    case "acceptanceCheck":')
change(window, 'if installHandler(), RegisterEventHotKey', 'if false, installHandler(), RegisterEventHotKey')
change(window, '  override func resignKey() {', '''  private var liveTrace: [[String: Any]] = []
  private func stamp(_ event: String) {
    liveTrace.append(["at": Int64(Date().timeIntervalSince1970 * 1000000), "event": event])
  }
  override func resignKey() {
    stamp("resign-start")''')
change(window, '    super.resignKey()', '    super.resignKey()\n    stamp("resign-super-returned")')
change(window, '      guard let self, answer as? Bool', '''      self?.stamp(answer as? Bool == true ? "canHide-true" : "canHide-false")
      guard let self, answer as? Bool''')
change(window, '    statusMenuOpen = true', '''    showLiveMenu(button)
  }
  private var liveMenu: NSMenu?
  private var liveMenuData: Data?
  private func showLiveMenu(_ button: NSStatusBarButton) {
    statusMenuOpen = true''')
change(window, '    menu.popUp(', '''    liveMenu = menu
    defer { liveMenu = nil }
    menu.popUp(''')
change(window, 'case "deviceName":', Path('tools/apple_live/window.swift.in').read_text() + '    case "deviceName":')
