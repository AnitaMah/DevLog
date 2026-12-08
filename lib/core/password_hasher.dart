import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../models/account_record.dart';
import 'key_wrap.dart';

/// Derives and verifies password hashes for [AccountRecord].
///
/// PBKDF2-HMAC-SHA256 is the only algorithm implemented here. Argon2id is the
/// preferred choice and the parameters for it are already spelled out in
/// [AccountRecord.argon2idKdfParams], but it needs a native binding - until
/// one lands, [derive] rejects those params rather than silently falling back
/// to something weaker than the record claims.
///
/// Every call reads its cost settings from the record's own `kdfParams`, so
/// raising the defaults never invalidates accounts hashed under the old ones.
/// What crosses the isolate boundary for one [PasswordHasher.derive] call.
class _KdfRequest {
  const _KdfRequest(this.password, this.salt, this.params);

  final String password;
  final Uint8List salt;
  final Map<String, dynamic> params;
}

abstract final class PasswordHasher {
  static final Random _secureRandom = Random.secure();

  /// A fresh salt. Each KDF use gets its own: the password-verification salt
  /// in [AccountRecord.kdfSalt] and, later, the storage-key salt must never
  /// be the same bytes.
  static Uint8List newSalt([int lengthBytes = AccountRecord.saltLengthBytes]) {
    final salt = Uint8List(lengthBytes);
    for (var i = 0; i < lengthBytes; i++) {
      salt[i] = _secureRandom.nextInt(256);
    }
    return salt;
  }

  /// Runs the KDF named by `params['algorithm']` over [password] and [salt].
  ///
  /// Throws [UnsupportedError] for an algorithm this build cannot compute, and
  /// [ArgumentError] for params that are present but unusable - a record whose
  /// cost settings can't be honoured must fail loudly, never verify as false.
  static Uint8List derive({
    required String password,
    required Uint8List salt,
    required Map<String, dynamic> params,
  }) {
    final algorithm = params['algorithm'];
    if (algorithm != 'pbkdf2-hmac-sha256') {
      throw UnsupportedError(
        'No implementation for KDF "$algorithm" in this build - '
        'the account was hashed elsewhere.',
      );
    }
    final iterations = params['iterations'];
    final length = params['hashLengthBytes'];
    if (iterations is! int || iterations < 1) {
      throw ArgumentError.value(iterations, 'iterations', 'must be a positive int');
    }
    if (length is! int || length < 16) {
      throw ArgumentError.value(length, 'hashLengthBytes', 'must be at least 16');
    }
    return _pbkdf2Sha256(
      password: utf8.encode(password),
      salt: salt,
      iterations: iterations,
      lengthBytes: length,
    );
  }

  /// [derive] on a background isolate. At the production cost setting one
  /// call is well over a second, which would freeze the UI if it ran on the
  /// main isolate - every auth path goes through this.
  static Future<Uint8List> deriveInBackground({
    required String password,
    required Uint8List salt,
    required Map<String, dynamic> params,
  }) =>
      compute(_deriveEntry, _KdfRequest(password, salt, params));

  static Uint8List _deriveEntry(_KdfRequest request) => derive(
        password: request.password,
        salt: request.salt,
        params: request.params,
      );

  /// Derives a hash for a brand-new password under [params], returning it with
  /// the salt it was made with.
  static Future<({Uint8List salt, Uint8List hash})> hashNew(
    String password, {
    Map<String, dynamic> params = AccountRecord.defaultKdfParams,
  }) async {
    final salt = newSalt();
    return (
      salt: salt,
      hash: await deriveInBackground(password: password, salt: salt, params: params),
    );
  }

  /// Derives the material that wraps [account]'s master key, as a second KDF
  /// call over [AccountRecord.storageKeySalt].
  ///
  /// Two separate calls over two salts, not one output split in half: the
  /// password hash is written to disk, so anything derived alongside it from
  /// the same salt would be recoverable from the record. With its own salt the
  /// wrapping material cannot be reconstructed from anything stored - it
  /// exists only while a session is open, which is the point of deriving it
  /// from the password at all.
  ///
  /// Throws [StateError] for a record with no storage salt: inventing one
  /// would produce material that unwraps nothing, which reads as data loss.
  static Future<Uint8List> deriveWrappingMaterial(
    AccountRecord account,
    String password,
  ) {
    final salt = account.storageKeySalt;
    if (salt == null) {
      throw StateError(
        'Account ${account.id} predates key wrapping - it has no '
        'storageKeySalt, so no wrapping material can be derived for it.',
      );
    }
    return deriveMaterialFrom(
      secret: password,
      salt: salt,
      params: account.kdfParams,
    );
  }

  /// [KeyWrap.materialLengthBytes] of wrapping material from any secret - a
  /// password or a recovery code - under [params]' cost settings.
  static Future<Uint8List> deriveMaterialFrom({
    required String secret,
    required Uint8List salt,
    required Map<String, dynamic> params,
  }) =>
      deriveInBackground(
        password: secret,
        salt: salt,
        params: {
          ...params,
          'hashLengthBytes': KeyWrap.materialLengthBytes,
        },
      );

  /// True when [password] reproduces [account]'s stored hash.
  ///
  /// The comparison is constant-time in the hash bytes, so a wrong password
  /// takes the same time to reject however many leading bytes it got right.
  static Future<bool> verify(AccountRecord account, String password) async {
    final candidate = await deriveInBackground(
      password: password,
      salt: account.kdfSalt,
      params: account.kdfParams,
    );
    return constantTimeEquals(candidate, account.passwordHash);
  }

  /// Byte compare whose running time doesn't depend on where the first
  /// difference is - it never returns early. Hash lengths aren't secret, so
  /// a length mismatch is folded into the same accumulator.
  static bool constantTimeEquals(List<int> a, List<int> b) {
    var diff = a.length ^ b.length;
    final shared = a.length < b.length ? a.length : b.length;
    for (var i = 0; i < shared; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// PBKDF2 per RFC 8018 with HMAC-SHA256 as the PRF.
  static Uint8List _pbkdf2Sha256({
    required List<int> password,
    required Uint8List salt,
    required int iterations,
    required int lengthBytes,
  }) {
    final hmac = Hmac(sha256, password);
    const blockSize = 32; // SHA-256 output
    final blocks = (lengthBytes + blockSize - 1) ~/ blockSize;
    final out = Uint8List(blocks * blockSize);

    for (var block = 1; block <= blocks; block++) {
      // U1 = PRF(password, salt || INT_32_BE(block))
      final seed = Uint8List(salt.length + 4)
        ..setRange(0, salt.length, salt)
        ..buffer.asByteData().setUint32(salt.length, block);
      var u = Uint8List.fromList(hmac.convert(seed).bytes);
      final acc = Uint8List.fromList(u);

      for (var i = 1; i < iterations; i++) {
        u = Uint8List.fromList(hmac.convert(u).bytes);
        for (var j = 0; j < blockSize; j++) {
          acc[j] ^= u[j];
        }
      }
      out.setRange((block - 1) * blockSize, block * blockSize, acc);
    }
    return Uint8List.sublistView(out, 0, lengthBytes);
  }
}
