// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'account_record.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class AccountRecordAdapter extends TypeAdapter<AccountRecord> {
  @override
  final int typeId = 5;

  @override
  AccountRecord read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return AccountRecord(
      id: fields[0] as String,
      username: fields[1] as String,
      kdfSalt: fields[2] as Uint8List,
      passwordHash: fields[3] as Uint8List,
      kdfParams: (fields[4] as Map).cast<String, dynamic>(),
      failedAttempts: fields[5] == null ? 0 : fields[5] as int,
      lockedUntil: fields[6] as DateTime?,
      createdAt: fields[7] as DateTime?,
      lastLoginAt: fields[8] as DateTime?,
      storageKeySalt: fields[9] as Uint8List?,
      wrappedMasterKey: fields[10] as Uint8List?,
      recoveryCodeSalt: fields[11] as Uint8List?,
      recoveryWrappedMasterKey: fields[12] as Uint8List?,
      recoveryCodeConfirmedAt: fields[13] as DateTime?,
      contentKeyMigratedAt: fields[14] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, AccountRecord obj) {
    writer
      ..writeByte(15)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.username)
      ..writeByte(2)
      ..write(obj.kdfSalt)
      ..writeByte(3)
      ..write(obj.passwordHash)
      ..writeByte(4)
      ..write(obj.kdfParams)
      ..writeByte(5)
      ..write(obj.failedAttempts)
      ..writeByte(6)
      ..write(obj.lockedUntil)
      ..writeByte(7)
      ..write(obj.createdAt)
      ..writeByte(8)
      ..write(obj.lastLoginAt)
      ..writeByte(9)
      ..write(obj.storageKeySalt)
      ..writeByte(10)
      ..write(obj.wrappedMasterKey)
      ..writeByte(11)
      ..write(obj.recoveryCodeSalt)
      ..writeByte(12)
      ..write(obj.recoveryWrappedMasterKey)
      ..writeByte(13)
      ..write(obj.recoveryCodeConfirmedAt)
      ..writeByte(14)
      ..write(obj.contentKeyMigratedAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AccountRecordAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
