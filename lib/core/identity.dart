import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart' as win;

String certificatePin(List<int> der) => sha256.convert(der).toString();

/// A fresh, empty trust store is essential: the callback must run even if the
/// peer presents a certificate that would chain to a public or enterprise CA.
HttpClient pinnedClient(String pin) =>
    HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..findProxy = ((_) => 'DIRECT')
      ..badCertificateCallback = (certificate, _, _) =>
          certificatePin(certificate.der) == pin;

class LanIdentity {
  LanIdentity(this.certificate, this.privateKey) {
    context = SecurityContext()
      ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_2
      ..useCertificateChainBytes(utf8.encode(certificate))
      ..usePrivateKeyBytes(utf8.encode(privateKey));
    pin = certificatePin(CryptoUtils.getBytesFromPEMString(certificate));
  }
  final String certificate, privateKey;
  late final SecurityContext context;
  late final String pin;

  factory LanIdentity.generate() {
    final pair = CryptoUtils.generateEcKeyPair();
    final key = pair.privateKey as ECPrivateKey;
    final csr = X509Utils.generateEccCsrPem(
      {'CN': 'Allium'},
      key,
      pair.publicKey as ECPublicKey,
    );
    return LanIdentity(
      X509Utils.generateSelfSignedCertificate(key, csr, 7300),
      CryptoUtils.encodeEcPrivateKeyToPem(key),
    );
  }
}

typedef Protect = Future<Uint8List> Function(Uint8List bytes, bool seal);

const _channel = MethodChannel('dev.nekoium.allium/identity');

Future<Directory> privateDirectory(Directory support) async {
  if (Platform.isAndroid) {
    return Directory((await _channel.invokeMethod<String>('directory'))!);
  }
  if (Platform.isWindows) {
    return Directory(
      '${Platform.environment['LOCALAPPDATA']!}/dev.nekoium/Allium',
    );
  }
  return support;
}

Future<Uint8List> protectIdentity(Uint8List bytes, bool seal) async {
  if (Platform.isAndroid) {
    return (await _channel.invokeMethod<Uint8List>(
      seal ? 'seal' : 'open',
      bytes,
    ))!;
  }
  if (Platform.isWindows) return _dpapi(bytes, seal);
  // Apple retains its app container and backup exclusion; Linux is used by CI.
  return bytes;
}

Uint8List _dpapi(Uint8List bytes, bool seal) => using((arena) {
  const noUi = 1; // CRYPTPROTECT_UI_FORBIDDEN, current user (not machine).
  final source = arena<win.CRYPT_INTEGER_BLOB>();
  final destination = arena<win.CRYPT_INTEGER_BLOB>();
  source.ref.cbData = bytes.length;
  source.ref.pbData = arena<Uint8>(bytes.length);
  source.ref.pbData.asTypedList(bytes.length).setAll(0, bytes);
  final ok = seal
      ? win.CryptProtectData(
          source,
          nullptr,
          nullptr,
          nullptr,
          nullptr,
          noUi,
          destination,
        )
      : win.CryptUnprotectData(
          source,
          nullptr,
          nullptr,
          nullptr,
          nullptr,
          noUi,
          destination,
        );
  if (ok == 0) throw StateError('Cannot access protected Allium identity');
  try {
    return Uint8List.fromList(
      destination.ref.pbData.asTypedList(destination.ref.cbData),
    );
  } finally {
    win.LocalFree(destination.ref.pbData);
  }
});
