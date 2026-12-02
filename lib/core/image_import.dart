import 'dart:typed_data';
import 'dart:ui' as ui;

import 'model.dart';

/// Normalize local imports, not synchronized blobs whose hashes must stay intact.
Future<List<int>> importImage(List<int> bytes) async {
  if (bytes.length > maxImageBytes) {
    throw const FormatException('Image exceeds 20 MB');
  }
  try {
    imageExtension(bytes);
    return bytes;
  } on FormatException {
    // Windows pasteboard returns BMP; other native decoders may support more.
  }
  ui.Codec? codec;
  ui.Image? image;
  try {
    codec = await ui.instantiateImageCodec(Uint8List.fromList(bytes));
    image = (await codec.getNextFrame()).image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) throw const FormatException('Unsupported image');
    if (png.lengthInBytes > maxImageBytes) {
      throw const FormatException('Image exceeds 20 MB');
    }
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException('Unsupported image');
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}
