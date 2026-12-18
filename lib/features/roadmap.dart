import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../theme/app_icons.dart';
import '../data/repository.dart';
import '../domain/performance.dart';
import '../domain/roadmap.dart';
import '../state/roadmap_store.dart';
import '../theme/routine_theme.dart';
import '../theme/subjects.dart';
import 'dashboard.dart';
import 'roadmap_manager.dart';
import 'syllabus_tree.dart';

class RoadmapPage extends StatefulWidget {
  const RoadmapPage({super.key, this.initialBook, this.showManager = true});
  final String? initialBook;
  final bool showManager;

  @override
  State<RoadmapPage> createState() => _RoadmapPageState();
}

class _RoadmapPageState extends State<RoadmapPage> {
  String? _bookId;
  String _track = roadmapTracks.keys.first;
  final _search = TextEditingController();
  RoadmapFilter _filter = RoadmapFilter.all;
  final _expanded = <String>{};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoadmapStore>();
    const header = PageHeading(
      'Roadmap',
      subtitle: 'Track your learning and progress.',
    );
    final book =
        store.book(_bookId ?? widget.initialBook ?? '') ??
        (widget.initialBook == null ? store.books.firstOrNull : null);

    if (store.loading || book == null) {
      return PagePanel(
        scrollKey: 'roadmap',
        children: [
          header,
          if (store.loading)
            const Center(child: CircularProgressIndicator())
          else ...[
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const PageHeading(
                    'No roadmap configured.',
                    subtitle:
                        'Import a study roadmap to start tracking your learning progress.',
                  ),
                  if (widget.showManager) ...[
                    const SizedBox(height: AppSpace.md),
                    FilledButton.icon(
                      onPressed: () => openRoadmapManager(context),
                      icon: const Icon(
                        AppIcons.importFile,
                        size: AppIconSize.action,
                      ),
                      label: const Text('Import Roadmap'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    }

    final track = book.definition.tracks[_track]!;
    TopicProgress progress(String id) => store.topic(book, id);
    final leafById = {
      for (final node in track.descendants.where((node) => node.leaf))
        node.id: progress(node.id),
    };
    final branches = RoadmapBranch.build(
      track.children,
      (id) => leafById[id]!,
      query: _search.text,
      filter: _filter,
    );
    final reveal =
        _search.text.trim().isNotEmpty || _filter != RoadmapFilter.all;
    final rows = SyllabusRow.visible(
      branches,
      (node) =>
          node.children.isNotEmpty &&
          (reveal || _expanded.contains('${book.id}:${node.id}')),
    );

    return PagePanel(
      spacing: AppSpace.sm,
      scrollKey: widget.initialBook == null ? 'roadmap' : 'roadmap-${book.id}',
      itemCount: rows.length,
      itemBuilder: (_, index) {
        final row = rows[index];
        final node = row.branch.node;
        final key = '${book.id}:${node.id}';
        final state = leafById[node.id];
        final rating = state?.rating;
        final colors = Theme.of(context).colorScheme;
        return SyllabusTile(
          key: ValueKey(key),
          row: row,
          editable: true,
          badge: rating == null
              ? null
              : _RatingBadge(
                  rating,
                  onTap: store.managing
                      ? null
                      : () => _openTopic(context, store, book.id, node),
                ),
          onCompletion: store.managing || state == null
              ? null
              : (value) {
                  if (value == true) {
                    _openTopic(context, store, book.id, node);
                  } else {
                    _update(context, store, book.id, node.id, {
                      'learning': 0,
                      'understanding': 0,
                    });
                  }
                },
          trailing: state == null
              ? null
              : IconButton(
                  tooltip: state.needsRevision
                      ? 'Clear revision for ${node.name}'
                      : 'Mark ${node.name} for revision',
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  style: IconButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                    backgroundColor: state.needsRevision
                        ? warningText(colors).withValues(alpha: 0.13)
                        : colors.surfaceContainerHighest,
                    minimumSize: const Size(34, 34),
                    maximumSize: const Size(34, 34),
                    tapTargetSize: MaterialTapTargetSize.padded,
                    padding: EdgeInsets.zero,
                  ),
                  icon: Icon(
                    AppIcons.rotateCcw,
                    size: AppIconSize.action,
                    color: state.needsRevision
                        ? warningText(colors)
                        : colors.onSurfaceVariant,
                  ),
                  onPressed: store.managing
                      ? null
                      : () => _update(context, store, book.id, node.id, {
                          'revision': state.needsRevision ? 0 : 1,
                        }),
                ),
          onTap: state != null
              ? state.completed && !store.managing
                    ? () => _openTopic(context, store, book.id, node)
                    : null
              : reveal || node.children.isEmpty
              ? null
              : () => setState(() {
                  if (!_expanded.remove(key)) _expanded.add(key);
                }),
        );
      },
      children: [
        header,
        if (widget.initialBook == null && store.books.length > 1)
          DropdownButtonFormField<String>(
            key: ValueKey(book.id),
            initialValue: book.id,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Study roadmap'),
            items: [
              for (final item in store.books)
                DropdownMenuItem(
                  value: item.id,
                  child: Text(
                    item.definition.title,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) => setState(() => _bookId = value),
          ),
        _SyllabusDistribution(definition: book.definition),
        CourseSelector(
          selected: _track,
          onSelected: (id) => setState(() => _track = id),
        ),
        _RoadmapAnalytics(progress: leafById.values),
        Text('Syllabus', style: Theme.of(context).textTheme.titleLarge),
        _SyllabusToolbar(
          controller: _search,
          filter: _filter,
          onChanged: () => setState(() {}),
          onFilter: (value) => setState(() => _filter = value),
        ),
        if (rows.isEmpty)
          Panel(
            child: Text(
              track.children.isEmpty
                  ? 'This track has no imported topics.'
                  : 'No topics match your search or filter.',
            ),
          ),
      ],
    );
  }
}

class _SyllabusToolbar extends StatelessWidget {
  const _SyllabusToolbar({
    required this.controller,
    required this.filter,
    required this.onChanged,
    required this.onFilter,
  });
  final TextEditingController controller;
  final RoadmapFilter filter;
  final VoidCallback onChanged;
  final ValueChanged<RoadmapFilter> onFilter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = filter != RoadmapFilter.all;
    return LayoutBuilder(
      builder: (_, constraints) {
        final compact =
            constraints.maxWidth < 460 ||
            MediaQuery.textScalerOf(context).scale(13) > 17;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Icon(
                    AppIcons.search,
                    size: AppIconSize.action,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: controller,
                    onChanged: (_) => onChanged(),
                    decoration: const InputDecoration(
                      hintText: 'Search syllabus...',
                      isDense: true,
                      filled: false,
                      contentPadding: EdgeInsets.symmetric(vertical: 12),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ),
                if (controller.text.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(AppIcons.close, size: AppIconSize.action),
                    onPressed: () {
                      controller.clear();
                      onChanged();
                    },
                  ),
                SizedBox(
                  width: 9,
                  height: 24,
                  child: VerticalDivider(
                    width: 9,
                    color: colors.outlineVariant,
                  ),
                ),
                PopupMenuButton<RoadmapFilter>(
                  tooltip: compact && active
                      ? 'Filter topics: ${filter.label}'
                      : 'Filter topics',
                  initialValue: filter,
                  position: PopupMenuPosition.under,
                  onSelected: onFilter,
                  itemBuilder: (_) => [
                    for (final option in RoadmapFilter.values)
                      PopupMenuItem(
                        value: option,
                        child: Row(
                          spacing: 10,
                          children: [
                            _filterIcon(option, colors),
                            Expanded(child: Text(option.label)),
                            if (option == filter)
                              Icon(
                                AppIcons.check,
                                size: AppIconSize.status,
                                color: colors.primary,
                              ),
                          ],
                        ),
                      ),
                  ],
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      color: active
                          ? colors.primaryContainer
                          : colors.surfaceContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      spacing: 6,
                      children: [
                        Icon(
                          AppIcons.slidersHorizontal,
                          size: AppIconSize.action,
                          color: active
                              ? colors.primary
                              : colors.onSurfaceVariant,
                        ),
                        if (!compact) ...[
                          Text(
                            active ? filter.label : 'Filter',
                            style: theme.textTheme.labelLarge,
                          ),
                          const Icon(
                            AppIcons.chevronDown,
                            size: AppIconSize.inline,
                          ),
                        ] else if (active)
                          Icon(
                            AppIcons.completed,
                            size: AppIconSize.inline,
                            color: colors.primary,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Icon _filterIcon(RoadmapFilter option, ColorScheme colors) {
    final (icon, color) = switch (option) {
      RoadmapFilter.all => (AppIcons.list, colors.onSurfaceVariant),
      RoadmapFilter.completed => (AppIcons.completed, colors.primary),
      RoadmapFilter.remaining => (AppIcons.circle, infoTone(colors)),
      RoadmapFilter.weak => (AppIcons.errorCorrection, colors.error),
      RoadmapFilter.average => (AppIcons.equal, warningText(colors)),
      RoadmapFilter.strong => (AppIcons.shieldCheck, successText(colors)),
      RoadmapFilter.needsRevision => (AppIcons.rotateCcw, warningText(colors)),
    };
    return Icon(icon, size: AppIconSize.status, color: color);
  }
}

IconData roadmapTrackIcon(String id) =>
    subjectIcon(studySubject(roadmapTracks[id] ?? id));

Color roadmapTrackColor(String id, ColorScheme colors) =>
    subjectColor(roadmapTracks[id]!, colors);

class _SyllabusDistribution extends StatelessWidget {
  const _SyllabusDistribution({required this.definition});
  final RoadmapDefinition definition;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final counts = [
      for (final entry in definition.tracks.entries)
        (
          label: entry.key == 'dsa' ? 'DSA — Python & C++' : entry.value.name,
          count: {
            for (final node in entry.value.descendants)
              if (node.leaf) node.id,
          }.length,
          color: roadmapTrackColor(entry.key, colors),
        ),
    ];
    final total = definition.leaves.length;
    final subjects = definition.nodes
        .where((node) => node.type == 'subject')
        .length;
    final labelStyle = theme.textTheme.bodySmall;
    return Panel(
      padding: const EdgeInsets.all(AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text('Syllabus distribution', style: theme.textTheme.titleMedium),
          LayoutBuilder(
            builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
              final horizontal = constraints.maxWidth >= 230 && scale <= 1.35;
              final baseDiameter = constraints.maxWidth < 300 ? 90.0 : 98.0;
              final diameter = horizontal
                  ? baseDiameter
                  : math.min(
                      constraints.maxWidth,
                      baseDiameter * scale.clamp(1.0, 1.8),
                    );
              final chart = Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: diameter,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        PieChart(
                          PieChartData(
                            centerSpaceRadius: diameter / 2 - 10,
                            sectionsSpace: 0,
                            pieTouchData: PieTouchData(enabled: false),
                            sections: total == 0
                                ? [
                                    PieChartSectionData(
                                      value: 1,
                                      radius: 9,
                                      color: colors.surfaceContainerHighest,
                                      showTitle: false,
                                    ),
                                  ]
                                : [
                                    for (final row in counts)
                                      if (row.count > 0)
                                        PieChartSectionData(
                                          value: row.count.toDouble(),
                                          radius: 9,
                                          color: row.color,
                                          showTitle: false,
                                        ),
                                  ],
                          ),
                          duration: motionDuration(context),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '$total',
                                  style: theme.textTheme.titleLarge,
                                ),
                                Text('Total tasks', style: labelStyle),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$subjects ${subjects == 1 ? 'subject' : 'subjects'}',
                    style: labelStyle,
                    textAlign: TextAlign.center,
                  ),
                  Text(
                    '${counts.length} ${counts.length == 1 ? 'track' : 'tracks'}',
                    style: labelStyle,
                  ),
                ],
              );
              final legend = Table(
                columnWidths: const {
                  0: FlexColumnWidth(),
                  1: IntrinsicColumnWidth(),
                  2: IntrinsicColumnWidth(),
                },
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: [
                  for (final row in counts)
                    TableRow(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            spacing: 4,
                            children: [
                              StatusDot(row.color),
                              Expanded(
                                child: Text(row.label, style: labelStyle),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 5),
                          child: Text(
                            '${row.count}',
                            textAlign: TextAlign.end,
                            style: labelStyle,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 6),
                          child: Text(
                            '${(total == 0 ? 0.0 : row.count / total * 100).toStringAsFixed(1)}%',
                            textAlign: TextAlign.end,
                            style: labelStyle,
                          ),
                        ),
                      ],
                    ),
                ],
              );
              if (horizontal) {
                return Row(
                  spacing: constraints.maxWidth < 300 ? 8 : 14,
                  children: [
                    chart,
                    Expanded(child: legend),
                  ],
                );
              }
              return Column(spacing: 8, children: [chart, legend]);
            },
          ),
        ],
      ),
    );
  }
}

class CourseSelector extends StatelessWidget {
  const CourseSelector({
    super.key,
    required this.selected,
    required this.onSelected,
  });
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const rows = [
      ['full_stack', 'dsa'],
      ['full_stack_project', 'gate_cs'],
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final titleWidth = (constraints.maxWidth - AppSpace.sm) / 2 - 22;
        final titleStyle = theme.textTheme.titleSmall;
        final painter = TextPainter(
          text: TextSpan(
            text: roadmapTracks['full_stack_project'],
            style: titleStyle,
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: math.max(0, titleWidth));
        final titleHeight = painter.height;
        painter.dispose();
        return Column(
          spacing: AppSpace.sm,
          children: [
            for (final row in rows)
              Row(
                spacing: AppSpace.sm,
                children: [
                  for (final id in row)
                    Expanded(
                      child: Semantics(
                        selected: id == selected,
                        button: true,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          decoration: BoxDecoration(
                            color: id == selected
                                ? colors.primary.withValues(alpha: 0.12)
                                : colors.surfaceContainerLow,
                            border: Border.all(
                              color: id == selected
                                  ? colors.primary
                                  : colors.outlineVariant,
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => onSelected(id),
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Icon(
                                          roadmapTrackIcon(id),
                                          size: AppIconSize.activity,
                                          color: roadmapTrackColor(id, colors),
                                        ),
                                        AnimatedOpacity(
                                          duration: const Duration(
                                            milliseconds: 180,
                                          ),
                                          opacity: id == selected ? 1 : 0,
                                          child: Icon(
                                            AppIcons.completed,
                                            size: AppIconSize.status,
                                            color: colors.primary,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 5),
                                    SizedBox(
                                      height: titleHeight,
                                      child: Text(
                                        roadmapTracks[id]!,
                                        style: titleStyle,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

Color _ratingColor(ColorScheme colors, Understanding rating) =>
    switch (rating) {
      Understanding.weak => colors.error,
      Understanding.average => warningText(colors),
      Understanding.strong => colors.primary,
    };

class _RatingBadge extends StatelessWidget {
  const _RatingBadge(this.rating, {this.onTap});
  final Understanding rating;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = _ratingColor(Theme.of(context).colorScheme, rating);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Text(
            rating.label,
            textAlign: TextAlign.center,
            style: TextStyle(color: color, fontSize: 12),
          ),
        ),
      ),
    );
  }
}

class _RoadmapAnalytics extends StatelessWidget {
  const _RoadmapAnalytics({required this.progress});
  final Iterable<TopicProgress> progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final total = progress.length;
    final completed = progress.where((state) => state.completed).length;
    final fraction = total == 0 ? 0.0 : completed / total;
    return Panel(
      padding: const EdgeInsets.all(AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Syllabus completion', style: theme.textTheme.titleMedium),
          const SizedBox(height: 10),
          Row(
            spacing: 18,
            children: [
              SizedBox.square(
                dimension: 72,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: CircularProgressIndicator(
                        value: fraction,
                        strokeWidth: 7,
                        backgroundColor: colors.surfaceContainerHighest,
                        semanticsLabel: 'Syllabus completion',
                      ),
                    ),
                    Text(
                      '${(fraction * 100).round()}%',
                      style: theme.textTheme.titleMedium,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  spacing: 3,
                  children: [
                    for (final (label, count) in [
                      ('Completed', completed),
                      ('Remaining', total - completed),
                      (
                        'Needs revision',
                        progress.where((state) => state.needsRevision).length,
                      ),
                    ])
                      Expanded(
                        child: Column(
                          children: [
                            Text('$count', style: theme.textTheme.titleMedium),
                            Text(
                              label,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const Divider(),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final rating in Understanding.values)
                Text(
                  '${rating.label}: ${progress.where((state) => state.rating == rating).length}',
                  style: TextStyle(color: _ratingColor(colors, rating)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> _update(
  BuildContext context,
  RoadmapStore store,
  String book,
  String id,
  Json values,
) async {
  try {
    await store.updateTopic(book, id, values);
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(roadmapError(error))));
    }
  }
}

Future<void> _openTopic(
  BuildContext context,
  RoadmapStore store,
  String book,
  RoadmapNode node,
) async {
  final current = store.book(book);
  if (current == null || store.managing) return;
  final state = store.topic(current, node.id);
  Understanding? selected = state.completed ? state.rating : null;
  final rating = await showDialog<Understanding>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (_, setDialogState) => AlertDialog(
        title: const Text('Understanding'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Text(node.name),
            RadioGroup<Understanding>(
              groupValue: selected,
              onChanged: (value) => setDialogState(() => selected = value),
              child: SizedBox(
                width: 360,
                child: Column(
                  spacing: 6,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final option in Understanding.values)
                      _UnderstandingOption(
                        option: option,
                        selected: selected == option,
                        onTap: () => setDialogState(() => selected = option),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: selected == null
                ? null
                : () => Navigator.pop(dialog, selected),
            child: const Text('Okay'),
          ),
        ],
      ),
    ),
  );
  if (context.mounted && rating != null) {
    await _update(context, store, book, node.id, {
      'learning': 2,
      'understanding': rating.code,
    });
  }
}

class _UnderstandingOption extends StatelessWidget {
  const _UnderstandingOption({
    required this.option,
    required this.selected,
    required this.onTap,
  });
  final Understanding option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = _ratingColor(colors, option);
    final icon = switch (option) {
      Understanding.weak => AppIcons.batteryLow,
      Understanding.average => AppIcons.batteryMedium,
      Understanding.strong => AppIcons.batteryFull,
    };
    return Material(
      color: selected
          ? color.withValues(alpha: 0.12)
          : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: selected ? color : colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 12, end: 3),
          child: Row(
            spacing: 10,
            children: [
              Icon(icon, color: color, size: AppIconSize.activity),
              Expanded(
                child: Text(
                  option.label,
                  style: theme.textTheme.titleSmall?.copyWith(color: color),
                ),
              ),
              Radio<Understanding>(value: option, activeColor: color),
            ],
          ),
        ),
      ),
    );
  }
}
