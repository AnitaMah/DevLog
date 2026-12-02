import 'dart:typed_data';

import 'package:hive/hive.dart';

part 'account_record.g.dart';

/// The credential half of an account, kept apart from [UserModel] - that one
/// is the display profile (name, email, avatar, theme) and is safe to show or
/// export. Nothing here ever leaves the device: no field is written to an
/// export file, and [passwordHash]/[kdfSalt] are only ever read by the auth
/// layer.
///
/// One record per account, stored under its own [id] as the box key.
@HiveType(typeId: 5)
class AccountRecord extends HiveObject {
  @HiveField(0)
  String id;

  /// What the user types on the login screen. Lowercased on write so that
  /// lookups don't depend on how the account was typed at registration.
  @HiveField(1)
  String username;

  /// Salt for the password-verification KDF call. Distinct from the salt that
  /// derives the storage key, so that neither value leaks the other.
  @HiveField(2)
  Uint8List kdfSalt;

  /// Output of the KDF over (password, [kdfSalt], [kdfParams]). Compared
  /// constant-time; never compared with `==` on a decoded string.
  @HiveField(3)
  Uint8List passwordHash;

  /// Cost parameters [passwordHash] was produced with, stored per record so
  /// an account hashed under older settings still verifies after the defaults
  /// are raised. Keys: `algorithm`, plus the parameters that algorithm takes
  /// (see [defaultKdfParams]).
  @HiveField(4)
  Map<String, dynamic> kdfParams;

  /// Consecutive failed logins since the last successful one. Reset on
  /// success, used to pick the backoff delay.
  @HiveField(5, defaultValue: 0)
  int failedAttempts;

  /// While set and in the future, login is refused without even hashing the
  /// password. Null means not locked.
  @HiveField(6)
  DateTime? lockedUntil;

  @HiveField(7)
  DateTime createdAt;

  /// Last successful login, null until the first one.
  @HiveField(8)
  DateTime? lastLoginAt;

  AccountRecord({
    required this.id,
    required this.username,
    required this.kdfSalt,
    required this.passwordHash,
    required this.kdfParams,
    this.failedAttempts = 0,
    this.lockedUntil,
    DateTime? createdAt,
    this.lastLoginAt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// The cost settings new records are hashed with. Argon2id numbers follow
  /// OWASP's minimum (19 MiB, 2 passes, 1 lane); the PBKDF2 fallback count is
  /// there for platforms without an Argon2 binding.
  static const Map<String, dynamic> defaultKdfParams = {
    'algorithm': 'argon2id',
    'memoryKiB': 19456,
    'iterations': 2,
    'parallelism': 1,
    'hashLengthBytes': 32,
  };

  static const Map<String, dynamic> pbkdf2KdfParams = {
    'algorithm': 'pbkdf2-hmac-sha256',
    'iterations': 310000,
    'hashLengthBytes': 32,
  };

  /// Length of both salts, in bytes.
  static const int saltLengthBytes = 16;

  /// True while [lockedUntil] is still ahead of [now].
  bool isLockedAt(DateTime now) =>
      lockedUntil != null && lockedUntil!.isAfter(now);
}
