import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'model.dart';

// These are decode budgets, not transfer limits. Outside them we keep the
// original as a downloadable attachment without allocating a full frame.
const maxPreviewBytes = 96 * 1024 * 1024;
bool _safeDimensions(ui.ImageDescriptor descriptor) =>
    descriptor.width > 0 &&
    descriptor.height > 0 &&
    descriptor.width <= 16384 &&
    descriptor.height <= 16384 &&
    descriptor.width * descriptor.height <= 24 * 1024 * 1024;

Future<bool> canPreviewImage(File file) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  try {
    if (await file.length() > maxPreviewBytes) return false;
    buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    return _safeDimensions(descriptor);
  } catch (_) {
    return false;
  } finally {
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// Normalize local imports, not synchronized blobs whose hashes must stay intact.
Future<List<int>> importImage(List<int> bytes) async {
  if (bytes.length > maxImageBytes) {
    throw const FormatException('Large images require file transfer');
  }
  try {
    imageExtension(bytes);
    return bytes;
  } on FormatException {
    // Windows pasteboard returns BMP; other native decoders may support more.
  }
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
    );
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    if (!_safeDimensions(descriptor)) {
      throw const FormatException('Unsupported image');
    }
    codec = await descriptor.instantiateCodec();
    image = (await codec.getNextFrame()).image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) throw const FormatException('Unsupported image');
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException('Unsupported image');
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}
