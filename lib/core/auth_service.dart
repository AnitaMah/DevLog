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
/// Holds the session - which account is signed in - but no secrets: the
/// password is used inside a call and dropped. Deriving the storage key from
/// it (so the Hive boxes stop depending on the keychain-held key) is step 28
/// and not done here yet.
class AuthService {
  AuthService({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// Hash params used for every new or changed password. Overridable so tests
  /// don't pay for 310k iterations; production always uses the record's own
  /// params to verify, so a test-cheap account stays verifiable.
  Map<String, dynamic> hashParams = AccountRecord.defaultKdfParams;

  String? _sessionAccountId;

  bool get isSignedIn => _sessionAccountId != null;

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
    );
    await DatabaseHelper.saveAccount(account);

    _sessionAccountId = account.id;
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
    await DatabaseHelper.saveAccount(account);

    _sessionAccountId = account.id;
    return AuthResult.success(account);
  }

  /// Ends the session. Nothing is written - the record is untouched.
  void logout() => _sessionAccountId = null;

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
    await DatabaseHelper.saveAccount(account);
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
    return AuthResult.success(account);
  }
}
