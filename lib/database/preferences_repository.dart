import '../core/result.dart';
import '../models/user_model.dart';
import '../theme/app_theme.dart';
import 'hive_boxes.dart';

/// The single user profile row (name/email/avatar/theme preference) -
/// there's only ever one, so most methods act on "the" profile rather than
/// taking an id.
class PreferencesRepository {
  PreferencesRepository(this._boxes);

  final HiveBoxes _boxes;

  UserModel? getProfile() => _boxes.users.isNotEmpty ? _boxes.users.getAt(0) : null;

  Result<void> saveThemePreference(bool isDark) {
    if (_boxes.users.isEmpty) {
      _boxes.users.add(UserModel(name: "User", email: "", isDarkMode: isDark));
    } else {
      final user = _boxes.users.getAt(0)!;
      user.isDarkMode = isDark;
      user.save();
    }
    return const Ok(null);
  }

  /// Restores the saved light/dark preference onto [AppColors] - called
  /// once at startup, after the boxes are open.
  void applySavedTheme() {
    if (_boxes.users.isNotEmpty) {
      AppColors.setDark(_boxes.users.getAt(0)!.isDarkMode);
    }
  }

  /// Applies a backup's user block, or leaves the profile alone when the
  /// backup carried none (a plain export, or a backup from before any
  /// profile existed).
  void applyRestoredUser({
    String? name,
    String? email,
    String? avatarPath,
    required bool isDarkMode,
  }) {
    if (_boxes.users.isEmpty) {
      _boxes.users.add(UserModel(
        name: name ?? 'User',
        email: email ?? '',
        avatarPath: avatarPath ?? 'assets/images/default_avatar.png',
        isDarkMode: isDarkMode,
      ));
    } else {
      final user = _boxes.users.getAt(0)!;
      user.name = name ?? user.name;
      user.email = email ?? user.email;
      user.avatarPath = avatarPath ?? user.avatarPath;
      user.isDarkMode = isDarkMode;
      user.save();
    }
    AppColors.setDark(isDarkMode);
  }
}
