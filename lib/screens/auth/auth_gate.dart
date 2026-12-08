import 'package:flutter/material.dart';

import 'package:dev_log/core/session_controller.dart';
import 'package:dev_log/screens/dashboard_screen.dart';

import 'login_screen.dart';
import 'register_screen.dart';

/// The app's first screen: registration on a fresh install, otherwise the
/// login screen, and the dashboard only once a session is open.
///
/// It replaces `DashboardScreen` as `MaterialApp.home`. The lock is not here -
/// it is painted over the whole Navigator by [SessionGuard], since the editor
/// and settings are pushed routes that a swap of `home` would leave on top of
/// a lock screen. While the session is locked this gate keeps the dashboard
/// mounted underneath, so unlocking returns to the screen the user was on.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key, required this.controller});

  final SessionController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        switch (controller.stage) {
          case SessionStage.registering:
            return RegisterScreen(
              authService: controller.auth,
              onRegistered: controller.signedIn,
              // Nothing to go back to on a first run; once an account exists
              // the gate never shows this screen again (see below).
              onSignInInstead:
                  controller.username == null ? null : controller.showSignIn,
            );
          case SessionStage.signingIn:
            return LoginScreen(
              authService: controller.auth,
              onSignedIn: controller.signedIn,
              // Deliberately no "create an account": modules and notes have
              // no owner yet (Coder 5's steps 42-44), so a second account on
              // this device would sign in to the first account's notes. The
              // offer comes back with the owner filtering.
              onRegister: null,
            );
          case SessionStage.unlocked:
          case SessionStage.locked:
            return const DashboardScreen();
        }
      },
    );
  }
}

/// Makes the [SessionController] reachable from anywhere under `MaterialApp`,
/// so Settings can offer "Lock now" and "Sign out" without the gate having to
/// thread callbacks through every screen.
class SessionScope extends InheritedNotifier<SessionController> {
  const SessionScope({
    super.key,
    required SessionController controller,
    required super.child,
  }) : super(notifier: controller);

  /// The controller, or null in a test or tool that mounted a screen on its
  /// own. Callers are expected to handle null by hiding whatever they were
  /// going to offer, rather than asserting - most screens work perfectly well
  /// without a session around them.
  static SessionController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SessionScope>()?.notifier;
}
