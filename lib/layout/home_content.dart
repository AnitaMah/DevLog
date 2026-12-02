import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:dev_log/components/main_top_bar.dart' show createNoteFlow;
import 'package:dev_log/components/module_input_dialog.dart';
import 'package:dev_log/components/svg_icon.dart';
import 'package:dev_log/database/database_helper.dart';
import 'package:dev_log/helpers/icon_helper.dart';
import 'package:dev_log/helpers/quick_capture.dart';
import 'package:dev_log/models/activity_item.dart';
import 'package:dev_log/models/module.dart';
import 'package:dev_log/models/note.dart';
import 'package:dev_log/models/user_model.dart';
import 'package:dev_log/screens/module_details_screen.dart';
import 'package:dev_log/screens/note_editor_screen.dart';
import 'package:dev_log/screens/notes_screen.dart';
import 'package:dev_log/screens/tagged_notes_screen.dart';
import 'package:dev_log/theme/app_theme.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Home tab content, matching the "Terminal Dark" design reference:
/// terminal-prompt date line, greeting, quick capture, a module grid,
/// recent notes, and popular tags.
class HomeContent extends StatefulWidget {
  const HomeContent({super.key});

  @override
  State<HomeContent> createState() => _HomeContentState();
}

class _HomeContentState extends State<HomeContent> {
  final TextEditingController _captureController = TextEditingController();

  @override
  void dispose() {
    _captureController.dispose();
    super.dispose();
  }

  Future<void> _submitCapture(String text) async {
    await captureQuickNote(text);
    _captureController.clear();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final dateLabel =
        '${_weekdays[now.weekday - 1]} ${now.day} ${_months[now.month - 1]}';

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(48, 40, 48, 56),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '~/home · $dateLabel',
                        style: AppTextStyles.mono.copyWith(
                          color: AppColors.accent,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      ValueListenableBuilder(
                        valueListenable:
                            Hive.box<UserModel>('userBox').listenable(),
                        builder: (context, Box<UserModel> box, _) {
                          final name = box.isNotEmpty ? box.getAt(0)!.name : 'User';
                          return Text(
                            'Welcome back, $name',
                            style: AppTextStyles.header,
                          );
                        },
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        '"Knowledge is organized experience."',
                        style: AppTextStyles.body,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.xl),
                ElevatedButton.icon(
                  onPressed: () => createNoteFlow(context),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: AppColors.accentOnColor,
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.button),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  icon: SvgIcon('plus', size: 16),
                  label: const Text("New note"),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            GlassPanel(
              heavy: true,
              borderRadius: BorderRadius.circular(AppRadius.input),
              child: Container(
                height: 60,
                padding: const EdgeInsets.only(left: 20, right: 8),
                child: Row(
                  children: [
                    Text(
                      '>',
                      style: AppTextStyles.mono.copyWith(
                        color: AppColors.accent,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: TextField(
                        controller: _captureController,
                        onSubmitted: _submitCapture,
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 15,
                        ),
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          hintText: "Capture a thought, snippet or TODO…",
                          hintStyle: TextStyle(
                            color: AppColors.textDisabled,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: AppColors.cardBorder),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '↵ save',
                        style: AppTextStyles.mono.copyWith(fontSize: 12),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    const AnchorBadge(label: 'Pinned'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xxl),
            _ModulesSection(),
            const SizedBox(height: AppSpacing.xl),
            ValueListenableBuilder<Box<Module>>(
              valueListenable: Hive.box<Module>('modules').listenable(),
              builder: (context, moduleBox, _) {
                return ValueListenableBuilder<Box<Note>>(
                  valueListenable: Hive.box<Note>('notes').listenable(),
                  builder: (context, noteBox, _) {
                    final modulesById = {
                      for (final m in moduleBox.values) m.id: m,
                    };
                    final notesById = {for (final n in noteBox.values) n.id: n};
                    // Measured off the mockup at this viewport width: its two
                    // columns come out ~655px / ~410px, i.e. 8:5 rather than
                    // the 2:1 its `flex: 2 1 420px` / `flex: 1 1 280px` basis
                    // suggests (the flex-basis floors pull it off a clean 2:1).
                    // The activity feed sits in that same left column - the
                    // mockup leaves the space beside it empty.
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 8,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _RecentNotesCard(modulesById: modulesById),
                              const SizedBox(height: AppSpacing.xl),
                              _ActivityFeedCard(
                                modulesById: modulesById,
                                notesById: notesById,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 24),
                        Expanded(flex: 5, child: _PopularTagsCard()),
                      ],
                    );
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ModulesSection extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Box<Module>>(
      valueListenable: Hive.box<Module>('modules').listenable(),
      builder: (context, box, _) {
        final modules = DatabaseHelper.getRootModules();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // The heading yields, not the action: at a narrow width the
                // title ellipsises and "View all" stays reachable.
                Expanded(
                  child: Text(
                    "Your modules",
                    style: AppTextStyles.title,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                InkWell(
                  onTap: () => showDialog(
                    context: context,
                    builder: (_) => const ModuleInputDialog(),
                  ),
                  child: Text(
                    "View all",
                    style: AppTextStyles.body.copyWith(color: AppColors.accent),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            GlassSurfaceGroup(
              child: GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                // Mirrors the mockup's CSS `repeat(auto-fill, minmax(220px, 1fr))` -
                // columns are at least ~220px, however many fit the width.
                // The ratio is measured off the mockup at this same viewport
                // width: its cards come out ~257x147, i.e. 1.75 - at 1.95 they
                // rendered noticeably shorter than the reference.
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 260,
                  childAspectRatio: 1.75,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 16,
                ),
                itemCount: modules.length + 1,
                itemBuilder: (context, index) {
                  if (index == modules.length) return const _AddModuleTile();
                  return _ModuleCard(module: modules[index]);
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ModuleCard extends StatelessWidget {
  final Module module;
  const _ModuleCard({required this.module});

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = AppColors.moduleColorFor(module.title);
    return GlassCardFill(
      child: InkWell(
        onTap: () {
          module.updateLastOpenedAt();
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ModuleDetailsScreen(module: module),
            ),
          );
        },
        child: Container(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: IconHelper.getFaIcon(
                  module.iconName,
                  size: 18,
                  color: fg,
                ),
              ),
              const Spacer(),
              Text(
                module.title,
                style: AppTextStyles.cardTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Builder(
                builder: (context) {
                  final count = DatabaseHelper.getNotesCountForModule(module.id);
                  return Text(
                    // The mockup's meta line is "<n> нотаток · ред. <when>",
                    // with the edit time relative ("2 год тому") rather than
                    // a clock reading.
                    [
                      '$count ${count == 1 ? 'note' : 'notes'}',
                      if (module.updatedAt != null) 'edited ${_timeAgo(module.updatedAt!)}',
                    ].join(' · '),
                    style: AppTextStyles.mono.copyWith(fontSize: 12),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddModuleTile extends StatelessWidget {
  const _AddModuleTile();

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.lg),
      onTap: () => showDialog(
        context: context,
        builder: (_) => const ModuleInputDialog(),
      ),
      child: CustomPaint(
        painter: _DashedRRectPainter(
          color: AppColors.cardBorder,
          radius: AppRadius.lg,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SvgIcon('plus', size: 22, color: AppColors.textSecondary),
            const SizedBox(height: AppSpacing.sm),
            Text("Add module", style: AppTextStyles.body),
          ],
        ),
      ),
    );
  }
}

/// Dashed rounded-rect outline for [_AddModuleTile] - the mockup draws this
/// card with a dashed border to read as "not a real module yet", unlike the
/// solid-bordered module cards next to it. `BoxDecoration`'s `Border` has no
/// dashed style, so this paints the outline by hand.
class _DashedRRectPainter extends CustomPainter {
  static const dashWidth = 5.0;
  static const gapWidth = 4.0;

  final Color color;
  final double radius;

  _DashedRRectPainter({required this.color, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = distance + dashWidth;
        canvas.drawPath(metric.extractPath(distance, next.clamp(0, metric.length)), paint);
        distance = next + gapWidth;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter old) =>
      old.color != color || old.radius != radius;
}

/// Relative "how long ago", used by the mockup's module-card meta lines
/// ("ред. 2 год тому") and its activity rows - as opposed to
/// [_relativeDay], which the Recent notes list uses to show a clock time
/// for anything edited today.
String _timeAgo(DateTime time) {
  final diff = DateTime.now().difference(time);
  if (diff.inMinutes < 1) return "just now";
  if (diff.inMinutes < 60) return "${diff.inMinutes} min ago";
  if (diff.inHours < 24) return "${diff.inHours}h ago";
  return "${diff.inDays}d ago";
}

/// Formats [t] the way the mockup's "Recent notes" timestamps do: a plain
/// time for today, "yesterday" for the day before, otherwise "Nd ago" -
/// coarser than [_timeAgo], which favors minute/hour precision for very
/// recent system events instead.
String _relativeDay(DateTime t) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final dayDiff = today.difference(day).inDays;
  if (dayDiff <= 0) {
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }
  if (dayDiff == 1) return 'yesterday';
  return '${dayDiff}d ago';
}

class _RecentNotesCard extends StatelessWidget {
  final Map<String, Module> modulesById;
  const _RecentNotesCard({required this.modulesById});

  String _preview(String content) {
    final firstLine = content.split('\n').first.trim();
    return firstLine.isEmpty ? 'No content yet' : firstLine;
  }

  @override
  Widget build(BuildContext context) {
    final notes = DatabaseHelper.getAllNotes()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final recent = notes.take(5).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Same as the modules header: the card is only ~270px wide in the
            // two-column layout, so the title has to be the part that gives.
            Expanded(
              child: Text(
                "Recent notes",
                style: AppTextStyles.title,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            InkWell(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => NotesScreen(searchFocusNode: FocusNode()),
                ),
              ),
              child: Text(
                "All notes",
                style: AppTextStyles.body.copyWith(color: AppColors.accent),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        GlassPanel(
          child: Container(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            if (recent.isEmpty)
              Text("No notes yet.", style: AppTextStyles.smallText)
            else
              for (final note in recent)
                InkWell(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => NoteEditorScreen(note: note)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: AppColors.moduleColorFor(
                                modulesById[note.moduleId]?.title ?? note.moduleId,
                              ).$2,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                note.title,
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                _preview(note.content),
                                style: AppTextStyles.cardSubtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Text(_relativeDay(note.updatedAt), style: AppTextStyles.mono.copyWith(fontSize: 12)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Unified feed of the most recently changed notes and modules, mixed
/// together and ranked by recency (`DatabaseHelper.getRecentActivity`) -
/// shown as its own full-width section below Recent notes/Popular tags,
/// matching the mockup.
class _ActivityFeedCard extends StatefulWidget {
  final Map<String, Module> modulesById;
  final Map<String, Note> notesById;
  const _ActivityFeedCard({required this.modulesById, required this.notesById});

  @override
  State<_ActivityFeedCard> createState() => _ActivityFeedCardState();
}

class _ActivityFeedCardState extends State<_ActivityFeedCard> {
  String? _moduleFilter;

  void _open(BuildContext context, ActivityItem item) {
    if (item.type == ActivityType.note) {
      final note = widget.notesById[item.id];
      if (note == null) return; // deleted since the feed last rebuilt
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => NoteEditorScreen(note: note)),
      );
    } else {
      final module = widget.modulesById[item.id];
      if (module == null) return;
      module.updateLastOpenedAt();
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ModuleDetailsScreen(module: module)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final modules = widget.modulesById.values.toList()
      ..sort((a, b) => a.title.compareTo(b.title));
    final activity = DatabaseHelper.getRecentActivity(
      limit: 5,
      moduleId: _moduleFilter,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Text("Activity feed", style: AppTextStyles.title),
        ),
        const SizedBox(height: AppSpacing.md),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _ModuleFilterPill(
              label: "All",
              active: _moduleFilter == null,
              onTap: () => setState(() => _moduleFilter = null),
            ),
            for (final module in modules)
              _ModuleFilterPill(
                label: module.title,
                active: _moduleFilter == module.id,
                onTap: () => setState(() => _moduleFilter = module.id),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        GlassPanel(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            if (activity.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.lg,
                ),
                child: Text(
                  _moduleFilter != null ? "No activity in this module yet." : "No activity yet.",
                  style: AppTextStyles.smallText,
                ),
              )
            else
              ...activity.map((item) {
                final moduleTitle =
                    widget.modulesById[item.moduleId]?.title ?? item.moduleId;
                final (badgeBg, badgeFg) = AppColors.moduleColorFor(moduleTitle);
                final icon = item.type == ActivityType.module ? 'folder' : 'pen';
                return InkWell(
                  onTap: () => _open(context, item),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                      vertical: AppSpacing.md,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 28,
                          height: 28,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: badgeBg, shape: BoxShape.circle),
                          child: SvgIcon(icon, size: 13, color: badgeFg),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              // The mockup puts the module and the time
                              // together on the meta line ("Проєкти · 20 хв
                              // тому") rather than floating the time to the
                              // row's right edge.
                              Text(
                                '$moduleTitle · ${_timeAgo(item.timestamp)}',
                                style: AppTextStyles.mono.copyWith(fontSize: 12),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// A module quick-filter pill for the activity feed, matching the mockup's
/// plain text pills ("Усі" / module name) rather than an icon+dropdown.
class _ModuleFilterPill extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _ModuleFilterPill({required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.pill),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active ? AppColors.accentMutedBg : AppColors.background,
          border: Border.all(color: active ? AppColors.accent : AppColors.cardBorder),
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Text(
          label,
          style: AppTextStyles.body.copyWith(
            fontSize: 13,
            color: active ? AppColors.accentMutedFg : AppColors.textSecondary,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

class _PopularTagsCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final tags = DatabaseHelper.getAllTagsWithCounts();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Matches the mockup's `.section-head` height so this column's card
        // starts at the same y as the Recent notes card beside it, whose
        // header row is taller (it carries an "All notes" link).
        SizedBox(
          height: AppTextStyles.title.fontSize! * 1.4,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text("Popular tags", style: AppTextStyles.title),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        GlassPanel(
          child: Container(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            if (tags.isEmpty)
              Text(
                "Tags appear here as you add them while editing notes.",
                style: AppTextStyles.smallText,
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: tags
                    .map(
                      (entry) => InkWell(
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => TaggedNotesScreen(tag: entry.key),
                          ),
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            border: Border.all(color: AppColors.cardBorder),
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: Text(
                            '#${entry.key}',
                            style: AppTextStyles.mono.copyWith(
                              color: AppColors.textSecondary,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
