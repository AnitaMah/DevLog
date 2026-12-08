import 'account_repository.dart';
import 'activity_repository.dart';
import 'backup_repository.dart';
import 'hive_boxes.dart';
import 'module_repository.dart';
import 'note_repository.dart';
import 'owner_context.dart';
import 'preferences_repository.dart';

/// Composes and holds the app's repository instances. There's no DI
/// container anywhere in this app, so this is the one place a caller with
/// no constructor to inject into (a top-level-function helper, a widget
/// with no existing injection point) can reach a repository - everything
/// that *can* take a constructor param (`AuthService`, `SessionController`)
/// should prefer that instead and default to these statics only as a
/// fallback, the same pattern they already use for `clock`/`lockout`.
///
/// Every field below is constructed eagerly (not behind [init]) - building
/// a repository doesn't touch any Hive box, only using one does, so tests
/// that open their own boxes by hand and never call [init] (plain
/// `flutter test` can't reach `Hive.initFlutter`/`path_provider`) still get
/// working repositories, same as `DatabaseHelper`'s static methods worked
/// with no setup beyond opening the boxes themselves.
class Repositories {
  Repositories._();

  static final HiveBoxes boxes = HiveBoxes();
  static final OwnerContext ownerContext = OwnerContext();

  static final NoteRepository notes = NoteRepository(boxes, ownerContext);
  static final ModuleRepository modules = ModuleRepository(boxes, ownerContext, notes);
  static final AccountRepository accounts = AccountRepository(boxes);
  static final PreferencesRepository preferences = PreferencesRepository(boxes);
  static final ActivityRepository activity = ActivityRepository(boxes, ownerContext);
  static final BackupRepository backup = BackupRepository(boxes, modules, notes, preferences);

  /// Opens every Hive box (registering adapters, loading/creating the
  /// encryption cipher), replays any import interrupted mid-swap, and
  /// restores the saved theme preference. Call once at startup, before
  /// anything reads `Repositories.xxx` - every repository above is already
  /// constructed by then, this just gives them boxes to actually read.
  static Future<void> init() async {
    await boxes.open();
    await backup.finishInterruptedImport();
    preferences.applySavedTheme();
  }
}
