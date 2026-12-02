import 'dart:typed_data';

import '../database/database_helper.dart';
import '../helpers/id_generator.dart';
import '../models/account_record.dart';
import 'password_hasher.dart';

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
}

/// The outcome of an auth call: an account on success, a reason on failure.
class AuthResult {
  const AuthResult.success(this.account) : failure = null;
  const AuthResult.failed(this.failure) : account = null;

  final AccountRecord? account;
  final AuthFailure? failure;

  bool get ok => failure == null;
}

/// Registration, sign-in and account maintenance over [AccountRecord]s.
///
/// Holds the session: which account is signed in, and the storage key derived
/// from its password. The password itself is used inside a call and dropped;
/// the key lives in memory only, never on disk, and goes when the session
/// closes - that is what makes it worth more than the keychain-held key it is
/// meant to replace.
///
/// Switching the content boxes over to [storageKey] - re-encrypting what is
/// already written, with a backup and a verified read before the old copy
/// goes - is Coder 5's step 44. Until that lands the boxes still open under
/// the keychain key and [onStorageKeyRotated] is where the re-encryption
/// hooks in.
class AuthService {
  AuthService({DateTime Function()? clock, this.onStorageKeyRotated})
      : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// Called when a password change produces a different storage key, with the
  /// key the boxes were written under and the one they now need. Step 44 fills
  /// this with the re-encryption pass; until then a password change leaves the
  /// boxes on the old key, which is why nothing reads [storageKey] yet.
  final Future<void> Function(Uint8List previous, Uint8List current)?
      onStorageKeyRotated;

  /// Hash params used for every new or changed password. Overridable so tests
  /// don't pay for 310k iterations; production always uses the record's own
  /// params to verify, so a test-cheap account stays verifiable.
  Map<String, dynamic> hashParams = AccountRecord.defaultKdfParams;

  String? _sessionAccountId;
  Uint8List? _storageKey;

  bool get isSignedIn => _sessionAccountId != null;

  /// The 32-byte AES key for the content boxes, derived from the password of
  /// the signed-in account. Null while signed out - there is deliberately no
  /// way to get it back without the password.
  Uint8List? get storageKey => _storageKey;

  /// The signed-in account, re-read from storage so callers never hold a
  /// stale copy. Null when signed out.
  AccountRecord? get currentAccount {
    final id = _sessionAccountId;
    return id == null ? null : DatabaseHelper.getAccountById(id);
  }

  /// Creates an account and signs it in. Fails if [username] is taken.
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
    if (DatabaseHelper.getAccountByUsername(name) != null) {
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
    await DatabaseHelper.saveAccount(account);

    _sessionAccountId = account.id;
    _storageKey = await PasswordHasher.deriveStorageKey(account, password);
    return AuthResult.success(account);
  }

  /// Verifies [password] against the stored hash and opens a session.
  ///
  /// Counts failures on the record and refuses while a lock is in force. It
  /// never sets a lock itself: choosing N and the backoff schedule is step 30.
  Future<AuthResult> login({
    required String username,
    required String password,
  }) async {
    final account = DatabaseHelper.getAccountByUsername(username);
    if (account == null) {
      // Spend the same work an existing account would, so a missing username
      // isn't distinguishable from a wrong password by how long this takes.
      await PasswordHasher.hashNew(password, params: hashParams);
      return const AuthResult.failed(AuthFailure.wrongCredentials);
    }
    if (account.isLockedAt(_clock())) {
      return const AuthResult.failed(AuthFailure.accountLocked);
    }

    if (!await PasswordHasher.verify(account, password)) {
      account.failedAttempts += 1;
      await DatabaseHelper.saveAccount(account);
      return const AuthResult.failed(AuthFailure.wrongCredentials);
    }

    account.failedAttempts = 0;
    account.lockedUntil = null;
    account.lastLoginAt = _clock();
    // A record from before storage-key derivation has no salt to derive from;
    // give it one now, on the one occasion the password is in hand.
    account.storageKeySalt ??= PasswordHasher.newSalt();
    await DatabaseHelper.saveAccount(account);

    _sessionAccountId = account.id;
    // Sequential, not concurrent with the verify above: deriving first would
    // spend the same work again on every wrong password.
    _storageKey = await PasswordHasher.deriveStorageKey(account, password);
    return AuthResult.success(account);
  }

  /// Ends the session and drops the storage key. Nothing is written - the
  /// record is untouched.
  void logout() {
    _sessionAccountId = null;
    _storageKey = null;
  }

  /// Re-hashes the signed-in account under a new password, with a new salt
  /// and the current [hashParams] (so an account hashed under older cost
  /// settings is upgraded on the way through). The session stays open.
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

    final hashed = await PasswordHasher.hashNew(newPassword, params: hashParams);
    account.kdfSalt = hashed.salt;
    account.passwordHash = hashed.hash;
    account.kdfParams = Map<String, dynamic>.from(hashParams);
    account.failedAttempts = 0;
    account.lockedUntil = null;
    account.storageKeySalt ??= PasswordHasher.newSalt();
    await DatabaseHelper.saveAccount(account);

    // The storage key follows the password, so it changes here. The salt is
    // kept so the only moving part is the password itself.
    final previous = _storageKey;
    _storageKey = await PasswordHasher.deriveStorageKey(account, newPassword);
    if (previous != null && onStorageKeyRotated != null) {
      await onStorageKeyRotated!(previous, _storageKey!);
    }
    return AuthResult.success(account);
  }

  /// Deletes the signed-in account's credentials after re-checking its
  /// password, then signs out.
  ///
  /// Only the credential record goes. The account's modules and notes are
  /// removed with the owner filtering in Coder 5's steps 42-44 - until
  /// `ownerId` exists there is nothing here to tell one account's content
  /// from another's, and deleting everything would take a second account's
  /// data with it.
  Future<AuthResult> deleteAccount({required String password}) async {
    final account = currentAccount;
    if (account == null) return const AuthResult.failed(AuthFailure.notSignedIn);
    if (!await PasswordHasher.verify(account, password)) {
      return const AuthResult.failed(AuthFailure.wrongCredentials);
    }

    await DatabaseHelper.deleteAccount(account.id);
    _sessionAccountId = null;
    _storageKey = null;
    return AuthResult.success(account);
  }
}
