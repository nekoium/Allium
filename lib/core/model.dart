import 'dart:convert';
import 'dart:io';
import 'dart:math';

const ttlMs = 24 * 60 * 60 * 1000;
const maxTextLength = 1024 * 1024;
const maxFileBytes = 20 * 1024 * 1024; // Legacy peers and shared folders.
const maxImageBytes = maxFileBytes; // Inline image transport only.
final idPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);
final imagePattern = RegExp(r'^[0-9a-f]{64}\.(png|jpg|gif|webp)$');
final filePattern = RegExp(r'^[0-9a-f]{64}\.bin$');
final _unsafeName = RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f]');
final _reservedName = RegExp(
  r'^(CON|PRN|AUX|NUL|COM[0-9¹²³]|LPT[0-9¹²³])\s*(\.|$)',
  caseSensitive: false,
);

bool validFileName(String name) =>
    name.isNotEmpty &&
    utf8.encode(name).length <= 240 &&
    !_unsafeName.hasMatch(name) &&
    !name.endsWith('.') &&
    !name.endsWith(' ') &&
    !_reservedName.hasMatch(name);

String safeFileName(String name) {
  name = name
      .replaceAll(_unsafeName, '_')
      .trim()
      .replaceFirst(RegExp(r'[. ]+$'), '');
  if (_reservedName.hasMatch(name)) name = '_$name';
  if (validFileName(name)) return name;
  return 'Allium-file';
}

// Source metadata is never an export path. Ignore malformed optional fields
// without making an otherwise usable legacy card unreadable.
String? imageBasename(Object? value) =>
    value is String && validFileName(value) ? value : null;

class CardRecord {
  const CardRecord({
    required this.id,
    required this.kind,
    required this.timestamp,
    required this.revision,
    required this.writer,
    this.text,
    this.image,
    this.file,
    this.size,
    this.imagePreview = false,
    this.imageName,
    this.name,
    this.deleted = false,
  });
  final String id, kind, writer;
  final String? text, image, file, name;
  // Only new, large LAN records carry a size. Keep legacy JSON unchanged.
  final int? size;
  // Large images use the resumable file protocol. Older peers simply save the
  // original file. Only a local, verified and decodable blob gets image UI.
  final bool imagePreview;
  // Keep the required file transport/export name separate: a converted PNG
  // may have started as a BMP, or come from anonymous clipboard pixels.
  final String? imageName;
  String? get lookupName => image != null || imagePreview ? imageName : name;
  CardRecord asImage() => CardRecord(
    id: id,
    kind: 'image',
    timestamp: timestamp,
    revision: revision,
    writer: writer,
    file: file,
    name: name,
    size: size,
    imagePreview: true,
    imageName: imageName,
  );
  final double timestamp;
  final int revision;
  final bool deleted;

  bool expired(double now) => timestamp + ttlMs <= now;
  Map<String, dynamic> toJson() => {
    'schema': 1,
    'id': id,
    'kind': imagePreview ? 'file' : kind,
    'timestamp': timestamp,
    'revision': revision,
    'writer': writer,
    if (!deleted && text != null) 'text': text,
    if (!deleted && image != null) 'image': image,
    if (!deleted && imageName != null) 'imageName': imageName,
    if (!deleted && file != null) 'file': file,
    if (!deleted && name != null) 'name': name,
    if (!deleted && size != null) 'size': size,
    if (!deleted && imagePreview) 'imagePreview': true,
    'deleted': deleted,
  };
  String get canonical => jsonEncode(toJson());

  factory CardRecord.fromJson(dynamic value) {
    if (value is! Map ||
        value['schema'] != 1 ||
        value['id'] is! String ||
        !idPattern.hasMatch(value['id']) ||
        value['writer'] is! String ||
        !idPattern.hasMatch(value['writer']) ||
        value['timestamp'] is! num ||
        !(value['timestamp'] as num).isFinite ||
        value['timestamp'] < 0 ||
        value['timestamp'] > 8640000000000000 ||
        value['revision'] is! int ||
        value['revision'] < 1 ||
        value['revision'] > 9007199254740990 ||
        value['deleted'] is! bool ||
        !['text', 'image', 'file'].contains(value['kind'])) {
      throw const FormatException('Invalid card record');
    }
    final kind = value['kind'];
    final text = value['text'], image = value['image'];
    final file = value['file'], name = value['name'];
    final deleted = value['deleted'] as bool;
    final size = value['size'];
    if (size != null &&
        (kind != 'file' || deleted || size is! int || size <= maxFileBytes)) {
      throw const FormatException('Invalid LAN file size');
    }
    if (!deleted &&
        !(switch (kind) {
          'text' => text is String && text.length <= maxTextLength,
          'image' => image is String && imagePattern.hasMatch(image),
          'file' =>
            file is String &&
                filePattern.hasMatch(file) &&
                name is String &&
                validFileName(name),
          _ => false,
        })) {
      throw const FormatException('Invalid card content');
    }
    final preview = size != null && value['imagePreview'] == true;
    return CardRecord(
      id: value['id'],
      kind: value['kind'],
      timestamp: (value['timestamp'] as num).toDouble(),
      revision: value['revision'],
      writer: value['writer'],
      text: !deleted && kind == 'text' ? text as String : null,
      image: !deleted && kind == 'image' ? image as String : null,
      file: !deleted && kind == 'file' ? file as String : null,
      size: size as int?,
      imagePreview: preview,
      imageName: !deleted && (kind == 'image' || preview)
          ? imageBasename(value['imageName'])
          : null,
      name: !deleted && kind == 'file' ? name as String : null,
      deleted: deleted,
    );
  }

  CardRecord change({
    String? text,
    double? timestamp,
    bool? deleted,
    required String writer,
  }) => CardRecord(
    id: id,
    kind: kind,
    timestamp: timestamp ?? this.timestamp,
    revision: revision + 1,
    writer: writer,
    text: (deleted ?? this.deleted) ? null : (text ?? this.text),
    image: (deleted ?? this.deleted) ? null : image,
    file: (deleted ?? this.deleted) ? null : file,
    size: (deleted ?? this.deleted) ? null : size,
    imagePreview: imagePreview,
    imageName: (deleted ?? this.deleted) ? null : imageName,
    name: (deleted ?? this.deleted) ? null : name,
    deleted: deleted ?? this.deleted,
  );
}

CardRecord winner(CardRecord a, CardRecord b) {
  final result = _winner(a, b);
  // An old peer may reorder an image without understanding its basename.
  // Never transfer metadata between distinct cards, blobs or tombstones.
  if (result.imageName == null &&
      !result.deleted &&
      a.id == b.id &&
      ((a.image != null && a.image == b.image) ||
          (a.imagePreview && b.imagePreview && a.file == b.file))) {
    final known = a.imageName ?? b.imageName;
    if (known != null) {
      return CardRecord.fromJson({...result.toJson(), 'imageName': known});
    }
  }
  return result;
}

CardRecord _winner(CardRecord a, CardRecord b) {
  // Deletion is absorbing: an offline edit must never revive a removed card.
  if (a.deleted != b.deleted) return a.deleted ? a : b;
  final revision = a.revision.compareTo(b.revision);
  if (revision != 0) return revision > 0 ? a : b;
  final writer = a.writer.compareTo(b.writer);
  if (writer != 0) return writer > 0 ? a : b;
  return a.canonical.compareTo(b.canonical) >= 0 ? a : b;
}

double timestampBetween(double? above, double? below, double now) {
  final result = above == null
      ? (below == null ? now : min(now, below + 1))
      : (below == null ? above - 1 : below + (above - below) / 2);
  if (!result.isFinite ||
      result < 0 ||
      (above != null && result >= above) ||
      (below != null && result <= below)) {
    throw StateError('No timestamp space at this position');
  }
  return result;
}

String imageExtension(List<int> bytes) {
  if (bytes.length >= 8 &&
      bytes.take(8).join(',') == '137,80,78,71,13,10,26,10') {
    return 'png';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 255 &&
      bytes[1] == 216 &&
      bytes[2] == 255) {
    return 'jpg';
  }
  if (bytes.length >= 6 &&
      ascii
          .decode(bytes.take(6).toList(), allowInvalid: true)
          .startsWith('GIF8')) {
    return 'gif';
  }
  if (bytes.length >= 12 &&
      ascii.decode(bytes.take(4).toList(), allowInvalid: true) == 'RIFF' &&
      ascii.decode(bytes.sublist(8, 12), allowInvalid: true) == 'WEBP') {
    return 'webp';
  }
  throw const FormatException('Unsupported image');
}

// Keep loopback endpoints for local workflows, but never advertise them.
int? addressPriority(String host) {
  final ip = InternetAddress.tryParse(host);
  if (ip == null) return 40; // Manually configured hostnames remain supported.
  if (ip.isLinkLocal || ip.isMulticast || host == '0.0.0.0' || host == '::') {
    return null;
  }
  if (ip.isLoopback) return 60;
  if (ip.type != InternetAddressType.IPv4) return 40;
  final b = ip.rawAddress;
  if (b[0] >= 224) return null;
  if (b[0] == 192 && b[1] == 168) return 0;
  if (b[0] == 10) return 10;
  if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) {
    // Common Docker/WSL bridge gateways; interface names refine local discovery.
    return b[1] >= 17 && b[2] == 0 && b[3] == 1 ? 50 : 20;
  }
  if (b[0] == 100 && b[1] >= 64 && b[1] <= 127) return 30;
  return 40;
}

bool isTailscaleAddress(String address) =>
    addressPriority(Uri.parse(normalizeAddress(address)).host) == 30;

List<String> orderedIps(
  Iterable<String> ips, {
  Set<String> virtualIps = const {},
}) {
  final result = ips
      .toSet()
      .where((ip) => addressPriority(ip) != null)
      .toList();
  final hasLan = result.any(
    (ip) => !virtualIps.contains(ip) && addressPriority(ip)! <= 30,
  );
  if (hasLan) {
    result.removeWhere(
      (ip) => virtualIps.contains(ip) && addressPriority(ip) != 30,
    );
  }
  result.sort((a, b) => addressPriority(a)!.compareTo(addressPriority(b)!));
  return result;
}

List<String> orderedAddresses(Iterable<String> addresses) {
  final result = addresses
      .map(normalizeAddress)
      .toSet()
      .where((address) => addressPriority(Uri.parse(address).host) != null)
      .toList();
  result.sort(
    (a, b) =>
        addressPriority(Uri.parse(a).host)!
            .compareTo(addressPriority(Uri.parse(b).host)!),
  );
  return result;
}

class Peer {
  Peer(
    String address,
    this.key, {
    required this.pin,
    this.id,
    this.name,
    List<String>? addresses,
  }) : addresses = List.unmodifiable(
         orderedAddresses([address, ...?addresses]),
       ) {
    if (this.addresses.isEmpty ||
        !pinPattern.hasMatch(pin) ||
        !pairingKeyPattern.hasMatch(key) ||
        (id != null && !idPattern.hasMatch(id!)) ||
        (name != null && (name!.isEmpty || name!.length > 80)) ||
        this.addresses.length > 16) {
      throw const FormatException('Invalid peer');
    }
  }
  final String key, pin;
  final String? id, name;
  final List<String> addresses;
  String get address => addresses.first;
  String get displayName => name ?? Uri.parse(address).host;
  String get displayAddresses =>
      addresses.map((a) => Uri.parse(a).host).toSet().join(' · ');
  Map<String, dynamic> toJson() => {
    'address': address,
    'pin': pin,
    'key': key,
    if (id != null) 'id': id,
    if (name != null) 'name': name,
    if (addresses.length > 1) 'addresses': addresses,
  };
  factory Peer.fromJson(Map<String, dynamic> json) => Peer(
    json['address'] as String,
    json['key'] as String,
    pin: json['pin'] as String,
    id: json['id'] as String?,
    name: json['name'] as String?,
    addresses: (json['addresses'] as List?)?.cast<String>(),
  );
}

final pinPattern = RegExp(r'^[0-9a-f]{64}$');
final pairingKeyPattern = RegExp(r'^[A-Za-z0-9_-]{24,128}$');

String normalizeAddress(String address) {
  final uri = Uri.parse(address.contains('://') ? address : 'https://$address');
  if (uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.port < 1 ||
      uri.port > 65535) {
    throw const FormatException('Invalid peer address');
  }
  return uri.replace(path: '').toString().replaceFirst(RegExp(r'/$'), '');
}

class AppConfig {
  AppConfig({
    this.mode = 'lan',
    List<Peer>? peers,
    this.notifications = true,
    this.backgroundSync = false,
    this.backgroundSyncChosen = false,
    this.port = 9527,
    this.needsPairing = false,
    this.folder,
  }) : peers = peers ?? [];
  bool needsPairing;
  String mode;
  List<Peer> peers;
  bool notifications, backgroundSync, backgroundSyncChosen;
  int port;
  String? folder;

  bool get hasActiveSync =>
      mode == 'lan' ? peers.isNotEmpty : folder != null && folder!.isNotEmpty;

  bool autoEnableBackgroundSync() {
    if (!backgroundSyncChosen &&
        !backgroundSync &&
        (peers.isNotEmpty || (folder != null && folder!.isNotEmpty))) {
      backgroundSync = true;
      return true;
    }
    return false;
  }

  void chooseBackgroundSync(bool enabled) {
    backgroundSync = enabled;
    backgroundSyncChosen = true;
  }

  Map<String, dynamic> toJson() => {
    'mode': mode,
    'peers': peers.map((p) => p.toJson()).toList(),
    'notifications': notifications,
    'backgroundSync': backgroundSync,
    'backgroundSyncChosen': backgroundSyncChosen,
    'port': port,
    'needsPairing': needsPairing,
    'folder': folder,
  };
  factory AppConfig.fromJson(Map<String, dynamic> json) {
    final config = AppConfig(
      mode: json['mode'] as String,
      notifications: json['notifications'] as bool,
      backgroundSync: json['backgroundSync'] as bool? ?? false,
      backgroundSyncChosen: json['backgroundSyncChosen'] as bool? ?? false,
      port: json['port'] as int,
      needsPairing: json['needsPairing'] == true,
      folder: json['folder'] as String?,
      peers: (json['peers'] as List)
          .map((p) => Peer.fromJson(Map<String, dynamic>.from(p)))
          .toList(),
    );
    if (!['lan', 'syncthing'].contains(config.mode) ||
        config.port < 1 ||
        config.port > 65535 ||
        config.peers.length > 64) {
      throw const FormatException('Invalid configuration');
    }
    return config;
  }
}
