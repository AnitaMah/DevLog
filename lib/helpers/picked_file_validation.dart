import 'dart:io';

import 'package:image_picker/image_picker.dart';

/// Thrown when a picker result fails validation - caught at the call site
/// and shown to the user, never left to surface as a raw decode crash.
class PickedFileRejected implements Exception {
  final String message;
  PickedFileRejected(this.message);
  @override
  String toString() => message;
}

const _allowedImageExtensions = {'jpg', 'jpeg', 'png', 'heic', 'heif', 'webp'};

/// Large enough for any real photo, small enough that a hostile file can't
/// be decoded into an unbounded in-memory bitmap via [sanitizeAndStoreImage].
const maxPickedImageSizeBytes = 10 * 1024 * 1024; // 10 MB

/// Validates an [image_picker] result before it reaches decoding/storage:
/// rejects anything whose extension isn't a known image type or whose
/// reported MIME type (when the platform provides one) isn't `image/*`,
/// and caps the file size so a huge or hostile file never reaches
/// [sanitizeAndStoreImage]'s decode step. Returns the underlying [File] on
/// success.
Future<File> validatePickedImage(XFile picked) async {
  final dot = picked.path.lastIndexOf('.');
  final ext = dot >= 0 ? picked.path.substring(dot + 1).toLowerCase() : '';
  final mime = picked.mimeType;
  final mimeLooksLikeImage = mime == null || mime.startsWith('image/');

  if (!_allowedImageExtensions.contains(ext) || !mimeLooksLikeImage) {
    throw PickedFileRejected(
        'Unsupported file type${mime != null ? ' ($mime)' : ''} — pick a JPEG, PNG, HEIC, or WebP image.');
  }

  final file = File(picked.path);
  final size = await file.length();
  if (size > maxPickedImageSizeBytes) {
    final maxMb = maxPickedImageSizeBytes ~/ (1024 * 1024);
    final gotMb = (size / (1024 * 1024)).toStringAsFixed(1);
    throw PickedFileRejected('Image is too large ($gotMb MB) — pick one under $maxMb MB.');
  }

  return file;
}
