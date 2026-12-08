import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:dev_log/core/session_controller.dart';

import 'auth_gate.dart';
import 'lock_screen.dart';

/// Wraps the whole app - Navigator included - with the two things that lock a
/// session, and with the lock screen itself.
///
/// Installed through `MaterialApp.builder` rather than around a screen, for
/// two reasons:
///
/// * the lock has to cover pushed routes. The note editor, Settings and every
///   dialog live above `MaterialApp.home` in the Navigator, so a lock swapped
///   in as `home` would sit *under* whatever was open.
/// * activity has to be seen app-wide. A [Listener] here sees pointer events
///   anywhere in the window, and the keyboard is read straight off
///   [HardwareKeyboard] for the same reason.
///
/// Neither watcher consumes what it sees: the pointer listener is translucent
/// and the key handler returns false, so typing a note still types.
class SessionGuard extends StatefulWidget {
  const SessionGuard({
    super.key,
    required this.controller,
    required this.child,
  });

  final SessionController controller;

  /// The Navigator, as handed to `MaterialApp.builder`.
  final Widget child;

  @override
  State<SessionGuard> createState() => _SessionGuardState();
}

class _SessionGuardState extends State<SessionGuard> {
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycleState);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _lifecycle?.dispose();
    super.dispose();
  }

  /// Always false: this is a tap on the shoulder, not a shortcut.
  bool _onKey(KeyEvent event) {
    widget.controller.noteActivity();
    return false;
  }

  void _onLifecycleState(AppLifecycleState state) {
    switch (state) {
      // `hidden` is what a desktop window reports when it is minimised, and
      // `paused` what a mobile app reports when it goes to the background.
      // Both mean the window is no longer in front of the person who unlocked
      // it, so the key should not still be in memory.
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        widget.controller.lock();
      // Not `inactive`: on desktop that fires whenever the window loses
      // focus, so locking on it would lock every time the user alt-tabbed to
      // read something.
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
      case AppLifecycleState.resumed:
        widget.controller.noteActivity();
    }
  }

  @override
  Widget build(BuildContext context) {
    return SessionScope(
      controller: widget.controller,
      child: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          final locked = widget.controller.stage == SessionStage.locked;
          return Stack(
            children: [
              Listener(
                // Translucent so the events reach the app as well; hover and
                // signal (wheel) events count as activity too, since reading
                // a long note with the trackpad is not being idle.
                behavior: HitTestBehavior.translucent,
                onPointerDown: _activity,
                onPointerMove: _activity,
                onPointerHover: _activity,
                onPointerSignal: _activity,
                child: widget.child,
              ),
              if (locked)
                // Covers the app completely (the lock screen's own Scaffold is
                // opaque) and takes every pointer event, so nothing behind it
                // can be clicked while the key is gone.
                Positioned.fill(
                  // Its own Overlay: the app's one belongs to the Navigator
                  // below us, and a text field with no Overlay above it
                  // throws as soon as it takes focus (it has nowhere to put
                  // the selection handles). One entry, which is the screen.
                  child: Overlay(
                    initialEntries: [
                      OverlayEntry(
                        builder: (context) => LockScreen(
                          authService: widget.controller.auth,
                          username: widget.controller.username ?? '',
                          onUnlocked: widget.controller.unlocked,
                          onSignOut: widget.controller.signOut,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  void _activity(PointerEvent _) => widget.controller.noteActivity();
}
