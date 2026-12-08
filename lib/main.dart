import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:dev_log/core/crash_reporter.dart';
import 'package:dev_log/core/session_controller.dart';
import 'package:dev_log/database/database_helper.dart';
import 'package:dev_log/screens/auth/auth_gate.dart';
import 'package:dev_log/screens/auth/session_guard.dart';
import 'package:dev_log/theme/app_theme.dart';

void main() {
  runGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await DatabaseHelper.init();
    runApp(const DevLogApp());
  });
}

class DevLogApp extends StatefulWidget {
  const DevLogApp({super.key, this.session});

  /// The session this app runs under. Built here when omitted; a test that
  /// wants a particular stage, a short idle timeout or a cheap KDF passes its
  /// own.
  final SessionController? session;

  @override
  State<DevLogApp> createState() => _DevLogAppState();
}

class _DevLogAppState extends State<DevLogApp> {
  /// Lives above [MaterialApp] because the lock has to cover the Navigator -
  /// see [SessionGuard]. Both the gate (`home`) and the guard (`builder`) read
  /// this same instance.
  late final SessionController _session =
      widget.session ?? SessionController();

  @override
  void dispose() {
    // Only ours to close. A session handed in belongs to whoever made it.
    if (widget.session == null) _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilds the whole tree whenever AppColors.toggle()/setDark() is
    // called, so every widget re-reads the (non-const) AppColors getters.
    return ValueListenableBuilder<bool>(
      valueListenable: AppColors.modeNotifier,
      builder: (context, isDark, _) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'DevLog',
          // The Terminal Dark / Spatial mockup has no visible scrollbar
          // track/thumb anywhere - hide Flutter's default one everywhere
          // rather than per-screen. Scrolling itself (wheel/trackpad/drag)
          // is unaffected.
          scrollBehavior: const _NoScrollbarBehavior(),
          theme: ThemeData(
            brightness: isDark ? Brightness.dark : Brightness.light,
            scaffoldBackgroundColor: AppColors.background,
            // Every `TextStyle(...)` across the app that doesn't set its own
            // fontFamily (most dialogs/buttons/labels - only AppTextStyles.*
            // calls GoogleFonts.inter() directly) falls back to whatever
            // this theme's default font is. Without this, those fell back
            // to Flutter's stock font instead of Inter, reading as a
            // mismatched font next to anything using AppTextStyles.
            //
            // Deliberately not GoogleFonts.interTextTheme(...) - in
            // google_fonts 9.0.0 that helper's TextTheme param type comes
            // from the `material_ui` package it depends on, not Flutter's
            // own package:flutter TextTheme, so it can't actually be passed
            // to ThemeData.textTheme. GoogleFonts.inter() itself returns a
            // plain (Flutter) TextStyle, so pulling just the font name out
            // of it and setting it as the theme-wide default sidesteps that.
            fontFamily: GoogleFonts.inter().fontFamily,
            appBarTheme: AppBarTheme(
              backgroundColor: AppColors.sidebarBackground,
              titleTextStyle: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 20,
              ),
            ),
          ),
          // Wraps the Navigator, so the lock screen covers pushed routes and
          // the activity watchers see the whole window.
          builder: (context, child) => SessionGuard(
            controller: _session,
            child: child ?? const SizedBox.shrink(),
          ),
          home: AuthGate(controller: _session),
        );
      },
    );
  }
}

class _NoScrollbarBehavior extends MaterialScrollBehavior {
  const _NoScrollbarBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}
