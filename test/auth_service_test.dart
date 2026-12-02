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
import 'package:dev_log/core/key_wrap.dart';
import 'package:dev_log/core/lockout_policy.dart';
import 'package:dev_log/core/password_hasher.dart';
import 'package:dev_log/core/recovery_code.dart';
import 'package:dev_log/database/database_helper.dart';
import 'package:dev_log/helpers/auto_backup.dart';
import 'package:dev_log/models/account_record.dart';
import 'package:dev_log/models/module.dart';
import 'package:dev_log/models/note.dart';
import 'package:dev_log/models/user_model.dart';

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
      // Registered under cheaper settings than the service now uses - the
      // wrap, the hash and the params all have to move together.
      auth.logout();
      auth.hashParams = {..._cheapParams, 'iterations': 10};
      await auth.register(username: 'grace', password: 'old pass');
      expect(auth.currentAccount!.kdfParams['iterations'], 10);

      auth.hashParams = _cheapParams;
      await auth.changePassword(currentPassword: 'old pass', newPassword: 'new pass');

      expect(auth.currentAccount!.kdfParams['iterations'], 50);

      // And the key still unwraps under the upgraded params.
      final key = auth.storageKey;
      auth.logout();
      await auth.login(username: 'grace', password: 'new pass');
      expect(auth.storageKey, key);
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
    test('register wraps a random key under its own salt', () async {
      await auth.register(username: 'ada', password: 'correct horse');
      final account = auth.currentAccount!;

      expect(auth.storageKey, hasLength(AccountRecord.storageKeyLengthBytes));
      expect(account.storageKeySalt, hasLength(AccountRecord.saltLengthBytes));
      expect(account.storageKeySalt, isNot(account.kdfSalt));
      expect(account.wrappedMasterKey, isNotNull);
      // What is on disk is the wrap, not the key - and the key is not the
      // password hash either.
      expect(account.wrappedMasterKey, isNot(auth.storageKey));
      expect(auth.storageKey, isNot(account.passwordHash));
    });

    test('the same key comes back on the next login', () async {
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

      expect(key, isNot(stored.passwordHash));
      expect(key, isNot(stored.kdfSalt));
      expect(key, isNot(stored.storageKeySalt));
      expect(key, isNot(stored.wrappedMasterKey));
      expect(key, isNot(stored.recoveryWrappedMasterKey));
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

    test('a password change keeps the key, so the boxes stay readable', () async {
      await auth.register(username: 'ada', password: 'old pass');
      final before = auth.storageKey!;

      await auth.changePassword(currentPassword: 'old pass', newPassword: 'new pass');
      expect(auth.storageKey, before);

      auth.logout();
      await auth.login(username: 'ada', password: 'new pass');
      expect(auth.storageKey, before);
    });

    test('a tampered wrap is refused rather than handed to the cipher', () async {
      await auth.register(username: 'ada', password: 'correct horse');
      final account = auth.currentAccount!;
      final mangled = Uint8List.fromList(account.wrappedMasterKey!);
      mangled[0] ^= 0xFF;
      account.wrappedMasterKey = mangled;
      await DatabaseHelper.saveAccount(account);
      auth.logout();

      final result = await auth.login(username: 'ada', password: 'correct horse');

      expect(result.failure, AuthFailure.wrongCredentials);
      expect(auth.storageKey, isNull);
    });
  });

  group('backoff and lockout', () {
    const policy = LockoutPolicy(
      freeAttempts: 2,
      firstDelay: Duration(seconds: 1),
      maxDelay: Duration(seconds: 8),
      lockAfterAttempts: 6,
      lockDuration: Duration(minutes: 30),
    );

    late String issuedCode;

    setUp(() async {
      auth = AuthService(clock: () => now, lockout: policy)
        ..hashParams = _cheapParams;
      issuedCode =
          (await auth.register(username: 'ada', password: 'correct horse'))
              .recoveryCode!;
      auth.logout();
    });

    Future<AuthResult> wrong() =>
        auth.login(username: 'ada', password: 'wrong');

    test('the first few failures cost nothing', () async {
      expect((await wrong()).blockedUntil, isNull);
      expect((await wrong()).blockedUntil, isNull);
      expect(DatabaseHelper.getAccountByUsername('ada')!.lockedUntil, isNull);
    });

    test('then the wait doubles, up to the cap', () async {
      await wrong();
      await wrong();

      expect((await wrong()).blockedUntil, now.add(const Duration(seconds: 1)));
      now = now.add(const Duration(seconds: 1));
      expect((await wrong()).blockedUntil, now.add(const Duration(seconds: 2)));
      now = now.add(const Duration(seconds: 2));
      expect((await wrong()).blockedUntil, now.add(const Duration(seconds: 4)));
      now = now.add(const Duration(seconds: 4));
      // Sixth failure is the threshold, so this is the lockout, not the cap.
      expect((await wrong()).blockedUntil, now.add(const Duration(minutes: 30)));
    });

    test('a correct password inside the wait is refused too', () async {
      await wrong();
      await wrong();
      await wrong();

      final result = await auth.login(username: 'ada', password: 'correct horse');

      expect(result.failure, AuthFailure.accountLocked);
      expect(result.blockedUntil, isNotNull);
      expect(auth.isSignedIn, isFalse);
    });

    test('the wait is on the record, so it survives a restart', () async {
      await wrong();
      await wrong();
      await wrong();

      // A fresh service, as after an app restart - the block still holds.
      auth = AuthService(clock: () => now, lockout: policy)
        ..hashParams = _cheapParams;
      expect((await auth.login(username: 'ada', password: 'correct horse')).failure,
          AuthFailure.accountLocked);

      now = now.add(const Duration(seconds: 2));
      expect((await auth.login(username: 'ada', password: 'correct horse')).ok,
          isTrue);
    });

    test('a success clears the count and the block', () async {
      await wrong();
      await wrong();
      await wrong();
      now = now.add(const Duration(seconds: 2));

      expect((await auth.login(username: 'ada', password: 'correct horse')).ok,
          isTrue);

      final account = DatabaseHelper.getAccountByUsername('ada')!;
      expect(account.failedAttempts, 0);
      expect(account.lockedUntil, isNull);
    });

    test('a throttled account keeps escalating rather than restarting', () async {
      for (var i = 0; i < 3; i++) {
        await wrong();
      }
      now = now.add(const Duration(seconds: 1));

      // Fourth failure, not a first one: the wait is 2s, not 1s.
      expect((await wrong()).blockedUntil, now.add(const Duration(seconds: 2)));
    });

    test('a served lockout resets the count, so one typo does not re-lock',
        () async {
      for (var i = 0; i < 6; i++) {
        now = now.add(const Duration(minutes: 1));
        await wrong();
      }
      expect(DatabaseHelper.getAccountByUsername('ada')!.failedAttempts, 6);

      now = now.add(const Duration(minutes: 31));
      final result = await wrong();

      final account = DatabaseHelper.getAccountByUsername('ada')!;
      expect(account.failedAttempts, 1);
      expect(result.blockedUntil, isNull);
    });

    test('a recovery reset clears a lockout the user cannot wait out', () async {
      for (var i = 0; i < 6; i++) {
        now = now.add(const Duration(minutes: 1));
        await wrong();
      }
      expect((await auth.login(username: 'ada', password: 'correct horse')).failure,
          AuthFailure.accountLocked);

      final result = await auth.resetPasswordWithRecoveryCode(
        username: 'ada',
        recoveryCode: issuedCode,
        newPassword: 'brand new',
      );

      expect(result.ok, isTrue);
      expect(auth.currentAccount!.failedAttempts, 0);
      expect(auth.currentAccount!.lockedUntil, isNull);
    });

    test('the default policy is the shipped one', () {
      const shipped = LockoutPolicy();

      expect(shipped.delayAfter(3), Duration.zero);
      expect(shipped.delayAfter(4), const Duration(seconds: 1));
      expect(shipped.delayAfter(9), const Duration(seconds: 32));
      expect(shipped.delayAfter(10), const Duration(minutes: 30));
      // The cap is a guard for policies that lock later than the default; the
      // shipped numbers lock before the doubling can reach it.
      expect(
          const LockoutPolicy(lockAfterAttempts: 20).delayAfter(19),
          const Duration(minutes: 5));
      expect(shipped.isLockedOut(9), isFalse);
      expect(shipped.isLockedOut(10), isTrue);
      expect(shipped.blockedUntil(1, now), isNull);
    });
  });

  group('recovery code', () {
    test('register issues a code once and asks for confirmation', () async {
      final result = await auth.register(username: 'ada', password: 'correct horse');

      expect(result.recoveryCode, isNotNull);
      expect(RecoveryCode.looksValid(result.recoveryCode!), isTrue);
      expect(auth.requiresRecoveryCodeConfirmation, isTrue);
      expect(auth.currentAccount!.recoveryCodeConfirmedAt, isNull);

      await auth.confirmRecoveryCodeSaved();

      expect(auth.requiresRecoveryCodeConfirmation, isFalse);
      expect(auth.currentAccount!.recoveryCodeConfirmedAt, now);
      expect(auth.currentAccount!.hasConfirmedRecoveryCode, isTrue);
    });

    test('the code is not recoverable from the record', () async {
      final code =
          (await auth.register(username: 'ada', password: 'correct horse'))
              .recoveryCode!;
      final stored = DatabaseHelper.getAccountByUsername('ada')!;
      final plain = RecoveryCode.normalize(code);

      expect(utf8.decode(stored.recoveryWrappedMasterKey!, allowMalformed: true),
          isNot(contains(plain)));
      expect(utf8.decode(stored.recoveryCodeSalt!, allowMalformed: true),
          isNot(contains(plain)));
    });

    test('it resets the password and keeps the data readable', () async {
      final code = (await auth.register(username: 'ada', password: 'forgotten'))
          .recoveryCode!;
      final key = auth.storageKey!;
      auth.logout();

      final result = await auth.resetPasswordWithRecoveryCode(
          username: 'ada', recoveryCode: code, newPassword: 'brand new');

      expect(result.ok, isTrue);
      expect(auth.isSignedIn, isTrue);
      expect(auth.storageKey, key); // same boxes, no re-encryption
      expect((await auth.login(username: 'ada', password: 'brand new')).ok, isTrue);
    });

    test('a reset hands out a new code and spends the old one', () async {
      final first = (await auth.register(username: 'ada', password: 'forgotten'))
          .recoveryCode!;
      auth.logout();

      final result = await auth.resetPasswordWithRecoveryCode(
          username: 'ada', recoveryCode: first, newPassword: 'brand new');
      expect(result.recoveryCode, isNotNull);
      expect(result.recoveryCode, isNot(first));
      expect(auth.requiresRecoveryCodeConfirmation, isTrue);
      auth.logout();

      expect(
          (await auth.resetPasswordWithRecoveryCode(
                  username: 'ada', recoveryCode: first, newPassword: 'third'))
              .failure,
          AuthFailure.recoveryCodeWrong);
      expect(
          (await auth.resetPasswordWithRecoveryCode(
                  username: 'ada',
                  recoveryCode: result.recoveryCode!,
                  newPassword: 'third'))
              .ok,
          isTrue);
    });

    test('it survives a password change, since it wraps the same key', () async {
      final code = (await auth.register(username: 'ada', password: 'old pass'))
          .recoveryCode!;
      await auth.changePassword(currentPassword: 'old pass', newPassword: 'new pass');
      auth.logout();

      expect(
          (await auth.resetPasswordWithRecoveryCode(
                  username: 'ada', recoveryCode: code, newPassword: 'third'))
              .ok,
          isTrue);
    });

    test('it is accepted however it was transcribed', () async {
      final code = (await auth.register(username: 'ada', password: 'forgotten'))
          .recoveryCode!;
      auth.logout();

      // Lower case, spaces for dashes, and O/l typed for 0/1.
      final sloppy = code
          .toLowerCase()
          .replaceAll('-', ' ')
          .replaceAll('0', 'O')
          .replaceAll('1', 'l');

      expect(
          (await auth.resetPasswordWithRecoveryCode(
                  username: 'ada', recoveryCode: sloppy, newPassword: 'brand new'))
              .ok,
          isTrue);
    });

    test('a wrong, malformed or unknown-account code is refused', () async {
      await auth.register(username: 'ada', password: 'forgotten');
      auth.logout();

      expect(
          (await auth.resetPasswordWithRecoveryCode(
                  username: 'ada',
                  recoveryCode: RecoveryCode.generate(),
                  newPassword: 'brand new'))
              .failure,
          AuthFailure.recoveryCodeWrong);
      expect(
          (await auth.resetPasswordWithRecoveryCode(
                  username: 'ada', recoveryCode: 'ABC-123', newPassword: 'brand new'))
              .failure,
          AuthFailure.recoveryCodeMalformed);
      expect(
          (await auth.resetPasswordWithRecoveryCode(
                  username: 'grace',
                  recoveryCode: RecoveryCode.generate(),
                  newPassword: 'brand new'))
              .failure,
          AuthFailure.recoveryCodeWrong);
      expect(auth.isSignedIn, isFalse);
    });

    test('resetRecoveryCode needs the password and invalidates the old code',
        () async {
      final first =
          (await auth.register(username: 'ada', password: 'correct horse'))
              .recoveryCode!;
      await auth.confirmRecoveryCodeSaved();

      expect((await auth.resetRecoveryCode(password: 'wrong')).failure,
          AuthFailure.wrongCredentials);

      final result = await auth.resetRecoveryCode(password: 'correct horse');
      expect(result.recoveryCode, isNot(first));
      expect(auth.requiresRecoveryCodeConfirmation, isTrue);
      auth.logout();

      expect(
          (await auth.resetPasswordWithRecoveryCode(
                  username: 'ada', recoveryCode: first, newPassword: 'brand new'))
              .failure,
          AuthFailure.recoveryCodeWrong);
      expect(
          (await auth.resetPasswordWithRecoveryCode(
                  username: 'ada',
                  recoveryCode: result.recoveryCode!,
                  newPassword: 'brand new'))
              .ok,
          isTrue);
    });

    test('confirmRecoveryCodeSaved needs a session', () async {
      await auth.register(username: 'ada', password: 'correct horse');
      auth.logout();

      expect((await auth.confirmRecoveryCodeSaved()).failure,
          AuthFailure.notSignedIn);
    });

    test('generated codes are unique and shaped for transcription', () {
      final codes = {for (var i = 0; i < 50; i++) RecoveryCode.generate()};

      expect(codes, hasLength(50));
      expect(codes.first, matches(RegExp(r'^([0-9A-Z]{4}-){7}[0-9A-Z]{4}$')));
      expect(RecoveryCode.normalize(codes.first), hasLength(32));
      expect(RecoveryCode.looksValid('not a code'), isFalse);
    });
  });

  group('ownership and content-key migration (steps 42-44)', () {
    late Directory backupDir;

    setUp(() async {
      if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ModuleAdapter());
      if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(UserModelAdapter());
      if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(NoteAdapter());
      await Hive.openBox<Module>('modules');
      await Hive.openBox<Note>('notes');
      // exportBackupData (part of migrateContentEncryptionKey's backup)
      // reads the user profile box too.
      await Hive.openBox<UserModel>('userBox');

      // migrateContentEncryptionKey backs up through writeAutoBackup, which
      // defaults to path_provider - unavailable here.
      backupDir = Directory('${tempDir.path}/auto_backups');
      autoBackupDir = () async => backupDir;
    });

    tearDown(() {
      resetAutoBackupDir();
      DatabaseHelper.activeOwnerId = null;
    });

    test('register points DatabaseHelper at the new account', () async {
      final result = await auth.register(username: 'ada', password: 'correct horse');

      expect(DatabaseHelper.activeOwnerId, result.account!.id);
    });

    test('register re-encrypts the content boxes under the master key once', () async {
      await auth.register(username: 'ada', password: 'correct horse');

      expect(auth.currentAccount!.contentKeyMigratedAt, isNotNull);
      Future<int> migrationBackupCount() async =>
          (await listAutoBackups()).where((f) => f.path.contains('key-migration')).length;
      expect(await migrationBackupCount(), 1);

      // A second sign-in doesn't migrate again - nothing left to back up for
      // it to do over.
      auth.logout();
      await auth.login(username: 'ada', password: 'correct horse');
      expect(await migrationBackupCount(), 1);
    });

    test('the first account to register claims pre-existing ownerless content', () async {
      // Simulates data written before accounts existed at all.
      DatabaseHelper.activeOwnerId = 'placeholder';
      final legacy = Module(id: 'legacy', title: 'Old module');
      await DatabaseHelper.addModule(legacy);
      legacy.ownerId = null;
      await legacy.save();
      DatabaseHelper.activeOwnerId = null;

      final result = await auth.register(username: 'ada', password: 'correct horse');

      expect(DatabaseHelper.getAllModules().map((m) => m.id), contains('legacy'));
      expect(
          DatabaseHelper.getAllModules().firstWhere((m) => m.id == 'legacy').ownerId,
          result.account!.id);
    });

    test('logout clears the active owner, a later login sets it again', () async {
      await auth.register(username: 'ada', password: 'correct horse');
      auth.logout();

      expect(DatabaseHelper.activeOwnerId, isNull);

      await auth.login(username: 'ada', password: 'correct horse');
      expect(DatabaseHelper.activeOwnerId, isNotNull);
    });

    test('deleteAccount removes that account\'s modules and notes, but not another\'s',
        () async {
      await auth.register(username: 'ada', password: 'correct horse');
      await DatabaseHelper.addModule(Module(id: 'ada-m1', title: 'Ada module'));
      auth.logout();

      await auth.register(username: 'grace', password: 'correct horse');
      await DatabaseHelper.addModule(Module(id: 'grace-m1', title: 'Grace module'));
      auth.logout();

      await auth.login(username: 'ada', password: 'correct horse');
      await auth.deleteAccount(password: 'correct horse');
      expect(DatabaseHelper.activeOwnerId, isNull);

      await auth.login(username: 'grace', password: 'correct horse');
      final graceModules = DatabaseHelper.getAllModules().map((m) => m.id);
      expect(graceModules, contains('grace-m1'));
      expect(graceModules, isNot(contains('ada-m1')));
    });
  });

  group('KeyWrap', () {
    final material =
        Uint8List.fromList(List.generate(KeyWrap.materialLengthBytes, (i) => i));

    test('round-trips a key', () {
      final key = KeyWrap.newMasterKey();

      expect(KeyWrap.unwrap(KeyWrap.wrap(key, material), material), key);
    });

    test('the wrap is not the key, and the key is fresh each time', () {
      final key = KeyWrap.newMasterKey();

      expect(KeyWrap.wrap(key, material).sublist(0, key.length), isNot(key));
      expect(KeyWrap.newMasterKey(), isNot(KeyWrap.newMasterKey()));
      expect(KeyWrap.newMasterKey(), hasLength(32));
    });

    test('wrong material, tampering and truncation all return null', () {
      final key = KeyWrap.newMasterKey();
      final blob = KeyWrap.wrap(key, material);
      final other = Uint8List.fromList(
          List.generate(KeyWrap.materialLengthBytes, (i) => i + 1));

      expect(KeyWrap.unwrap(blob, other), isNull);

      final tampered = Uint8List.fromList(blob)..[2] ^= 0x01;
      expect(KeyWrap.unwrap(tampered, material), isNull);

      expect(KeyWrap.unwrap(Uint8List.sublistView(blob, 0, 32), material), isNull);
    });

    test('material of the wrong length is rejected outright', () {
      expect(() => KeyWrap.wrap(KeyWrap.newMasterKey(), Uint8List(16)),
          throwsArgumentError);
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
