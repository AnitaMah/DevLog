import 'dart:async';

import 'package:flutter/foundation.dart';

import '../helpers/crash_log.dart';

/// Catches everything that would otherwise take the process down silently.
///
/// Before this, a crash thrown before [runApp] - during plugin
/// registration, [WidgetsFlutterBinding.ensureInitialized], or
/// `DatabaseHelper.init()` - exited the process with code 0, same as a
/// clean shutdown: nothing in the OS crash log, nothing in ours, just a
/// window that never opened.
///
/// [body] must call `runApp` itself (after whatever setup it needs) so that
/// everything - setup included - runs inside the same zone as the error
/// handler below.
void runGuarded(FutureOr<void> Function() body) {
  FlutterError.onError = (FlutterErrorDetails details) {
    // Keeps the usual red error screen / console dump in debug builds;
    // this handler only adds the local log on top.
    FlutterError.presentError(details);
    logCrash(details.exception, details.stack ?? StackTrace.current, library: details.library);
  };

  runZonedGuarded(
    body,
    (error, stack) => logCrash(error, stack, library: 'runZonedGuarded'),
  );
}
