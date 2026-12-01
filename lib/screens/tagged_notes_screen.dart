import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:dev_log/models/note.dart';
import 'package:dev_log/database/database_helper.dart';
import 'package:dev_log/components/app_icon_button.dart';
import 'package:dev_log/components/note_tile.dart';
import 'package:dev_log/components/svg_icon.dart';
import 'package:dev_log/layout/spatial_shell.dart';
import 'package:dev_log/theme/app_theme.dart';

/// Lists every note carrying a given tag. Reached by tapping a chip in
/// [PopularTagsPanel].
class TaggedNotesScreen extends StatefulWidget {
  final String tag;

  const TaggedNotesScreen({super.key, required this.tag});

  @override
  State<TaggedNotesScreen> createState() => _TaggedNotesScreenState();
}

class _TaggedNotesScreenState extends State<TaggedNotesScreen> {
  final TextEditingController _jumpController = TextEditingController();

  @override
  void dispose() {
    _jumpController.dispose();
    super.dispose();
  }

  void _jumpToTag(String tag) {
    final target = tag.trim();
    if (target.isEmpty || target == widget.tag) return;
    _jumpController.clear();
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => TaggedNotesScreen(tag: target)),
    );
  }

  /// Existing tags (across every note) starting with whatever's currently
  /// typed into the jump box, excluding the tag already being viewed - so
  /// typing "flu" offers "flutter" instead of letting it drift into a
  /// near-duplicate like "Flutter" or "flutr".
  List<String> _tagSuggestions(String input) {
    final query = input.trim().toLowerCase();
    if (query.isEmpty) return const [];
    return DatabaseHelper.getAllTagsWithCounts()
        .map((entry) => entry.key)
        .where((tag) => tag != query && tag.toLowerCase().startsWith(query) && tag != widget.tag)
        .take(5)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    // Pushed via Navigator.push as its own full-screen route, so it sits
    // outside DashboardScreen's SpatialShell - wrap here too, same as
    // NoteEditorScreen, otherwise it drops the floating-window chrome/room
    // background the rest of the app has.
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SpatialShell(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.xl,
              AppSpacing.lg,
              AppSpacing.xl,
              AppSpacing.xl,
            ),
            child: ValueListenableBuilder<Box<Note>>(
              valueListenable: Hive.box<Note>('notes').listenable(),
              builder: (context, box, _) {
                final notes = DatabaseHelper.getNotesByTag(widget.tag)
                  ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildBreadcrumb(),
                    const SizedBox(height: AppSpacing.md),
                    _buildJumpToTag(),
                    const SizedBox(height: AppSpacing.md),
                    Expanded(
                      child: notes.isEmpty
                          ? Center(
                              child: Text(
                                "No notes tagged '${widget.tag}' anymore.",
                                style: TextStyle(color: AppColors.textDisabled),
                              ),
                            )
                          : ListView(
                              children: notes.map((note) => NoteTile(note: note)).toList(),
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBreadcrumb() {
    return Row(
      children: [
        AppIconButton(icon: 'arrow-left', onPressed: () => Navigator.pop(context)),
        const SizedBox(width: AppSpacing.sm),
        Text('~/tags', style: AppTextStyles.mono.copyWith(color: AppColors.accent)),
        Text(' / ', style: AppTextStyles.mono),
        Expanded(
          child: Text('#${widget.tag}', style: AppTextStyles.mono, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }

  Widget _buildJumpToTag() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GlassPanel(
          borderRadius: BorderRadius.circular(AppRadius.input),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            height: 44,
            child: Row(
              children: [
                SvgIcon('tag', size: 16, color: AppColors.textDisabled),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: TextField(
                    controller: _jumpController,
                    style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: "Jump to tag…",
                      hintStyle: TextStyle(color: AppColors.textDisabled, fontSize: 13),
                      isDense: true,
                      border: InputBorder.none,
                    ),
                    onSubmitted: _jumpToTag,
                  ),
                ),
              ],
            ),
          ),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _jumpController,
          builder: (context, value, _) {
            final suggestions = _tagSuggestions(value.text);
            if (suggestions.isEmpty) return const SizedBox.shrink();

            return Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final suggestion in suggestions)
                    ActionChip(
                      label: Text(suggestion,
                          style: TextStyle(color: AppColors.tagColorFor(suggestion), fontSize: 12)),
                      backgroundColor: AppColors.tagColorFor(suggestion).withValues(alpha: 0.15),
                      side: BorderSide(color: AppColors.tagColorFor(suggestion).withValues(alpha: 0.4)),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onPressed: () => _jumpToTag(suggestion),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}
