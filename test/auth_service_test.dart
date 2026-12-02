// Unit tests for AuthService and PasswordHasher.
//
// Same temp-Hive setup as database_helper_test.dart (Hive.init with a fresh
// dir, not DatabaseHelper.init, which needs path_provider). Accounts are
// hashed with a deliberately cheap iteration count here - production params
// are 310k and would make this suite take minutes.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:dev_log/core/auth_service.dart';
import 'package:dev_log/core/password_hasher.dart';
import 'package:dev_log/database/database_helper.dart';
import 'package:dev_log/models/account_record.dart';

const _cheapParams = {
  'algorithm': 'pbkdf2-hmac-sha256',
  'iterations': 50,
  'hashLengthBytes': 32,
};

void main() {
  late Directory tempDir;
  late AuthService auth;
  late DateTime now;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dev_log_auth_test');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(5)) Hive.registerAdapter(AccountRecordAdapter());
    await Hive.openBox<AccountRecord>('accounts');

    now = DateTime(2026, 12, 2, 12, 0);
    auth = AuthService(clock: () => now)..hashParams = _cheapParams;
  });

  tearDown(() async {
    await Hive.deleteFromDisk();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  group('register', () {
    test('stores a hashed account and opens a session', () async {
      final result = await auth.register(username: 'Ada', password: 'correct horse');

      expect(result.ok, isTrue);
      expect(auth.isSignedIn, isTrue);
      expect(auth.currentAccount!.username, 'ada');
      expect(auth.currentAccount!.createdAt, now);
      expect(auth.currentAccount!.lastLoginAt, now);
      expect(DatabaseHelper.accountCount, 1);
    });

    test('never stores the password itself', () async {
      await auth.register(username: 'ada', password: 'correct horse');
      final stored = DatabaseHelper.getAccountByUsername('ada')!;

      expect(utf8.decode(stored.passwordHash, allowMalformed: true),
          isNot(contains('correct horse')));
      expect(stored.passwordHash, isNot(utf8.encode('correct horse')));
      expect(stored.kdfParams['algorithm'], 'pbkdf2-hmac-sha256');
    });

    test('rejects a username already taken, in any casing', () async {
      await auth.register(username: 'ada', password: 'correct horse');
      final again = await auth.register(username: '  ADA ', password: 'other pass');

      expect(again.failure, AuthFailure.usernameTaken);
      expect(DatabaseHelper.accountCount, 1);
    });

    test('rejects an empty username or password', () async {
      expect((await auth.register(username: '  ', password: 'p')).failure,
          AuthFailure.usernameEmpty);
      expect((await auth.register(username: 'ada', password: '')).failure,
          AuthFailure.passwordEmpty);
      expect(DatabaseHelper.accountCount, 0);
    });

    test('two accounts with the same password get different hashes', () async {
      await auth.register(username: 'ada', password: 'same pass');
      auth.logout();
      await auth.register(username: 'grace', password: 'same pass');

      final a = DatabaseHelper.getAccountByUsername('ada')!;
      final b = DatabaseHelper.getAccountByUsername('grace')!;
      expect(a.kdfSalt, isNot(b.kdfSalt));
      expect(a.passwordHash, isNot(b.passwordHash));
    });
  });

  group('login', () {
    setUp(() async {
      await auth.register(username: 'ada', password: 'correct horse');
      auth.logout();
    });

    test('accepts the right password and clears the failure count', () async {
      await auth.login(username: 'ada', password: 'wrong');
      expect(DatabaseHelper.getAccountByUsername('ada')!.failedAttempts, 1);

      now = DateTime(2026, 12, 2, 13, 0);
      final result = await auth.login(username: 'ADA', password: 'correct horse');

      expect(result.ok, isTrue);
      expect(auth.isSignedIn, isTrue);
      expect(auth.currentAccount!.failedAttempts, 0);
      expect(auth.currentAccount!.lastLoginAt, DateTime(2026, 12, 2, 13, 0));
    });

    test('counts a wrong password and leaves the session closed', () async {
      final result = await auth.login(username: 'ada', password: 'wrong');

      expect(result.failure, AuthFailure.wrongCredentials);
      expect(auth.isSignedIn, isFalse);
      expect(DatabaseHelper.getAccountByUsername('ada')!.failedAttempts, 1);
    });

    test('reports an unknown username the same way as a wrong password', () async {
      final result = await auth.login(username: 'grace', password: 'whatever');

      expect(result.failure, AuthFailure.wrongCredentials);
      expect(auth.isSignedIn, isFalse);
    });

    test('refuses while a lock is in force, then allows it once it lapses', () async {
      final account = DatabaseHelper.getAccountByUsername('ada')!
        ..lockedUntil = DateTime(2026, 12, 2, 12, 30);
      await DatabaseHelper.saveAccount(account);

      expect((await auth.login(username: 'ada', password: 'correct horse')).failure,
          AuthFailure.accountLocked);

      now = DateTime(2026, 12, 2, 12, 31);
      expect((await auth.login(username: 'ada', password: 'correct horse')).ok, isTrue);
      expect(auth.currentAccount!.lockedUntil, isNull);
    });
  });

  group('logout', () {
    test('closes the session without touching the record', () async {
      await auth.register(username: 'ada', password: 'correct horse');
      final before = DatabaseHelper.getAccountByUsername('ada')!.passwordHash;

      auth.logout();

      expect(auth.isSignedIn, isFalse);
      expect(auth.currentAccount, isNull);
      expect(DatabaseHelper.getAccountByUsername('ada')!.passwordHash, before);
    });
  });

  group('changePassword', () {
    setUp(() async => auth.register(username: 'ada', password: 'old pass'));

    test('re-salts, keeps the session, and only the new password works', () async {
      final oldSalt = auth.currentAccount!.kdfSalt;

      expect((await auth.changePassword(
              currentPassword: 'old pass', newPassword: 'new pass'))
          .ok, isTrue);

      expect(auth.isSignedIn, isTrue);
      expect(auth.currentAccount!.kdfSalt, isNot(oldSalt));

      auth.logout();
      expect((await auth.login(username: 'ada', password: 'old pass')).failure,
          AuthFailure.wrongCredentials);
      expect((await auth.login(username: 'ada', password: 'new pass')).ok, isTrue);
    });

    test('upgrades the stored params to the current cost settings', () async {
      final stale = auth.currentAccount!;
      stale.kdfParams = {..._cheapParams, 'iterations': 10};
      final hashed = await PasswordHasher.hashNew('old pass', params: stale.kdfParams);
      stale
        ..kdfSalt = hashed.salt
        ..passwordHash = hashed.hash;
      await DatabaseHelper.saveAccount(stale);

      await auth.changePassword(currentPassword: 'old pass', newPassword: 'new pass');

      expect(auth.currentAccount!.kdfParams['iterations'], 50);
    });

    test('rejects a wrong current password, an unchanged one, and no session', () async {
      expect((await auth.changePassword(
              currentPassword: 'wrong', newPassword: 'new pass'))
          .failure, AuthFailure.wrongCredentials);
      expect((await auth.changePassword(
              currentPassword: 'old pass', newPassword: 'old pass'))
          .failure, AuthFailure.passwordUnchanged);
      expect((await auth.changePassword(
              currentPassword: 'old pass', newPassword: ''))
          .failure, AuthFailure.passwordEmpty);

      auth.logout();
      expect((await auth.changePassword(
              currentPassword: 'old pass', newPassword: 'new pass'))
          .failure, AuthFailure.notSignedIn);
    });
  });

  group('deleteAccount', () {
    setUp(() async => auth.register(username: 'ada', password: 'correct horse'));

    test('removes the record and signs out', () async {
      final result = await auth.deleteAccount(password: 'correct horse');

      expect(result.ok, isTrue);
      expect(auth.isSignedIn, isFalse);
      expect(DatabaseHelper.getAccountByUsername('ada'), isNull);
    });

    test('keeps the account on a wrong password', () async {
      final result = await auth.deleteAccount(password: 'wrong');

      expect(result.failure, AuthFailure.wrongCredentials);
      expect(auth.isSignedIn, isTrue);
      expect(DatabaseHelper.accountCount, 1);
    });

    test('needs a session', () async {
      auth.logout();

      expect((await auth.deleteAccount(password: 'correct horse')).failure,
          AuthFailure.notSignedIn);
      expect(DatabaseHelper.accountCount, 1);
    });
  });

  group('storage key', () {
    test('register derives a key with its own salt, not the hash salt', () async {
      await auth.register(username: 'ada', password: 'correct horse');
      final account = auth.currentAccount!;

      expect(auth.storageKey, hasLength(AccountRecord.storageKeyLengthBytes));
      expect(account.storageKeySalt, hasLength(AccountRecord.saltLengthBytes));
      expect(account.storageKeySalt, isNot(account.kdfSalt));
      expect(auth.storageKey, isNot(account.passwordHash));
    });

    test('the key is reproducible from the password alone', () async {
      await auth.register(username: 'ada', password: 'correct horse');
      final atRegister = auth.storageKey!;

      auth.logout();
      await auth.login(username: 'ada', password: 'correct horse');

      expect(auth.storageKey, atRegister);
    });

    test('two accounts on the same password get different keys', () async {
      await auth.register(username: 'ada', password: 'same pass');
      final adaKey = auth.storageKey!;
      auth.logout();
      await auth.register(username: 'grace', password: 'same pass');

      expect(auth.storageKey, isNot(adaKey));
    });

    test('nothing stored can reconstruct it', () async {
      await auth.register(username: 'ada', password: 'correct horse');
      final key = auth.storageKey!;
      final stored = DatabaseHelper.getAccountByUsername('ada')!;

      // The only KDF output on disk is the password hash, over a different
      // salt - so it is not the key, and neither salt is.
      expect(key, isNot(stored.passwordHash));
      expect(key, isNot(stored.kdfSalt));
      expect(key, isNot(stored.storageKeySalt));
    });

    test('logout, a wrong password and a failed delete all leave no key', () async {
      await auth.register(username: 'ada', password: 'correct horse');
      auth.logout();
      expect(auth.storageKey, isNull);

      await auth.login(username: 'ada', password: 'wrong');
      expect(auth.storageKey, isNull);

      await auth.login(username: 'ada', password: 'correct horse');
      expect(auth.storageKey, isNotNull);
      await auth.deleteAccount(password: 'wrong');
      expect(auth.storageKey, isNotNull); // still signed in
      await auth.deleteAccount(password: 'correct horse');
      expect(auth.storageKey, isNull);
    });

    test('changePassword rotates the key and reports both to the hook', () async {
      Uint8List? seenPrevious;
      Uint8List? seenCurrent;
      auth = AuthService(
        clock: () => now,
        onStorageKeyRotated: (previous, current) async {
          seenPrevious = previous;
          seenCurrent = current;
        },
      )..hashParams = _cheapParams;

      await auth.register(username: 'ada', password: 'old pass');
      final before = auth.storageKey!;

      await auth.changePassword(currentPassword: 'old pass', newPassword: 'new pass');

      expect(auth.storageKey, isNot(before));
      expect(seenPrevious, before);
      expect(seenCurrent, auth.storageKey);
      // The salt is kept, so only the password moved.
      expect(auth.currentAccount!.storageKeySalt, isNotNull);
    });

    test('a record from before derivation gets a salt on its next login', () async {
      await auth.register(username: 'ada', password: 'correct horse');
      final legacy = auth.currentAccount!..storageKeySalt = null;
      await DatabaseHelper.saveAccount(legacy);
      auth.logout();

      expect(
          () => PasswordHasher.deriveStorageKey(legacy, 'correct horse'),
          throwsStateError);

      await auth.login(username: 'ada', password: 'correct horse');

      expect(auth.currentAccount!.storageKeySalt, isNotNull);
      expect(auth.storageKey, hasLength(AccountRecord.storageKeyLengthBytes));
    });
  });

  group('PasswordHasher', () {
    test('is deterministic for the same password, salt and params', () async {
      final salt = PasswordHasher.newSalt();
      final a = await PasswordHasher.deriveInBackground(
          password: 'pw', salt: salt, params: _cheapParams);
      final b = PasswordHasher.derive(
          password: 'pw', salt: salt, params: _cheapParams);

      expect(a, b);
      expect(a, hasLength(32));
    });

    test('a different salt or iteration count changes the output', () {
      final salt = PasswordHasher.newSalt();
      final base = PasswordHasher.derive(
          password: 'pw', salt: salt, params: _cheapParams);

      expect(
          PasswordHasher.derive(
              password: 'pw', salt: PasswordHasher.newSalt(), params: _cheapParams),
          isNot(base));
      expect(
          PasswordHasher.derive(
              password: 'pw',
              salt: salt,
              params: {..._cheapParams, 'iterations': 51}),
          isNot(base));
    });

    test('matches the RFC 6070-style PBKDF2-HMAC-SHA256 vector', () {
      // password "password", salt "salt", 1 iteration, 32 bytes.
      final out = PasswordHasher.derive(
        password: 'password',
        salt: Uint8List.fromList(utf8.encode('salt')),
        params: {
          'algorithm': 'pbkdf2-hmac-sha256',
          'iterations': 1,
          'hashLengthBytes': 32,
        },
      );

      expect(
        out.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      );
    });

    test('newSalt returns the documented length and fresh bytes each call', () {
      expect(PasswordHasher.newSalt(), hasLength(AccountRecord.saltLengthBytes));
      expect(PasswordHasher.newSalt(), isNot(PasswordHasher.newSalt()));
    });

    test('refuses params it cannot honour instead of verifying false', () {
      final salt = PasswordHasher.newSalt();

      expect(
          () => PasswordHasher.derive(
              password: 'pw', salt: salt, params: AccountRecord.argon2idKdfParams),
          throwsUnsupportedError);
      expect(
          () => PasswordHasher.derive(
              password: 'pw',
              salt: salt,
              params: {..._cheapParams, 'iterations': 0}),
          throwsArgumentError);
      expect(
          () => PasswordHasher.derive(
              password: 'pw',
              salt: salt,
              params: {..._cheapParams, 'hashLengthBytes': null}),
          throwsArgumentError);
    });

    test('constantTimeEquals compares content, not identity or length', () {
      expect(PasswordHasher.constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
      expect(PasswordHasher.constantTimeEquals([1, 2, 3], [1, 2, 4]), isFalse);
      expect(PasswordHasher.constantTimeEquals([1, 2, 3], [1, 2]), isFalse);
      expect(PasswordHasher.constantTimeEquals([], []), isTrue);
    });
  });
}
