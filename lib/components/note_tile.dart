import 'package:flutter/material.dart';
import 'package:dev_log/components/svg_icon.dart';
import 'package:dev_log/models/note.dart';
import 'package:dev_log/theme/app_theme.dart';
import 'package:dev_log/screens/note_editor_screen.dart';

/// A single row representing a [Note] inside a module's note list.
class NoteTile extends StatelessWidget {
  final Note note;

  const NoteTile({super.key, required this.note});

  String _preview(String content) {
    final singleLine = content.replaceAll('\n', ' ').trim();
    return singleLine.isEmpty ? "No content yet" : singleLine;
  }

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
          leading: SvgIcon('notebook', color: AppColors.accent, size: 20),
          title: Text(note.title, style: AppTextStyles.cardTitle),
          subtitle: Text(
            _preview(note.content),
            style: AppTextStyles.cardSubtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: SvgIcon('chevron-right', color: AppColors.textDisabled, size: 18),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => NoteEditorScreen(note: note)),
          ),
        ),
      ),
    );
  }
}
