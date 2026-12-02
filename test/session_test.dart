// Tests for routing the app through login (step 32) and for the auto-lock
// (step 33).
//
// The real AuthService drives these, with the same deliberately cheap KDF
// params as auth_screens_test.dart; registering therefore happens inside
// [WidgetTester.runAsync], since PasswordHasher hashes on a real isolate and a
// call begun in a widget test's fake-async zone never completes.
//
// The idle clock reads the time through SessionController's injected clock,
// not DateTime.now(): `tester.pump(duration)` moves fake async time, which
// fires the poll timer, but leaves the wall clock where it was.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:dev_log/core/auth_service.dart';
import 'package:dev_log/core/session_controller.dart';
import 'package:dev_log/database/database_helper.dart';
import 'package:dev_log/helpers/auto_backup.dart';
import 'package:dev_log/main.dart';
import 'package:dev_log/models/account_record.dart';
import 'package:dev_log/models/module.dart';
import 'package:dev_log/models/note.dart';
import 'package:dev_log/models/user_model.dart';
import 'package:dev_log/screens/auth/lock_screen.dart';

const _cheapParams = {
  'algorithm': 'pbkdf2-hmac-sha256',
  'iterations': 50,
  'hashLengthBytes': 32,
};

const _password = 'Vn7q!Zp2Kf#Lm9';

void main() {
  late Directory tempDir;
  late AuthService auth;

  /// The time the session controller sees, moved by hand so an idle timeout
  /// can be reached without waiting for it.
  late DateTime now;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dev_log_session');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ModuleAdapter());
    if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(UserModelAdapter());
    if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(NoteAdapter());
    if (!Hive.isAdapterRegistered(5)) {
      Hive.registerAdapter(AccountRecordAdapter());
    }
    await Hive.openBox<Module>('modules');
    await Hive.openBox<UserModel>('userBox');
    await Hive.openBox<Note>('notes');
    await Hive.openBox<AccountRecord>('accounts');

    // Registering now triggers the one-time content-key migration (step
    // 44), which backs up through writeAutoBackup - path_provider isn't
    // available here.
    autoBackupDir = () async => Directory('${tempDir.path}/auto_backups');

    auth = AuthService()..hashParams = _cheapParams;
    now = DateTime(2026, 12, 2, 9);
  });

  tearDown(() async {
    resetAutoBackupDir();
    DatabaseHelper.activeOwnerId = null;
    await Hive.deleteFromDisk();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  void useTallSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  /// Creates the device's account and leaves the session open. Done through
  /// the service rather than the screens - what is under test here is what
  /// the app does with an existing account, not the form.
  Future<void> createAccount(WidgetTester tester) async {
    await tester.runAsync(() async {
      final result = await auth.register(username: 'ada', password: _password);
      expect(result.ok, isTrue);
      await auth.confirmRecoveryCodeSaved();
    });
  }

  Future<SessionController> pumpApp(
    WidgetTester tester, {
    Duration idleTimeout = const Duration(minutes: 10),
  }) async {
    useTallSurface(tester);
    final controller = SessionController(
      authService: auth,
      idleTimeout: idleTimeout,
      clock: () => now,
    );
    await tester.pumpWidget(DevLogApp(session: controller));
    await tester.pump();
    return controller;
  }

  /// Unmounts the app and stops the idle clock - a periodic timer still
  /// running when the test ends fails it, and the clock belongs to the
  /// controller rather than to the tree.
  Future<void> teardownApp(
    WidgetTester tester,
    SessionController controller,
  ) async {
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  }

  group('the gate (step 32)', () {
    testWidgets('a fresh install opens on registration, not the dashboard',
        (tester) async {
      final controller = await pumpApp(tester);

      expect(controller.stage, SessionStage.registering);
      expect(find.text('Create your account'), findsOneWidget);
      expect(find.text('Your modules'), findsNothing);

      await teardownApp(tester, controller);
    });

    testWidgets('an existing account opens on login, with no way to the app',
        (tester) async {
      await createAccount(tester);
      auth.logout();

      final controller = await pumpApp(tester);

      expect(controller.stage, SessionStage.signingIn);
      expect(find.text('Welcome back'), findsOneWidget);
      expect(find.text('Your modules'), findsNothing);
      // No "Create an account" while the notes have no owner - a second
      // account would sign in to the first one's data.
      expect(find.text('Create an account'), findsNothing);

      await teardownApp(tester, controller);
    });

    testWidgets('an open session opens on the dashboard', (tester) async {
      await createAccount(tester);

      final controller = await pumpApp(tester);

      expect(controller.stage, SessionStage.unlocked);
      expect(find.text('Your modules'), findsOneWidget);
      expect(find.text('Create your account'), findsNothing);

      await teardownApp(tester, controller);
    });

    testWidgets('signing out returns to login and drops the key',
        (tester) async {
      await createAccount(tester);
      final controller = await pumpApp(tester);

      controller.signOut();
      await tester.pump();

      expect(auth.isSignedIn, isFalse);
      expect(auth.storageKey, isNull);
      expect(find.text('Your modules'), findsNothing);
      expect(find.text('Locked'), findsNothing);

      await teardownApp(tester, controller);
    });
  });

  group('the lock (step 33)', () {
    testWidgets('locking drops the storage key and covers the app',
        (tester) async {
      await createAccount(tester);
      final controller = await pumpApp(tester);
      expect(auth.storageKey, isNotNull);

      controller.lock();
      await tester.pump();

      expect(controller.stage, SessionStage.locked);
      expect(auth.storageKey, isNull);
      expect(find.text('Locked'), findsOneWidget);
      // The app stays mounted underneath, so unlocking lands back where the
      // user was - but it is covered.
      expect(find.text('Your modules'), findsOneWidget);
      expect(find.text('ada'), findsWidgets);

      await teardownApp(tester, controller);
    });

    testWidgets('an idle session locks itself once the timeout passes',
        (tester) async {
      await createAccount(tester);
      final controller = await pumpApp(
        tester,
        idleTimeout: const Duration(minutes: 5),
      );

      // Four minutes of nothing: not yet.
      now = now.add(const Duration(minutes: 4));
      await tester.pump(const Duration(minutes: 4));
      expect(controller.stage, SessionStage.unlocked);
      expect(find.text('Locked'), findsNothing);

      now = now.add(const Duration(minutes: 2));
      await tester.pump(const Duration(minutes: 2));
      expect(controller.stage, SessionStage.locked);
      expect(auth.storageKey, isNull);
      await tester.pump();
      expect(find.text('Locked'), findsOneWidget);

      await teardownApp(tester, controller);
    });

    testWidgets('a pointer anywhere in the window pushes the deadline out',
        (tester) async {
      await createAccount(tester);
      final controller = await pumpApp(
        tester,
        idleTimeout: const Duration(minutes: 5),
      );

      for (var minute = 0; minute < 12; minute++) {
        now = now.add(const Duration(minutes: 1));
        await tester.pump(const Duration(minutes: 1));
        // A click on the sidebar's own surface - the guard's listener sits
        // above the whole Navigator, so it sees it on the way past.
        await tester.tapAt(const Offset(40, 300));
        await tester.pump();
      }

      expect(controller.stage, SessionStage.unlocked,
          reason: 'a minute of idling every minute is not five idle minutes');

      await teardownApp(tester, controller);
    });

    testWidgets('minimising the window locks it immediately', (tester) async {
      await createAccount(tester);
      final controller = await pumpApp(tester);

      // What a desktop window reports on minimise. `inactive` first, since the
      // binding only accepts legal transitions.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();

      // The key is gone before the window is even back - which is the point:
      // what matters on minimise is that nothing is left in memory, not what
      // is painted on a window nobody can see.
      expect(controller.stage, SessionStage.locked);
      expect(auth.storageKey, isNull);

      // Restoring the window shows the lock, and does not quietly reopen the
      // session.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(controller.stage, SessionStage.locked);
      expect(find.text('Locked'), findsOneWidget);

      await teardownApp(tester, controller);
    });

    testWidgets('losing focus without minimising does not lock',
        (tester) async {
      await createAccount(tester);
      final controller = await pumpApp(tester);

      // Alt-tabbing away from the window: inactive, then back to resumed.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(controller.stage, SessionStage.unlocked);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(controller.stage, SessionStage.unlocked);
      expect(find.text('Locked'), findsNothing);

      await teardownApp(tester, controller);
    });

    testWidgets('unlocking restores the key and uncovers the app',
        (tester) async {
      await createAccount(tester);
      final controller = await pumpApp(tester);
      controller.lock();
      await tester.pump();

      // Addressed inside the lock screen: the app is still mounted under it,
      // so "the first TextField" is not necessarily the password field.
      await tester.enterText(
        find.descendant(
          of: find.byType(LockScreen),
          matching: find.byType(TextField),
        ),
        _password,
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('Unlock'));
        for (var i = 0; i < 200 && !auth.isSignedIn; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      });
      await tester.pump();

      expect(auth.isSignedIn, isTrue, reason: 'the unlock went through');
      expect(auth.storageKey, isNotNull);
      expect(controller.stage, SessionStage.unlocked);
      expect(find.text('Locked'), findsNothing);

      await teardownApp(tester, controller);
    });
  });
}
