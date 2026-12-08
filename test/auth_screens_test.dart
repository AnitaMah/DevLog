// Widget tests for the registration, login and lock screens.
//
// Same temp-Hive setup as auth_service_test.dart, and the same deliberately
// cheap KDF params - these drive the real AuthService rather than a fake, so
// production's 310k iterations would make the suite take minutes.
//
// Every auth call here is started inside [WidgetTester.runAsync], and none of
// these tests uses `pumpAndSettle`. [PasswordHasher] hashes on a real isolate
// (`compute`), and a call begun in a widget test's fake-async zone never
// completes however long you pump - it also blocks every later `runAsync` in
// the file. Taps that kick off an auth call therefore go through
// [tapAndAwaitAuth] / [tapAndSettleAuth], which tap inside `runAsync` where
// the real clock applies and pump the resulting frame afterwards.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:dev_log/core/auth_service.dart';
import 'package:dev_log/core/lockout_policy.dart';
import 'package:dev_log/database/database_helper.dart';
import 'package:dev_log/models/account_record.dart';
import 'package:dev_log/screens/auth/lock_screen.dart';
import 'package:dev_log/screens/auth/login_screen.dart';
import 'package:dev_log/screens/auth/register_screen.dart';

const _cheapParams = {
  'algorithm': 'pbkdf2-hmac-sha256',
  'iterations': 50,
  'hashLengthBytes': 32,
};

void main() {
  late Directory tempDir;
  late AuthService auth;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dev_log_auth_screens');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(5)) {
      Hive.registerAdapter(AccountRecordAdapter());
    }
    await Hive.openBox<AccountRecord>('accounts');

    // A long first delay keeps the "blocked" assertions off the wall clock:
    // the countdown is still ticking well after the test has looked at it.
    auth = AuthService(
      lockout: const LockoutPolicy(firstDelay: Duration(seconds: 30)),
    )..hashParams = _cheapParams;
  });

  tearDown(() async {
    await Hive.deleteFromDisk();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// A window tall enough for a whole auth card. The default 800x600 test
  /// surface puts the submit button below the fold, where a tap lands outside
  /// the viewport and hits nothing.
  void useTallSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  /// Taps something that starts an auth call and waits for [done], which has
  /// to be answerable without a rebuilt frame (session state, a callback flag,
  /// the stored record) - finders only see the tree as last pumped.
  Future<void> tapAndAwaitAuth(
    WidgetTester tester,
    Finder target,
    bool Function() done, {
    required String reason,
  }) async {
    await tester.runAsync(() async {
      await tester.tap(target);
      for (var i = 0; i < 200 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    });
    await tester.pump();
    if (!done()) fail('timed out waiting until $reason');
  }

  /// For refusals, which leave nothing to wait on: taps, gives the call room
  /// to come back, then pumps the frame carrying its message.
  Future<void> tapAndSettleAuth(WidgetTester tester, Finder target) async {
    await tester.runAsync(() async {
      await tester.tap(target);
      await Future<void>.delayed(const Duration(seconds: 3));
    });
    await tester.pump();
  }

  /// Replaces the screen under test, so a still-spinning button or a running
  /// countdown timer is disposed before the test ends.
  Future<void> teardownScreen(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox());

  /// The fields are labelled, not hinted, so they're addressed by position
  /// within the card.
  Future<void> fillField(WidgetTester tester, int index, String text) async {
    await tester.enterText(find.byType(TextField).at(index), text);
  }

  group('RegisterScreen', () {
    Future<void> pumpRegister(
      WidgetTester tester, {
      required VoidCallback onRegistered,
    }) async {
      useTallSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: RegisterScreen(authService: auth, onRegistered: onRegistered),
        ),
      );
    }

    testWidgets('refuses mismatched passwords without creating an account',
        (tester) async {
      await pumpRegister(tester, onRegistered: () {});

      await fillField(tester, 0, 'ada');
      await fillField(tester, 1, 'correct horse');
      await fillField(tester, 2, 'correct hirse');
      // No auth call to wait on - the two fields are compared before the
      // service is ever asked.
      await tester.tap(find.text('Create account'));
      await tester.pump();

      expect(find.text("The two passwords don't match."), findsOneWidget);
      expect(auth.isSignedIn, isFalse);
      expect(Hive.box<AccountRecord>('accounts').isEmpty, isTrue);
    });

    testWidgets('shows the recovery code and waits for acknowledgement',
        (tester) async {
      var registered = false;
      await pumpRegister(tester, onRegistered: () => registered = true);

      await fillField(tester, 0, 'ada');
      await fillField(tester, 1, 'correct horse');
      await fillField(tester, 2, 'correct horse');
      await tapAndAwaitAuth(
        tester,
        find.text('Create account'),
        () => auth.isSignedIn,
        reason: 'the account is created',
      );

      // The account exists and the session is open, but registration is not
      // finished: the code is on screen and unacknowledged.
      expect(auth.requiresRecoveryCodeConfirmation, isTrue);
      expect(find.text('Save your recovery code'), findsOneWidget);
      expect(registered, isFalse);

      await tapAndAwaitAuth(
        tester,
        find.text("I've saved it - continue"),
        () => registered,
        reason: 'registration completes',
      );

      expect(auth.currentAccount!.hasConfirmedRecoveryCode, isTrue);
      await teardownScreen(tester);
    });

    testWidgets('reports a taken username', (tester) async {
      await tester.runAsync(
        () => auth.register(username: 'ada', password: 'correct horse'),
      );
      auth.logout();

      await pumpRegister(tester, onRegistered: () {});
      await fillField(tester, 0, 'Ada');
      // Long enough for the step 34 policy, which this screen now applies
      // before the service is asked anything.
      await fillField(tester, 1, 'another one entirely');
      await fillField(tester, 2, 'another one entirely');
      await tapAndSettleAuth(tester, find.text('Create account'));

      expect(
        find.text('That username is already taken on this device.'),
        findsOneWidget,
      );
      expect(DatabaseHelper.accountCount, 1);
    });

    testWidgets('refuses a password the policy rejects, without hashing it',
        (tester) async {
      await pumpRegister(tester, onRegistered: () {});

      await fillField(tester, 0, 'ada');
      // 12 characters, so only the common-password rule is in play.
      await fillField(tester, 1, 'password1234');
      await fillField(tester, 2, 'password1234');
      // No auth call to wait on: the policy answers before the service is
      // asked, which is why this needs no runAsync.
      await tester.tap(find.text('Create account'));
      await tester.pump();

      expect(
        find.textContaining('one of the most commonly used passwords'),
        findsWidgets,
      );
      expect(DatabaseHelper.accountCount, 0);
      expect(auth.isSignedIn, isFalse);
    });

    testWidgets('the strength meter grades the password as it is typed',
        (tester) async {
      await pumpRegister(tester, onRegistered: () {});

      await fillField(tester, 1, 'short');
      await tester.pump();
      expect(find.text('Weak'), findsOneWidget);
      expect(find.textContaining('at least 12 characters'), findsOneWidget);

      await fillField(tester, 1, r'Vn7q!Zp2Kf#Lm9Tx$Rb4');
      await tester.pump();
      expect(find.text('Strong'), findsOneWidget);
      // Nothing left to complain about, so no hint under the meter.
      expect(find.textContaining('at least 12 characters'), findsNothing);

      // The username is part of the verdict, not just the password.
      await fillField(tester, 0, 'Vn7q');
      await tester.pump();
      expect(find.text('Weak'), findsOneWidget);
      expect(
        find.textContaining('Leave your username out'),
        findsOneWidget,
      );

      await teardownScreen(tester);
    });
  });

  group('LoginScreen', () {
    Future<void> pumpLogin(
      WidgetTester tester, {
      required VoidCallback onSignedIn,
    }) async {
      useTallSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(authService: auth, onSignedIn: onSignedIn),
        ),
      );
    }

    setUp(() async {
      await auth.register(username: 'ada', password: 'correct horse');
      await auth.confirmRecoveryCodeSaved();
      auth.logout();
    });

    testWidgets('signs in with the right password', (tester) async {
      var signedIn = false;
      await pumpLogin(tester, onSignedIn: () => signedIn = true);

      // Registered as 'ada', typed as 'Ada' - the lookup normalizes, so the
      // screen doesn't have to.
      await fillField(tester, 0, 'Ada');
      await fillField(tester, 1, 'correct horse');
      await tapAndAwaitAuth(
        tester,
        find.text('Sign in'),
        () => signedIn,
        reason: 'the session opens',
      );

      expect(auth.storageKey, isNotNull);
      await teardownScreen(tester);
    });

    testWidgets('says nothing about which half was wrong', (tester) async {
      await pumpLogin(tester, onSignedIn: () {});

      await fillField(tester, 0, 'nobody');
      await fillField(tester, 1, 'correct horse');
      await tapAndSettleAuth(tester, find.text('Sign in'));

      expect(find.text('Wrong username or password.'), findsOneWidget);
      expect(auth.isSignedIn, isFalse);
    });

    testWidgets('counts down and disables the form once throttled',
        (tester) async {
      await pumpLogin(tester, onSignedIn: () {});
      await fillField(tester, 0, 'ada');

      // Four failures: three are free, the fourth starts the backoff. Counted
      // off the record rather than off the banner, whose text doesn't change
      // between attempts.
      for (var attempt = 1; attempt <= 4; attempt++) {
        await fillField(tester, 1, 'wrong $attempt');
        await tapAndAwaitAuth(
          tester,
          find.text('Sign in'),
          () =>
              DatabaseHelper.getAccountByUsername('ada')!.failedAttempts ==
              attempt,
          reason: 'failure $attempt is recorded',
        );
      }

      // Seconds, not "30 seconds" - part of the first delay has already run
      // down by the time the banner renders.
      expect(
        find.textContaining(RegExp(r'Too many attempts\. Try again in \d+ second')),
        findsOneWidget,
      );
      final button = tester.widget<ElevatedButton>(
        find.ancestor(
          of: find.text('Sign in'),
          matching: find.byType(ElevatedButton),
        ),
      );
      expect(button.onPressed, isNull);
      expect(
        tester.widget<TextField>(find.byType(TextField).at(1)).enabled,
        isFalse,
      );

      await teardownScreen(tester);
    });

    testWidgets('resets the password with the recovery code', (tester) async {
      // A code the screen can actually use: re-issued here so the test holds
      // the plaintext, which registration only ever hands out once.
      final code = await tester.runAsync(() async {
        expect(
          (await auth.login(username: 'ada', password: 'correct horse')).ok,
          isTrue,
        );
        final reissued = await auth.resetRecoveryCode(
          password: 'correct horse',
        );
        await auth.confirmRecoveryCodeSaved();
        auth.logout();
        return reissued.recoveryCode!;
      });

      var signedIn = false;
      await pumpLogin(tester, onSignedIn: () => signedIn = true);
      await tester.tap(find.text('Forgot your password?'));
      await tester.pump();

      await fillField(tester, 0, 'ada');
      await fillField(tester, 1, code!);
      await fillField(tester, 2, 'a brand new one');
      await fillField(tester, 3, 'a brand new one');
      await tapAndAwaitAuth(
        tester,
        find.text('Reset password'),
        () => auth.isSignedIn,
        reason: 'the reset goes through',
      );

      // Signed in, and holding a replacement code that still needs saving.
      expect(find.text('Save your recovery code'), findsOneWidget);
      expect(signedIn, isFalse);

      await tapAndAwaitAuth(
        tester,
        find.text("I've saved it - continue"),
        () => signedIn,
        reason: 'the reset completes',
      );
      await teardownScreen(tester);

      // The new password is the live one, and the notes stayed readable: the
      // reset re-wrapped the key the boxes were already written under.
      await tester.runAsync(() async {
        final keyAfterReset = auth.storageKey;
        auth.logout();
        final again = await auth.login(
          username: 'ada',
          password: 'a brand new one',
        );
        expect(again.ok, isTrue);
        expect(auth.storageKey, keyAfterReset);
      });
    });

    testWidgets('rejects a malformed recovery code before any hashing',
        (tester) async {
      await pumpLogin(tester, onSignedIn: () {});
      await tester.tap(find.text('Forgot your password?'));
      await tester.pump();

      await fillField(tester, 0, 'ada');
      await fillField(tester, 1, 'nope');
      await fillField(tester, 2, 'a brand new one');
      await fillField(tester, 3, 'a brand new one');
      // Plain tap: the code's shape is checked before the KDF, so this one
      // never reaches the service at all.
      await tester.tap(find.text('Reset password'));
      await tester.pump();

      expect(
        find.textContaining("doesn't look like a recovery code"),
        findsOneWidget,
      );
    });
  });

  group('LockScreen', () {
    setUp(() async {
      await auth.register(username: 'ada', password: 'correct horse');
      await auth.confirmRecoveryCodeSaved();
      // The caller is expected to have closed the session before the lock
      // screen goes up - that is what makes it a lock and not a curtain.
      auth.logout();
    });

    Future<void> pumpLock(
      WidgetTester tester, {
      required VoidCallback onUnlocked,
      VoidCallback? onSignOut,
    }) async {
      useTallSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: LockScreen(
            authService: auth,
            username: 'ada',
            onUnlocked: onUnlocked,
            onSignOut: onSignOut ?? () {},
          ),
        ),
      );
    }

    testWidgets('unlocks with the password and restores the storage key',
        (tester) async {
      var unlocked = false;
      await pumpLock(tester, onUnlocked: () => unlocked = true);

      expect(find.text('ada'), findsOneWidget);
      expect(auth.storageKey, isNull);

      await fillField(tester, 0, 'correct horse');
      await tapAndAwaitAuth(
        tester,
        find.text('Unlock'),
        () => unlocked,
        reason: 'the session reopens',
      );

      expect(auth.storageKey, isNotNull);
      await teardownScreen(tester);
    });

    testWidgets('names the password, since the account is not in question',
        (tester) async {
      await pumpLock(tester, onUnlocked: () {});

      await fillField(tester, 0, 'wrong');
      await tapAndSettleAuth(tester, find.text('Unlock'));

      expect(find.text('Wrong password.'), findsOneWidget);
      expect(auth.storageKey, isNull);
    });

    testWidgets('offers signing out instead', (tester) async {
      var signedOut = false;
      await pumpLock(
        tester,
        onUnlocked: () {},
        onSignOut: () => signedOut = true,
      );

      await tester.tap(find.text('Sign out instead'));
      await tester.pump();

      expect(signedOut, isTrue);
    });
  });
}
