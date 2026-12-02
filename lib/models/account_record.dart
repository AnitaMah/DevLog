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

  /// Salt for the second KDF call, the one that derives the Hive storage key
  /// from the same password. Never [kdfSalt]: with a shared salt the stored
  /// [passwordHash] and the encryption key would be the same derivation, so
  /// reading the record would hand over the key.
  ///
  /// Null only on a record written before storage-key derivation existed;
  /// `PasswordHasher.deriveStorageKey` refuses those rather than inventing a
  /// salt, since a different salt means a different key and unreadable boxes.
  @HiveField(9)
  Uint8List? storageKeySalt;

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
    this.storageKeySalt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// The cost settings new records are hashed with: PBKDF2-HMAC-SHA256 at
  /// OWASP's recommended iteration count. Argon2id is the preferred algorithm
  /// and its parameters are below, but it needs a native binding this build
  /// doesn't have - see `PasswordHasher`.
  static const Map<String, dynamic> defaultKdfParams = {
    'algorithm': 'pbkdf2-hmac-sha256',
    'iterations': 310000,
    'hashLengthBytes': 32,
  };

  /// OWASP's Argon2id minimum (19 MiB, 2 passes, 1 lane), kept here so that
  /// adding a binding later is a one-line change to [defaultKdfParams].
  static const Map<String, dynamic> argon2idKdfParams = {
    'algorithm': 'argon2id',
    'memoryKiB': 19456,
    'iterations': 2,
    'parallelism': 1,
    'hashLengthBytes': 32,
  };

  /// Length of both salts, in bytes.
  static const int saltLengthBytes = 16;

  /// Length of the derived Hive storage key. Fixed by HiveAesCipher, which
  /// takes a 256-bit key.
  static const int storageKeyLengthBytes = 32;

  /// True while [lockedUntil] is still ahead of [now].
  bool isLockedAt(DateTime now) =>
      lockedUntil != null && lockedUntil!.isAfter(now);
}
