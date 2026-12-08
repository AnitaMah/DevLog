import 'dart:typed_data';

import '../database/account_repository.dart';
import '../database/backup_repository.dart';
import '../database/owner_context.dart';
import '../database/repositories.dart';
import '../helpers/id_generator.dart';
import '../models/account_record.dart';
import 'key_wrap.dart';
import 'lockout_policy.dart';
import 'password_hasher.dart';
import 'recovery_code.dart';

/// Why an auth call didn't go through. Deliberately coarse on the login path:
/// an unknown username and a wrong password both report [wrongCredentials],
/// so the screen can't be used to enumerate accounts.
enum AuthFailure {
  usernameEmpty,
  usernameTaken,
  passwordEmpty,
  wrongCredentials,
  accountLocked,
  notSignedIn,
  passwordUnchanged,
  recoveryCodeMalformed,
  recoveryCodeWrong,
  noRecoveryCode,
}

/// The outcome of an auth call: an account on success, a reason on failure.
class AuthResult {
  const AuthResult.success(this.account, {this.recoveryCode})
      : failure = null,
        blockedUntil = null;
  const AuthResult.failed(this.failure, {this.blockedUntil})
      : account = null,
        recoveryCode = null;

  final AccountRecord? account;
  final AuthFailure? failure;

  /// For [AuthFailure.accountLocked]: when the next attempt is allowed, so the
  /// screen can say how long rather than just refusing.
  final DateTime? blockedUntil;

  /// Set only by [AuthService.register] and [AuthService.resetRecoveryCode]:
  /// the plaintext recovery code, the one time it is ever available. It is not
  /// stored anywhere in recoverable form, so a caller that drops it without
  /// showing it to the user has thrown it away.
  final String? recoveryCode;

  bool get ok => failure == null;
}

/// Registration, sign-in and account maintenance over [AccountRecord]s.
///
/// Holds the session: which account is signed in, and that account's master
/// key - the key the content boxes are encrypted with. The password itself is
/// used inside a call and dropped; the master key lives in memory only and
/// goes when the session closes, which is what makes it worth more than the
/// keychain-held key it is meant to replace.
///
/// The master key is random and fixed for the life of the account. The
/// password doesn't produce it, it only unwraps it, and the recovery code
/// unwraps the same key a second way. That is what makes a forgotten password
/// survivable: a reset re-wraps the key it already had instead of changing
/// what the boxes were written under.
///
/// Switching the content boxes over to [storageKey] - re-encrypting what is
/// already written, with a backup and a verified read before the old copy
/// goes - happens once, the first time an account signs in
/// ([AccountRepository.migrateContentEncryptionKey], step 44). It is a one-time
/// migration, not something a password change can trigger.
class AuthService {
  AuthService({
    DateTime Function()? clock,
    this.lockout = const LockoutPolicy(),
    AccountRepository? accounts,
    BackupRepository? backup,
    OwnerContext? owner,
  })  : _clock = clock ?? DateTime.now,
        _accounts = accounts ?? Repositories.accounts,
        _backup = backup ?? Repositories.backup,
        _owner = owner ?? Repositories.ownerContext;

  final DateTime Function() _clock;
  final AccountRepository _accounts;
  final BackupRepository _backup;
  final OwnerContext _owner;

  /// How failures are throttled and when the account locks.
  final LockoutPolicy lockout;

  /// Hash params used for every new or changed password. Overridable so tests
  /// don't pay for 310k iterations; production always uses the record's own
  /// params to verify, so a test-cheap account stays verifiable.
  Map<String, dynamic> hashParams = AccountRecord.defaultKdfParams;

  String? _sessionAccountId;
  Uint8List? _storageKey;

  bool get isSignedIn => _sessionAccountId != null;

  /// The 32-byte AES key the content boxes are encrypted with, unwrapped from
  /// the signed-in account. Null while signed out - there is deliberately no
  /// way to get it back without the password or the recovery code.
  Uint8List? get storageKey => _storageKey;

  /// The signed-in account, re-read from storage so callers never hold a
  /// stale copy. Null when signed out.
  AccountRecord? get currentAccount {
    final id = _sessionAccountId;
    return id == null ? null : _accounts.getAccountById(id);
  }

  /// Creates an account, signs it in, and issues its recovery code.
  ///
  /// The returned [AuthResult.recoveryCode] is the only time that code is
  /// readable - show it, then call [confirmRecoveryCodeSaved] once the user
  /// says they have it. Until they do,
  /// [requiresRecoveryCodeConfirmation] stays true and registration is not
  /// finished.
  ///
  /// Only emptiness is checked here - the strength policy (length, common
  /// passwords, meter) lives with the registration screen, step 34.
  Future<AuthResult> register({
    required String username,
    required String password,
  }) async {
    final name = username.trim().toLowerCase();
    if (name.isEmpty) return const AuthResult.failed(AuthFailure.usernameEmpty);
    if (password.isEmpty) return const AuthResult.failed(AuthFailure.passwordEmpty);
    if (_accounts.getAccountByUsername(name) != null) {
      return const AuthResult.failed(AuthFailure.usernameTaken);
    }

    final hashed = await PasswordHasher.hashNew(password, params: hashParams);
    final account = AccountRecord(
      id: generateId(),
      username: name,
      kdfSalt: hashed.salt,
      passwordHash: hashed.hash,
      kdfParams: Map<String, dynamic>.from(hashParams),
      createdAt: _clock(),
      lastLoginAt: _clock(),
      storageKeySalt: PasswordHasher.newSalt(),
    );

    // One random key, wrapped twice: once under the password, once under the
    // recovery code. Neither wrap can be read without its own secret.
    final masterKey = KeyWrap.newMasterKey();
    account.wrappedMasterKey = KeyWrap.wrap(
      masterKey,
      await PasswordHasher.deriveWrappingMaterial(account, password),
    );
    final code = RecoveryCode.generate();
    await _attachRecoveryCode(account, masterKey, code);
    _accounts.saveAccount(account);

    // The very first account on a device inherits whatever modules/notes
    // already exist there (step 42) - content written before accounts
    // existed has no owner otherwise. A second account never reaches this:
    // by the time it registers, nothing ownerless is left to claim.
    final isFirstAccount = _accounts.accountCount == 1;
    await _openSession(account, masterKey, claimOrphans: isFirstAccount);
    return AuthResult.success(account, recoveryCode: code);
  }

  /// True while the signed-in account has a recovery code the user hasn't
  /// acknowledged. The registration flow should not let them past this.
  bool get requiresRecoveryCodeConfirmation {
    final account = currentAccount;
    return account != null && !account.hasConfirmedRecoveryCode;
  }

  /// Records that the user confirmed they saved the code. Nothing about the
  /// code itself changes - this is the acknowledgement, not the code.
  Future<AuthResult> confirmRecoveryCodeSaved() async {
    final account = currentAccount;
    if (account == null) return const AuthResult.failed(AuthFailure.notSignedIn);
    if (account.recoveryWrappedMasterKey == null) {
      return const AuthResult.failed(AuthFailure.noRecoveryCode);
    }

    account.recoveryCodeConfirmedAt = _clock();
    _accounts.saveAccount(account);
    return AuthResult.success(account);
  }

  /// Issues a fresh code for the signed-in account, invalidating the old one.
  /// Needs the password, since it re-wraps the master key.
  Future<AuthResult> resetRecoveryCode({required String password}) async {
    final account = currentAccount;
    if (account == null) return const AuthResult.failed(AuthFailure.notSignedIn);
    if (!await PasswordHasher.verify(account, password)) {
      return const AuthResult.failed(AuthFailure.wrongCredentials);
    }

    final masterKey = KeyWrap.unwrap(
      account.wrappedMasterKey!,
      await PasswordHasher.deriveWrappingMaterial(account, password),
    );
    if (masterKey == null) {
      return const AuthResult.failed(AuthFailure.wrongCredentials);
    }

    final code = RecoveryCode.generate();
    account.recoveryCodeConfirmedAt = null;
    await _attachRecoveryCode(account, masterKey, code);
    _accounts.saveAccount(account);
    return AuthResult.success(account, recoveryCode: code);
  }

  /// Resets the password using the recovery code, keeping the data readable:
  /// the code unwraps the master key, the new password wraps the same key
  /// again. Signs the account in and issues a new code, since the old one is
  /// spent.
  Future<AuthResult> resetPasswordWithRecoveryCode({
    required String username,
    required String recoveryCode,
    required String newPassword,
  }) async {
    if (newPassword.isEmpty) {
      return const AuthResult.failed(AuthFailure.passwordEmpty);
    }
    if (!RecoveryCode.looksValid(recoveryCode)) {
      return const AuthResult.failed(AuthFailure.recoveryCodeMalformed);
    }

    final account = _accounts.getAccountByUsername(username);
    if (account == null || account.recoveryWrappedMasterKey == null) {
      return const AuthResult.failed(AuthFailure.recoveryCodeWrong);
    }

    final masterKey = KeyWrap.unwrap(
      account.recoveryWrappedMasterKey!,
      await PasswordHasher.deriveMaterialFrom(
        secret: RecoveryCode.normalize(recoveryCode),
        salt: account.recoveryCodeSalt!,
        params: account.kdfParams,
      ),
    );
    if (masterKey == null) {
      return const AuthResult.failed(AuthFailure.recoveryCodeWrong);
    }

    final hashed = await PasswordHasher.hashNew(newPassword, params: hashParams);
    account
      ..kdfSalt = hashed.salt
      ..passwordHash = hashed.hash
      ..kdfParams = Map<String, dynamic>.from(hashParams)
      ..storageKeySalt = PasswordHasher.newSalt()
      ..failedAttempts = 0
      ..lockedUntil = null
      ..lastLoginAt = _clock()
      ..recoveryCodeConfirmedAt = null;
    account.wrappedMasterKey = KeyWrap.wrap(
      masterKey,
      await PasswordHasher.deriveWrappingMaterial(account, newPassword),
    );
    final code = RecoveryCode.generate();
    await _attachRecoveryCode(account, masterKey, code);
    _accounts.saveAccount(account);

    await _openSession(account, masterKey);
    return AuthResult.success(account, recoveryCode: code);
  }

  /// Wraps [masterKey] under [code] with a fresh salt, leaving the password
  /// wrap alone.
  Future<void> _attachRecoveryCode(
    AccountRecord account,
    Uint8List masterKey,
    String code,
  ) async {
    account.recoveryCodeSalt = PasswordHasher.newSalt();
    account.recoveryWrappedMasterKey = KeyWrap.wrap(
      masterKey,
      await PasswordHasher.deriveMaterialFrom(
        secret: RecoveryCode.normalize(code),
        salt: account.recoveryCodeSalt!,
        params: account.kdfParams,
      ),
    );
  }

  /// Verifies [password] against the stored hash and opens a session.
  ///
  /// Failures are counted on the record and each one pushes the next allowed
  /// attempt further out, per [lockout]; at the threshold the account locks
  /// outright. While a block is in force the password is not even hashed, and
  /// a correct one is refused too - waiting out the delay is the point.
  Future<AuthResult> login({
    required String username,
    required String password,
  }) async {
    final account = _accounts.getAccountByUsername(username);
    if (account == null) {
      // Spend the same work an existing account would, so a missing username
      // isn't distinguishable from a wrong password by how long this takes.
      await PasswordHasher.hashNew(password, params: hashParams);
      return const AuthResult.failed(AuthFailure.wrongCredentials);
    }
    final now = _clock();
    if (account.isLockedAt(now)) {
      return AuthResult.failed(
        AuthFailure.accountLocked,
        blockedUntil: account.lockedUntil,
      );
    }
    if (account.lockedUntil != null && lockout.isLockedOut(account.failedAttempts)) {
      // A full lockout has been served - back to a clean slate, so the next
      // typo doesn't re-lock immediately. A merely throttled account keeps its
      // count, otherwise the delay would never escalate.
      account.failedAttempts = 0;
      account.lockedUntil = null;
    }

    if (!await PasswordHasher.verify(account, password)) {
      account.failedAttempts += 1;
      account.lockedUntil = lockout.blockedUntil(account.failedAttempts, now);
      _accounts.saveAccount(account);
      return AuthResult.failed(
        AuthFailure.wrongCredentials,
        blockedUntil: account.lockedUntil,
      );
    }

    account.failedAttempts = 0;
    account.lockedUntil = null;
    account.lastLoginAt = _clock();
    _accounts.saveAccount(account);

    // Sequential, not concurrent with the verify above: unwrapping first would
    // spend the same KDF work again on every wrong password.
    final masterKey = KeyWrap.unwrap(
      account.wrappedMasterKey!,
      await PasswordHasher.deriveWrappingMaterial(account, password),
    );
    if (masterKey == null) {
      // The hash verified but the wrap didn't: the record has been edited
      // underneath us. Refusing is the only safe answer - handing the cipher
      // 32 wrong bytes would look like corrupt boxes.
      return const AuthResult.failed(AuthFailure.wrongCredentials);
    }

    await _openSession(account, masterKey);
    return AuthResult.success(account);
  }

  /// Ends the session and drops the storage key. Nothing is written - the
  /// record is untouched.
  void logout() {
    _sessionAccountId = null;
    _storageKey = null;
    _owner.ownerId = null;
  }

  /// Opens the session for [account] with its unwrapped [masterKey]: marks
  /// it signed in, points [Repositories.ownerContext] at its data (step 42/43), claims
  /// any ownerless legacy content when [claimOrphans] is set, and - the
  /// first time this account signs in - re-encrypts the content boxes under
  /// [masterKey] (step 44).
  Future<void> _openSession(
    AccountRecord account,
    Uint8List masterKey, {
    bool claimOrphans = false,
  }) async {
    _sessionAccountId = account.id;
    _storageKey = masterKey;
    _owner.ownerId = account.id;

    if (claimOrphans) {
      _accounts.claimOrphanedContent(account.id);
    }
    if (account.contentKeyMigratedAt == null && _accounts.contentBoxesOpen) {
      final migrated =
          await _accounts.migrateContentEncryptionKey(masterKey, backup: _backup);
      migrated.when(
        ok: (_) {},
        err: (error) => throw (error.cause ?? Exception(error.message)),
      );
      account.contentKeyMigratedAt = _clock();
      _accounts.saveAccount(account);
    }
  }

  /// Re-hashes the signed-in account under a new password, with a new salt
  /// and the current [hashParams] (so an account hashed under older cost
  /// settings is upgraded on the way through), and re-wraps the master key
  /// under the new password. The session stays open and [storageKey] does not
  /// change - the boxes stay readable with no re-encryption.
  ///
  /// The recovery code is untouched: it wraps the same master key, so it still
  /// works after a password change.
  Future<AuthResult> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final account = currentAccount;
    if (account == null) return const AuthResult.failed(AuthFailure.notSignedIn);
    if (newPassword.isEmpty) {
      return const AuthResult.failed(AuthFailure.passwordEmpty);
    }
    if (!await PasswordHasher.verify(account, currentPassword)) {
      return const AuthResult.failed(AuthFailure.wrongCredentials);
    }
    if (currentPassword == newPassword) {
      return const AuthResult.failed(AuthFailure.passwordUnchanged);
    }

    final masterKey = KeyWrap.unwrap(
      account.wrappedMasterKey!,
      await PasswordHasher.deriveWrappingMaterial(account, currentPassword),
    );
    if (masterKey == null) {
      return const AuthResult.failed(AuthFailure.wrongCredentials);
    }

    final hashed = await PasswordHasher.hashNew(newPassword, params: hashParams);
    account
      ..kdfSalt = hashed.salt
      ..passwordHash = hashed.hash
      ..kdfParams = Map<String, dynamic>.from(hashParams)
      ..storageKeySalt = PasswordHasher.newSalt()
      ..failedAttempts = 0
      ..lockedUntil = null;
    account.wrappedMasterKey = KeyWrap.wrap(
      masterKey,
      await PasswordHasher.deriveWrappingMaterial(account, newPassword),
    );
    _accounts.saveAccount(account);

    _storageKey = masterKey;
    return AuthResult.success(account);
  }

  /// Deletes the signed-in account's credentials and its modules/notes
  /// (by `ownerId`, so another account's content is untouched) after
  /// re-checking its password, then signs out.
  Future<AuthResult> deleteAccount({required String password}) async {
    final account = currentAccount;
    if (account == null) return const AuthResult.failed(AuthFailure.notSignedIn);
    if (!await PasswordHasher.verify(account, password)) {
      return const AuthResult.failed(AuthFailure.wrongCredentials);
    }

    _accounts.deleteContentForOwner(account.id);
    _accounts.deleteAccount(account.id);
    _sessionAccountId = null;
    _storageKey = null;
    _owner.ownerId = null;
    return AuthResult.success(account);
  }
}
