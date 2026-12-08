import 'package:flutter/material.dart';
import 'package:dev_log/components/svg_icon.dart';
import 'package:dev_log/database/database_helper.dart';
import 'package:dev_log/models/module.dart';
import 'package:dev_log/theme/app_theme.dart';
import 'package:dev_log/helpers/chat_import.dart';
import 'package:dev_log/helpers/folder_import.dart';

/// Confirms with the user, then deletes [module] via [DatabaseHelper.deleteModule]
/// - which correctly cascades to submodules *and* their notes.
///
/// Shared by every place a module can be deleted from (grid view, list
/// view, module details screen, ...) so there's exactly one confirmation
/// dialog and one deletion code path to keep in sync, rather than each
/// screen reimplementing (and risking drifting out of sync with) the
/// cascade logic.
///
/// Returns true if the module was actually deleted (user confirmed),
/// false if they cancelled - callers viewing the now-deleted module (e.g.
/// ModuleDetailsScreen showing the module itself) can use this to know
/// whether they need to navigate away.
Future<bool> confirmAndDeleteModule(BuildContext context, Module module) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: AppColors.sidebarBackground,
      title: Text("Delete module?", style: TextStyle(color: AppColors.textPrimary)),
      content: Text(
        "This deletes \"${module.title}\", along with every submodule and "
        "note inside it. A safety copy of your data is saved first - pick "
        "it up from Settings > Restore backup if you need it back.",
        style: TextStyle(color: AppColors.textSecondary),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text("Cancel"),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text("Delete", style: TextStyle(color: Colors.red)),
        ),
      ],
    ),
  );

  if (confirmed != true) return false;

  try {
    await DatabaseHelper.deleteModule(module.id);
    return true;
  } catch (e) {
    // deleteModule refuses to delete a non-empty module it couldn't back
    // up first, so the module is still there - say so rather than letting
    // the caller navigate away from something that still exists.
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Nothing was deleted: the safety copy could not be saved.")),
      );
    }
    return false;
  }
}

/// Bottom sheet offering the three ways to bring outside content in.
/// Pass [intoModule] when called from a module's own screen so imports
/// land there directly; omit it (e.g. from the sidebar) to fall back to
/// each importer's own "pick a module" step.
void showImportMenu(BuildContext context, {Module? intoModule}) {
  final target = intoModule == null ? null : ' to "${intoModule.title}"';
  showModalBottomSheet(
    context: context,
    backgroundColor: AppColors.sidebarBackground,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: SvgIcon('folder-open', color: AppColors.textSecondary),
            title: Text("Import folder", style: TextStyle(color: AppColors.textPrimary)),
            subtitle: Text(
              "Add every file in a folder as notes${target ?? ''}",
              style: TextStyle(color: AppColors.textDisabled),
            ),
            onTap: () {
              Navigator.pop(sheetContext);
              importCodeFolder(context, intoModule: intoModule);
            },
          ),
          ListTile(
            leading: SvgIcon('file-plus', color: AppColors.textSecondary),
            title: Text("Import files", style: TextStyle(color: AppColors.textPrimary)),
            subtitle: Text(
              "Pick one or more files to add${target ?? ''}",
              style: TextStyle(color: AppColors.textDisabled),
            ),
            onTap: () {
              Navigator.pop(sheetContext);
              importFiles(context, intoModule: intoModule);
            },
          ),
          ListTile(
            leading: SvgIcon('bot', color: AppColors.textSecondary),
            title: Text("Import AI chat", style: TextStyle(color: AppColors.textPrimary)),
            subtitle: Text(
              "Add an exported Gemini, Gemini Notebook, or Claude conversation${target ?? ''}",
              style: TextStyle(color: AppColors.textDisabled),
            ),
            onTap: () {
              Navigator.pop(sheetContext);
              importAiChat(context, intoModule: intoModule);
            },
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
      ),
    ),
  );
}
