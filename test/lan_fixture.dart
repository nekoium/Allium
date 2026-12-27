import 'dart:io';

import 'package:allium/core/identity.dart';
import 'package:allium/core/model.dart';
import 'package:allium/core/store.dart';

extension LanFixture on CardStore {
  // Pre-authorize only a synthetic client for isolated transport tests.
  String get grant {
    final key = 't' * 32;
    if (!config.peers.any((p) => p.key == key)) {
      config.peers.add(Peer('127.0.0.1:1', key, pin: 'a' * 64));
    }
    return key;
  }

  HttpClient get client => pinnedClient(identity.pin);
}
