import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';
import 'package:url_launcher/url_launcher.dart';

import '../controller.dart';
import '../core/pairing.dart';
import '../core/sync.dart';
import 'qr_scanner.dart';
import 'theme.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.controller});
  final AppController controller;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  Map<String, bool>? system;
  StreamSubscription<String>? changes;
  int revision = 0;
  bool showQr = false, changingStartup = false;
  String? scanned;
  ({bool enabled, bool blocked})? startup;
  AppController get app => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    changes = app.platform.events.stream
        .where((event) => event == 'systemChanged')
        .listen((_) => _refresh());
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(changes?.cancel());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _refresh() {
    if (app.platform.isWindows) unawaited(app.run(_readStartup));
    if (app.platform.isAndroid || app.platform.isApple) {
      unawaited(app.run(_readSystem));
    }
  }

  Future<void> _readSystem() async {
    final request = ++revision;
    final value = await app.platform.systemState();
    if (mounted && request == revision) setState(() => system = value);
  }

  Widget _blocked(String message, String section) => Padding(
    padding: const EdgeInsets.only(left: 4),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(message, style: const TextStyle(color: secondary, fontSize: 13)),
        TextButton(
          onPressed: () => app.run(() => app.platform.openSettings(section)),
          child: const Text('Open settings'),
        ),
      ],
    ),
  );

  bool changingSession = false;

  Future<void> _background(bool start) async {
    setState(() => changingSession = true);
    try {
      await app.run(() => app.setBackgroundSession(start));
      if (mounted) await _readSystem();
    } finally {
      if (mounted) setState(() => changingSession = false);
    }
  }

  Future<void> _readStartup() async {
    final request = ++revision;
    final value = await app.platform.startup();
    if (mounted && request == revision) setState(() => startup = value);
  }

  Future<void> _setStartup(bool enabled) async {
    setState(() => changingStartup = true);
    try {
      await app.run(() async {
        await app.platform.setStartup(enabled);
        await _readStartup();
      });
    } finally {
      if (mounted) setState(() => changingStartup = false);
    }
  }

  Future<void> _openPrivacyPolicy() async {
    try {
      if (await launchUrl(
        Uri.parse('https://github.com/nekoium/Allium/blob/main/PRIVACY.md'),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } on Exception {
      // A missing browser can either throw or return false.
    }
    throw const FormatException('Cannot open link');
  }

  Future<void> _scan() async {
    final value = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const QrScannerPage()));
    if (value == null || !mounted) return;
    await app.run(() async {
      final (device, _) = decodePairingQr(value);
      if (device.id == app.store.deviceId) {
        throw const FormatException('This is your device');
      }
      setState(() => scanned = value);
    });
  }

  Widget _label(String text, [Widget? action]) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
    child: Row(
      children: [
        Text(
          text,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: plum,
          ),
        ),
        const Spacer(),
        ?action,
      ],
    ),
  );

  Widget _identity(
    String name,
    String addresses, {
    PeerConnectionStatus? status,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (status != null)
        PeerStatusIndicator(status: status, name: name, addresses: addresses)
      else ...[
        Text(
          name,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 3),
        Text(addresses, style: const TextStyle(fontSize: 13, color: secondary)),
      ],
    ],
  );

  Widget _device(
    String name,
    String addresses,
    Widget action, {
    PeerConnectionStatus? status,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 6, 0, 10),
    child: Row(
      children: [
        Expanded(child: _identity(name, addresses, status: status)),
        const SizedBox(width: 8),
        action,
      ],
    ),
  );

  Widget _inline(List<Widget> children) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: 6, bottom: 16),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final config = app.store.config;
    final apple = app.platform.isApple;
    final denied =
        (app.platform.isAndroid && system?['notifications'] == false) ||
        (apple && system?['denied'] == true);
    final loading = (app.platform.isAndroid || apple) && system == null;
    final restricted = system?['restricted'] == true;
    final running = system?['running'] == true;
    final hidden = system?['syncVisible'] == false;
    final canStart = config.hasActiveSync && !loading && !restricted && !hidden;
    final pairing = app.pairing;
    final self = pairing.self;
    final pending = pairing.pending;
    final nearby = pairing.nearby;
    final scannedDevice = scanned == null ? null : decodePairingQr(scanned!).$1;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Row(
          children: [
            const Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: 4),
                child: Text('Notifications'),
              ),
            ),
            Switch(
              value:
                  config.notifications &&
                  !denied &&
                  !loading &&
                  (!apple || system?['notifications'] == true),
              onChanged: denied || loading
                  ? null
                  : (value) {
                      config.notifications = value;
                      unawaited(
                        app.run(() async {
                          await app.store.saveConfig();
                          if (value) await app.platform.requestNotifications();
                        }),
                      );
                    },
            ),
          ],
        ),
        if (denied)
          _blocked(
            apple
                ? 'Notifications disabled'
                : 'Notifications disabled by Android',
            'notifications',
          ),
        if (app.platform.isAndroid) ...[
          Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Background sync'),
                      Text(
                        system?['sending'] == true
                            ? 'Sending files'
                            : running
                            ? 'Syncing · Up to 15 minutes'
                            : config.hasActiveSync
                            ? 'One sync · Up to 15 minutes'
                            : config.mode == 'lan'
                            ? 'Pair a device first'
                            : 'Choose a folder first',
                        style: const TextStyle(color: secondary, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
              TextButton(
                onPressed: changingSession || (!running && !canStart)
                    ? null
                    : () => _background(!running),
                child: Text(running ? 'Stop' : 'Start'),
              ),
            ],
          ),
          if (hidden && !denied)
            _blocked('Allow the sync notification', 'notifications'),
          if (restricted) _blocked('Restricted by Android', 'background'),
        ],
        if (app.platform.isWindows) ...[
          Row(
            children: [
              const Expanded(
                child: Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Text('Launch at startup'),
                ),
              ),
              Tooltip(
                message: startup?.blocked == true
                    ? 'Disabled in Windows Startup apps'
                    : 'Launch at startup',
                child: Switch(
                  value: startup?.enabled == true && !startup!.blocked,
                  onChanged:
                      startup == null || startup!.blocked || changingStartup
                      ? null
                      : _setStartup,
                ),
              ),
            ],
          ),
          if (startup?.blocked == true)
            _blocked('Disabled by Windows', 'startup'),
        ],
        const SizedBox(height: 20),
        _label('Sync'),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<String>(
            style: ButtonStyle(
              minimumSize: WidgetStatePropertyAll(
                Size(0, app.platform.isAndroid || app.platform.isIOS ? 48 : 40),
              ),
            ),
            segments: const [
              ButtonSegment(
                value: 'lan',
                label: Text('LAN / Tailscale', style: TextStyle(fontSize: 13)),
              ),
              ButtonSegment(
                value: 'syncthing',
                label: Text('Syncthing', style: TextStyle(fontSize: 13)),
              ),
            ],
            selected: {config.mode},
            onSelectionChanged: (selected) {
              config.mode = selected.single;
              setState(() {
                showQr = false;
                scanned = null;
              });
              unawaited(app.run(app.configureSync));
            },
          ),
        ),
        const SizedBox(height: 20),
        if (config.mode == 'lan') ...[
          _label('This device'),
          _device(
            self?.name ?? 'Allium',
            self?.displayAddresses ?? 'Offline',
            IconButton(
              tooltip: showQr ? 'Hide QR' : 'Show QR',
              onPressed: self == null
                  ? null
                  : () => setState(() => showQr = !showQr),
              icon: const Icon(Icons.qr_code, color: plum),
            ),
          ),
          if (showQr && self != null)
            _inline([
              _identity(self.name, self.displayAddresses),
              const SizedBox(height: 16),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 240),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: Semantics(
                      label: 'Pair ${self.name}',
                      image: true,
                      child: CustomPaint(painter: PairingQrPainter(self.qr())),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => setState(() => showQr = false),
                  child: const Text('Close'),
                ),
              ),
            ]),
          if (pairing.busy && pending == null)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Center(
                child: SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          if (scannedDevice != null)
            _inline([
              _identity(scannedDevice.name, scannedDevice.displayAddresses),
              const SizedBox(height: 12),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: pairing.busy
                        ? null
                        : () => setState(() => scanned = null),
                    child: const Text('Cancel'),
                  ),
                  TextButton(
                    onPressed: pairing.busy
                        ? null
                        : () => app.run(() async {
                            await pairing.connectQr(scanned!);
                            if (mounted) setState(() => scanned = null);
                          }),
                    child: const Text('Connect'),
                  ),
                ],
              ),
            ]),
          const SizedBox(height: 12),
          _label('Nearby'),
          if (pairing.incompatibleNearby)
            const Text('Update Allium on the older device to pair securely.')
          else if (nearby.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 6, 4, 12),
              child: Text(
                'None',
                style: TextStyle(fontSize: 13, color: secondary),
              ),
            ),
          for (final device in nearby)
            _device(
              device.name,
              device.displayAddresses,
              TextButton(
                onPressed: pairing.busy
                    ? null
                    : () => app.run(() => pairing.pair(device)),
                child: const Text('Pair'),
              ),
            ),
          const SizedBox(height: 12),
          _label(
            'Peers',
            Platform.isAndroid || Platform.isIOS
                ? IconButton(
                    tooltip: 'Scan QR',
                    onPressed: pairing.busy ? null : _scan,
                    icon: const Icon(Icons.qr_code_scanner, color: plum),
                  )
                : null,
          ),
          if (config.needsPairing)
            const Text(
              'Update Allium on both devices, then pair again for encrypted sync.',
            )
          else if (config.peers.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 6, 4, 12),
              child: Text(
                'None',
                style: TextStyle(fontSize: 13, color: secondary),
              ),
            ),
          for (final peer in config.peers)
            _device(
              peer.displayName,
              peer.addresses
                  .map((address) => Uri.parse(address).authority)
                  .join(' · '),
              IconButton(
                tooltip: 'Remove ${peer.displayName}',
                icon: const Icon(Icons.close, size: 20),
                onPressed: () => app.run(() => app.forgetPeer(peer)),
              ),
              status: app.peerStatus(peer),
            ),
        ] else ...[
          _label('Folder'),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => app.run(() async {
              final folder = await app.platform.selectFolder();
              if (folder != null) {
                config.folder = folder;
                await app.store.saveConfig();
              }
            }),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFF968BA3)),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      config.folder ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14),
                    ),
                  ),
                  const Icon(Icons.folder_open, size: 22),
                ],
              ),
            ),
          ),
        ],
        if (app.platform.isAndroid)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => app.run(_openPrivacyPolicy),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('Privacy policy'),
            ),
          ),
      ],
    );
  }
}

class PeerStatusIndicator extends StatefulWidget {
  const PeerStatusIndicator({
    super.key,
    required this.status,
    required this.name,
    required this.addresses,
  });
  final PeerConnectionStatus status;
  final String name, addresses;
  @override
  State<PeerStatusIndicator> createState() => _PeerStatusIndicatorState();
}

class _PeerStatusIndicatorState extends State<PeerStatusIndicator> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final (label, color) = switch (status.state) {
      PeerConnectionState.waiting => ('Waiting', secondary),
      PeerConnectionState.syncing => ('Syncing', lilac),
      PeerConnectionState.synced => ('Synced', plum),
      PeerConnectionState.offline => ('Offline', secondary),
    };
    final endpoint = status.address == null
        ? null
        : Uri.parse(status.address!).authority;
    final time = status.lastSynced?.toLocal();
    final stamp = time == null
        ? null
        : '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    final upgrade =
        status.state == PeerConnectionState.synced && status.reason != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          expanded: expanded,
          child: InkWell(
            onTap: () => setState(() => expanded = !expanded),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.name,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 19,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (status.reason == 'Check identity or update both devices' ||
            status.reason == 'Key rejected')
          const Text(
            'Check both devices and update Allium. If the identity changed, remove the old pair on both devices before pairing again.',
            style: TextStyle(fontSize: 13, color: secondary),
          )
        else if (upgrade)
          Text(
            'Update Allium on ${widget.name} to receive large files.',
            style: const TextStyle(fontSize: 13, color: secondary),
          )
        else
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    color: status.state == PeerConnectionState.syncing
                        ? secondary
                        : color,
                  ),
                ),
              ),
            ],
          ),
        if (expanded)
          Text(
            [
              endpoint ?? widget.addresses,
              if (stamp != null) 'Last sync $stamp',
            ].join(' · '),
            style: const TextStyle(fontSize: 12, color: secondary),
          ),
      ],
    );
  }
}

class PairingQrPainter extends CustomPainter {
  PairingQrPainter(String data)
    : image = QrImage(
        QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M),
      );
  final QrImage image;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final unit = size.shortestSide / (image.moduleCount + 8);
    final paint = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var y = 0; y < image.moduleCount; y++) {
      for (var x = 0; x < image.moduleCount; x++) {
        if (image.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH((x + 4) * unit, (y + 4) * unit, unit, unit),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(PairingQrPainter oldDelegate) => true;
}
