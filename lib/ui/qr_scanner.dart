import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_code_scanner_plus/qr_code_scanner_plus.dart';

import '../platform.dart' show native;

class QrScannerPage extends StatefulWidget {
  const QrScannerPage({super.key});
  @override
  State<QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<QrScannerPage> {
  StreamSubscription<Barcode>? scans;
  bool? granted;

  @override
  void initState() {
    super.initState();
    // The Android plugin requests again on resume immediately after denial.
    // Mount it only after the user has granted access once.
    if (defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_requestCamera());
    } else {
      granted = true;
    }
  }

  Future<void> _requestCamera() async {
    final allowed = await native.invokeMethod<bool>('requestPairingCamera');
    if (mounted) setState(() => granted = allowed == true);
  }

  void _listen(QRViewController controller) {
    // QRView owns the camera and may recreate its platform view.
    unawaited(scans?.cancel());
    scans = controller.scannedDataStream.listen((barcode) {
      final value = barcode.code;
      if (value == null || !mounted || granted != true) return;
      // A frame can arrive during the back transition. Never pop Settings.
      if (ModalRoute.of(context)?.isCurrent != true) return;
      unawaited(scans?.cancel());
      Navigator.pop(context, value);
    });
  }

  @override
  void dispose() {
    unawaited(scans?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan QR')),
    body: switch (granted) {
      null => null,
      false => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.no_photography_outlined, size: 40),
            const SizedBox(height: 12),
            const Text('Camera permission required'),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
      true => QRView(
        key: const ValueKey('pairing-camera'),
        formatsAllowed: const [BarcodeFormat.qrcode],
        cameraErrorMessage: 'Camera unavailable',
        onQRViewCreated: _listen,
        onPermissionSet: (_, allowed) {
          if (!allowed && mounted) setState(() => granted = false);
        },
      ),
    },
  );
}
