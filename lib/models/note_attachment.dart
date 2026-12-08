import 'package:hive/hive.dart';

part 'note_attachment.g.dart';

/// A file attached to a [Note] - the picked file's bytes are copied into
/// the app's own documents directory (see `attachment_storage.dart`), and
/// this record just points at that copy plus the metadata needed to render
/// an attachment chip without touching the filesystem.
@HiveType(typeId: 4)
class NoteAttachment {
  @HiveField(0)
  final String id;

  @HiveField(1)
  final String fileName;

  @HiveField(2)
  final String storedPath;

  @HiveField(3)
  final int sizeBytes;

  @HiveField(4)
  final String extension;

  @HiveField(5)
  final DateTime addedAt;

  NoteAttachment({
    required this.id,
    required this.fileName,
    required this.storedPath,
    required this.sizeBytes,
    required this.extension,
    DateTime? addedAt,
  }) : addedAt = addedAt ?? DateTime.now();
}
