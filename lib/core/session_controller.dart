import 'dart:async';

import 'package:flutter/foundation.dart';

import '../database/account_repository.dart';
import '../database/repositories.dart';
import 'auth_service.dart';

/// Which auth screen the app is on, or that it is past them.
enum SessionStage {
  /// No account on this device yet - the first run.
  registering,

  /// An account exists and nobody is signed in.
  signingIn,

  /// A session is open and the app is usable.
  unlocked,

  /// A session was open and the key has been dropped: the app stays mounted
  /// underneath, covered by the lock screen, so unlocking lands back where
  /// the user was rather than on the dashboard.
  locked,
}

/// Owns which of those stages the app is in, and the idle clock behind the
/// auto-lock.
///
/// It sits above `MaterialApp` because locking has to beat the Navigator: the
/// note editor and the settings screens are pushed routes, and swapping
/// `MaterialApp.home` would leave them on screen on top of the lock. The
/// controller is read by the lock overlay (through `MaterialApp.builder`,
/// which wraps the Navigator) and by the gate below it, which is why both
/// need the same instance.
///
/// Locking always goes through [AuthService.logout], so the storage key leaves
/// memory - a lock that only covered the UI would leave the key sitting in a
/// running process, which is the one thing it is supposed to prevent.
class SessionController extends ChangeNotifier {
  SessionController({
    AuthService? authService,
    this.idleTimeout = defaultIdleTimeout,
    DateTime Function()? clock,
    AccountRepository? accounts,
  })  : auth = authService ?? AuthService(),
        _clock = clock ?? DateTime.now {
    final accountRepo = accounts ?? Repositories.accounts;
    _stage = auth.isSignedIn
        ? SessionStage.unlocked
        : (accountRepo.hasAnyAccount
            ? SessionStage.signingIn
            : SessionStage.registering);
    _username = auth.currentAccount?.username;
    _lastActivity = _clock();
    if (_stage == SessionStage.unlocked) _startIdleClock();
  }

  /// Long enough not to interrupt reading a long note, short enough that a
  /// walked-away-from laptop isn't open all afternoon.
  static const Duration defaultIdleTimeout = Duration(minutes: 10);

  final AuthService auth;

  /// How long without a pointer or key event before the session locks.
  final Duration idleTimeout;

  final DateTime Function() _clock;

  late SessionStage _stage;
  SessionStage get stage => _stage;

  /// The signed-in (or locked-out) account's username, remembered across a
  /// lock so the lock screen needs only a password. Null before the first
  /// sign-in.
  String? _username;
  String? get username => _username;

  late DateTime _lastActivity;
  Timer? _idleClock;

  /// When the session would lock if nothing else happens. Null unless a
  /// session is open.
  DateTime? get locksAt => _stage == SessionStage.unlocked
      ? _lastActivity.add(idleTimeout)
      : null;

  /// A session was opened - by registering, signing in, or a recovery-code
  /// reset.
  void signedIn() {
    _username = auth.currentAccount?.username ?? _username;
    _lastActivity = _clock();
    _stage = SessionStage.unlocked;
    _startIdleClock();
    notifyListeners();
  }

  /// Seals the session: the key goes, the app stays mounted under the lock.
  /// A no-op unless a session is open, so a second trigger (minimise while
  /// already locked) can't change anything.
  void lock() {
    if (_stage != SessionStage.unlocked) return;
    auth.logout();
    _stopIdleClock();
    _stage = SessionStage.locked;
    notifyListeners();
  }

  void unlocked() => signedIn();

  /// Leaves the account - from the lock screen's "Sign out instead", or from
  /// Settings. Unmounts the app behind it, unlike [lock].
  void signOut() {
    auth.logout();
    _stopIdleClock();
    _stage = SessionStage.signingIn;
    notifyListeners();
  }

  /// Switches the gate to the registration form. Only reachable on a device
  /// with no account; see the gate for why a second account isn't offered.
  void showRegistration() {
    _stage = SessionStage.registering;
    notifyListeners();
  }

  void showSignIn() {
    _stage = SessionStage.signingIn;
    notifyListeners();
  }

  /// Pushes the idle deadline out. Called for every pointer and key event
  /// while a session is open, so it does no work beyond a field write - the
  /// deadline is checked by [_startIdleClock]'s poll rather than by
  /// rescheduling a timer thousands of times during a drag.
  void noteActivity() {
    if (_stage != SessionStage.unlocked) return;
    _lastActivity = _clock();
  }

  void _startIdleClock() {
    _stopIdleClock();
    // A quarter of the timeout, so the lock lands within 25% of the deadline,
    // bounded either side: 15s of slop at most in production, and small enough
    // that a test can set a one-second timeout.
    final millis = (idleTimeout.inMilliseconds ~/ 4).clamp(50, 15000);
    _idleClock = Timer.periodic(
      Duration(milliseconds: millis),
      (_) => _lockIfIdle(),
    );
  }

  void _stopIdleClock() {
    _idleClock?.cancel();
    _idleClock = null;
  }

  void _lockIfIdle() {
    if (_stage != SessionStage.unlocked) return;
    if (_clock().difference(_lastActivity) < idleTimeout) return;
    lock();
  }

  @override
  void dispose() {
    _stopIdleClock();
    super.dispose();
  }
}
