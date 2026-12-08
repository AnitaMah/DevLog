import 'dart:io';

import 'package:file_picker/file_picker.dart';

import 'picked_file_validation.dart' show PickedFileRejected;

/// Beyond the image types [picked_file_validation.dart] already allows for
/// the avatar picker, note attachments also accept plain documents - the
/// only kinds this app can usefully preview or hand off (PDF via
/// syncfusion_flutter_pdf, text inline, images as a thumbnail).
const allowedAttachmentExtensions = {
  'jpg', 'jpeg', 'png', 'heic', 'heif', 'webp',
  'pdf', 'docx', 'txt',
};

/// Notes attach whole documents, not just decoded bitmaps, so the cap is
/// looser than [maxPickedImageSizeBytes] (10 MB) - but still bounded, so a
/// dropped video or disk image doesn't silently balloon the notes box.
const maxAttachmentSizeBytes = 25 * 1024 * 1024; // 25 MB

/// Validates a [file_picker] result before it's copied into app storage:
/// rejects anything outside [allowedAttachmentExtensions] or over
/// [maxAttachmentSizeBytes]. Returns the underlying [File] on success.
File validatePickedAttachment(PlatformFile picked) {
  final path = picked.path;
  if (path == null) {
    throw PickedFileRejected('Could not read "${picked.name}".');
  }

  final ext = picked.extension?.toLowerCase() ?? '';
  if (!allowedAttachmentExtensions.contains(ext)) {
    throw PickedFileRejected('Unsupported file type ("$ext") — ${picked.name}.');
  }

  if (picked.size > maxAttachmentSizeBytes) {
    final maxMb = maxAttachmentSizeBytes ~/ (1024 * 1024);
    final gotMb = (picked.size / (1024 * 1024)).toStringAsFixed(1);
    throw PickedFileRejected('${picked.name} is too large ($gotMb MB) — max $maxMb MB.');
  }

  return File(path);
}
