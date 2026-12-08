import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'id_generator.dart';

/// Copies a picked attachment into the app's own documents directory,
/// scoped under the owning note's id - mirrors [sanitizeAndStoreImage]'s
/// "copy into app storage, never touch the original" approach, but without
/// re-encoding, since attachments aren't necessarily images.
Future<String> storeAttachment(File source, String noteId) async {
  final docsDir = await getApplicationDocumentsDirectory();
  final ext = source.path.contains('.') ? source.path.split('.').last : '';
  final suffix = ext.isEmpty ? '' : '.$ext';
  final outPath = '${docsDir.path}/attachments/$noteId/${generateId()}$suffix';
  final outFile = File(outPath);
  await outFile.parent.create(recursive: true);
  await source.copy(outPath);
  return outPath;
}

/// Deletes an attachment's stored copy. Missing files are not an error -
/// the Hive record is the source of truth, not the filesystem.
Future<void> deleteAttachmentFile(String storedPath) async {
  final file = File(storedPath);
  if (await file.exists()) await file.delete();
}
