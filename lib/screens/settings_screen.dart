import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:dev_log/database/database_helper.dart';
import 'package:dev_log/theme/app_theme.dart';
import 'package:dev_log/components/edit_profile_screen.dart';
import 'package:dev_log/components/svg_icon.dart';
import 'package:dev_log/helpers/demo_content.dart';
import 'package:dev_log/helpers/folder_import.dart';
import 'package:dev_log/screens/auth/auth_gate.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _exportData() async {
    final json = DatabaseHelper.exportDataAsJson();
    final defaultName =
        'devlog-export-${DateTime.now().toIso8601String().split('T').first}.json';

    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Export DevLog data',
        fileName: defaultName,
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (path == null) return; // user cancelled

      await File(path).writeAsString(json);
      _showMessage('Exported to $path');
    } catch (e) {
      _showMessage('Export failed: $e');
    }
  }

  Future<void> _importData() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Import DevLog data',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    final path = result?.files.single.path;
    if (path == null) return; // user cancelled

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.sidebarBackground,
        title: Text("Import data?", style: TextStyle(color: AppColors.textPrimary)),
        content: Text(
          "This replaces every module and note currently in the app with "
          "the contents of the selected file. A safety copy of your current "
          "data is saved first - pick it up from Restore backup if you need "
          "it back.",
          style: TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("Replace data", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      final contents = await File(path).readAsString();
      await DatabaseHelper.importDataFromJson(contents);
      _showMessage('Import complete.');
    } catch (e) {
      // The validator names the field it choked on, which is far more use
      // than "not a valid file" when someone is trying to fix an export by
      // hand. Nothing was replaced - the check runs before any write.
      _showMessage('Import failed, your data is unchanged. ${_reasonFor(e)}');
    }
  }

  /// A one-line reason for a failed import or restore. Validation failures
  /// carry a useful message; anything else (an unreadable file, a full
  /// disk) doesn't, so it stays generic.
  String _reasonFor(Object error) => error is FormatException
      ? 'Not a valid DevLog file: ${error.message}'
      : 'Could not read the file.';

  Future<void> _createBackup() async {
    final json = DatabaseHelper.exportBackupAsJson();
    final defaultName =
        'devlog-backup-${DateTime.now().toIso8601String().split('T').first}.json';

    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Save DevLog backup',
        fileName: defaultName,
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (path == null) return; // user cancelled

      await File(path).writeAsString(json);
      _showMessage('Backup saved to $path');
    } catch (e) {
      _showMessage('Backup failed: $e');
    }
  }

  Future<void> _restoreBackup() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Select a DevLog backup',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    final path = result?.files.single.path;
    if (path == null) return; // user cancelled
    if (!mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.sidebarBackground,
        title: Text("Restore backup?", style: TextStyle(color: AppColors.textPrimary)),
        content: Text(
          "This replaces every module, note, and your profile/theme with "
          "the contents of the selected backup. This can't be undone.",
          style: TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("Restore", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      final contents = await File(path).readAsString();
      await DatabaseHelper.restoreBackupFromJson(contents);
      if (mounted) setState(() {}); // picks up a restored dark-mode preference
      _showMessage('Restore complete.');
    } catch (e) {
      _showMessage('Restore failed, your data is unchanged. ${_reasonFor(e)}');
    }
  }

  Future<void> _loadDemoContent() async {
    final before = DatabaseHelper.getRootModules().length;
    await seedDemoContent();
    final added = DatabaseHelper.getRootModules().length > before;
    _showMessage(added ? 'Demo content loaded.' : 'Demo content already loaded.');
  }

  Future<void> _confirmClearAllData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.sidebarBackground,
        title: Text("Clear all data?", style: TextStyle(color: AppColors.textPrimary)),
        content: Text(
          "This deletes every module and note. Your profile and theme "
          "preference are kept. A safety copy is saved first - pick it up "
          "from Restore backup if you need it back.",
          style: TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("Delete everything", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await DatabaseHelper.clearAllData();
      _showMessage("All modules and notes deleted.");
    } catch (e) {
      // clearAllData refuses to delete anything it couldn't back up first.
      _showMessage("Nothing was deleted: the safety copy could not be saved.");
    }
  }

  /// "Lock now" and "Sign out", plus whose session it is.
  ///
  /// This is the only way out of a signed-in session from inside the app -
  /// without it, [SessionController.signOut] would only be reachable from the
  /// lock screen.
  List<Widget>? _sessionTiles() {
    final session = SessionScope.maybeOf(context);
    if (session == null) return null;
    final username = session.username;

    return [
      _SettingsTile(
        icon: 'lock',
        title: "Lock now",
        subtitle: username == null
            ? null
            : "Signed in as $username. Locking drops the key until you type "
                "your password again.",
        trailing: SvgIcon('chevron-right', color: AppColors.textDisabled),
        onTap: session.lock,
      ),
      _SettingsTile(
        icon: 'log-out',
        title: "Sign out",
        onTap: session.signOut,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.cardBackground,
        title: const Text("Settings"),
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          _SectionHeader("Appearance"),
          _SettingsTile(
            icon: AppColors.isDark ? 'moon' : 'sun',
            title: "Dark mode",
            trailing: Switch(
              value: AppColors.isDark,
              activeColor: AppColors.accent,
              onChanged: (value) {
                setState(() {
                  AppColors.setDark(value);
                  DatabaseHelper.saveThemePreference(value);
                });
              },
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          _SectionHeader("Account"),
          _SettingsTile(
            icon: 'user-round',
            title: "Edit profile",
            trailing: SvgIcon('chevron-right', color: AppColors.textDisabled),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const EditProfileScreen()),
            ),
          ),
          // Null when a screen was mounted without the session around it (a
          // test, a tool) - there is nothing to lock in that case.
          ...?_sessionTiles(),
          const SizedBox(height: AppSpacing.xl),
          _SectionHeader("Data"),
          _SettingsTile(
            icon: 'folder-open',
            title: "Import code folder",
            trailing: SvgIcon('chevron-right', color: AppColors.textDisabled),
            onTap: () => importCodeFolder(context),
          ),
          _SettingsTile(
            icon: 'file-plus',
            title: "Import files",
            trailing: SvgIcon('chevron-right', color: AppColors.textDisabled),
            onTap: () => importFiles(context),
          ),
          _SettingsTile(
            icon: 'upload-cloud',
            title: "Export data",
            trailing: SvgIcon('chevron-right', color: AppColors.textDisabled),
            onTap: _exportData,
          ),
          _SettingsTile(
            icon: 'download',
            title: "Import data",
            trailing: SvgIcon('chevron-right', color: AppColors.textDisabled),
            onTap: _importData,
          ),
          _SettingsTile(
            icon: 'cloud-upload',
            title: "Backup",
            trailing: SvgIcon('chevron-right', color: AppColors.textDisabled),
            onTap: _createBackup,
          ),
          _SettingsTile(
            icon: 'history',
            title: "Restore",
            trailing: SvgIcon('chevron-right', color: AppColors.textDisabled),
            onTap: _restoreBackup,
          ),
          _SettingsTile(
            icon: 'trash',
            title: "Clear all data",
            titleColor: Colors.red,
            onTap: _confirmClearAllData,
          ),
          const SizedBox(height: AppSpacing.xl),
          _SectionHeader("Developer"),
          _SettingsTile(
            icon: 'file-plus',
            title: "Load demo content",
            subtitle: "Adds the Terminal Dark + Spatial mockup's sample modules, "
                "notes, tags, and projects, for testing the redesign against it.",
            trailing: SvgIcon('chevron-right', color: AppColors.textDisabled),
            onTap: _loadDemoContent,
          ),
          const SizedBox(height: AppSpacing.xl),
          _SectionHeader("About"),
          _SettingsTile(icon: 'info', title: "DevLog — version 1.1.0"),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String text;
  const _SectionHeader(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Text(text.toUpperCase(),
          style: TextStyle(
              color: AppColors.textDisabled, fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final String icon;
  final String title;
  final String? subtitle;
  final Color? titleColor;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _SettingsTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.titleColor,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      // Material (not a decorated Container) so the ListTile's ink splash
      // has a Material ancestor to paint on without an opaque box in the way.
      child: Material(
        color: AppColors.cardBackground,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: BorderSide(color: AppColors.cardBorder),
        ),
        child: ListTile(
          leading: SvgIcon(icon, color: titleColor ?? AppColors.textSecondary),
          title: Text(title, style: TextStyle(color: titleColor ?? AppColors.textPrimary)),
          subtitle: subtitle == null
              ? null
              : Text(
                  subtitle!,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
          trailing: trailing,
          onTap: onTap,
        ),
      ),
    );
  }
}
