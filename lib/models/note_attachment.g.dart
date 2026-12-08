// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'note_attachment.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class NoteAttachmentAdapter extends TypeAdapter<NoteAttachment> {
  @override
  final int typeId = 4;

  @override
  NoteAttachment read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return NoteAttachment(
      id: fields[0] as String,
      fileName: fields[1] as String,
      storedPath: fields[2] as String,
      sizeBytes: fields[3] as int,
      extension: fields[4] as String,
      addedAt: fields[5] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, NoteAttachment obj) {
    writer
      ..writeByte(6)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.fileName)
      ..writeByte(2)
      ..write(obj.storedPath)
      ..writeByte(3)
      ..write(obj.sizeBytes)
      ..writeByte(4)
      ..write(obj.extension)
      ..writeByte(5)
      ..write(obj.addedAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NoteAttachmentAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
