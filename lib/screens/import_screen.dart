import 'package:flutter/material.dart';

import 'package:dev_log/components/svg_icon.dart';
import 'package:dev_log/helpers/chat_import.dart';
import 'package:dev_log/helpers/folder_import.dart';
import 'package:dev_log/theme/app_theme.dart';

/// Top-level "~/import" destination (step 24): a 3-step wizard shell -
/// Source, Compare, Confirm - around the import pipeline that already
/// exists (diff/preview/conflict choice, built for steps 7-9). This screen
/// only adds the entry point and the step framing; picking a source below
/// hands straight off to the same [importCodeFolder]/[importFiles]/
/// [importAiChat] pipeline the per-module "Import" button already uses -
/// their own dialogs carry the user through Compare (the conflict-preview
/// dialog) and Confirm (the progress dialog + result snackbar).
///
/// Kept separate from the per-module import button in [Sidebar] - that one
/// stays as the quick path into a module you're already looking at; this
/// one is the dedicated landing page the mockup's `~/import` destination
/// calls for, and always starts from "which module" rather than assuming
/// one.
class ImportScreen extends StatelessWidget {
  const ImportScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(48, 40, 48, 56),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('~/import', style: AppTextStyles.mono.copyWith(color: AppColors.accent)),
            const SizedBox(height: AppSpacing.sm),
            Text("Import", style: AppTextStyles.header),
            const SizedBox(height: AppSpacing.xs),
            Text(
              "Bring in files, a folder of notes, or an exported AI chat. "
              "You'll review what's new or conflicting before anything is written.",
              style: AppTextStyles.body,
            ),
            const SizedBox(height: AppSpacing.xl),
            const _StepIndicator(),
            const SizedBox(height: AppSpacing.xl),
            Text(
              "Source",
              style: AppTextStyles.mono.copyWith(letterSpacing: 1.2, fontSize: 11, color: AppColors.textDisabled),
            ),
            const SizedBox(height: AppSpacing.sm),
            _SourceTile(
              icon: 'folder-open',
              title: "Import a folder",
              subtitle: "Every text/code file in a folder, tagged by extension.",
              onTap: () => importCodeFolder(context),
            ),
            _SourceTile(
              icon: 'file-plus',
              title: "Import files",
              subtitle: "One or more individual files, into an existing or new module.",
              onTap: () => importFiles(context),
            ),
            _SourceTile(
              icon: 'bot',
              title: "Import an AI chat export",
              subtitle: "An exported chat transcript (HTML/PDF), split into notes.",
              onTap: () => importAiChat(context),
            ),
          ],
        ),
      ),
    );
  }
}

/// Purely decorative framing for the 3 stages a pick above walks through -
/// this screen is only "Source"; "Compare" and "Confirm" happen in the
/// pipeline's own dialogs once a source is picked.
class _StepIndicator extends StatelessWidget {
  const _StepIndicator();

  static const _steps = ["Source", "Compare", "Confirm"];

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < _steps.length; i++) ...[
          if (i > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              child: SvgIcon('chevron-right', size: 14, color: AppColors.textDisabled),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: i == 0 ? AppColors.accentMutedBg : AppColors.cardBackground,
              border: Border.all(color: i == 0 ? AppColors.accentMutedBg : AppColors.cardBorder),
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(
              "${i + 1}. ${_steps[i]}",
              style: AppTextStyles.mono.copyWith(
                fontSize: 12,
                color: i == 0 ? AppColors.accentMutedFg : AppColors.textDisabled,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _SourceTile extends StatelessWidget {
  final String icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SourceTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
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
          leading: SvgIcon(icon, color: AppColors.textSecondary),
          title: Text(title, style: TextStyle(color: AppColors.textPrimary)),
          subtitle: Text(
            subtitle,
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12, height: 1.35),
          ),
          trailing: SvgIcon('chevron-right', color: AppColors.textDisabled),
          onTap: onTap,
        ),
      ),
    );
  }
}
