import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:fl_chart/fl_chart.dart';
import '../theme/app_icons.dart';
import '../domain/performance.dart';
import '../theme/routine_theme.dart';
import '../theme/subjects.dart';
import '../domain/routine.dart';
import '../services/reminders.dart';
import '../state/routine_store.dart';
import 'auth.dart';
import 'dashboard.dart';
import 'routine_manager.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.firstName});
  final String firstName;

  Future<void> _change(
    BuildContext context,
    RoutineStore store,
    RoutineDay day,
    Mode next,
  ) async {
    if (next == day.mode) return;
    var saving = false;
    String? issue;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          final scheme = Theme.of(context).colorScheme;
          return PopScope(
            canPop: !saving,
            child: AlertDialog(
              icon: Icon(AppIcons.triangleAlert, color: warningText(scheme)),
              title: const Text('Change routine?'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(displayDate(day.date)),
                  const SizedBox(height: 8),
                  Text(
                    '${day.mode.label} → ${next.label}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'All activity records and progress for today will be permanently reset. Other dates will remain unaffected.',
                  ),
                  if (issue != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        issue!,
                        style: TextStyle(color: scheme.error),
                      ),
                    ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                  ),
                  onPressed: saving
                      ? null
                      : () async {
                          setState(() {
                            saving = true;
                            issue = null;
                          });
                          try {
                            await store.changeMode(day, next);
                            if (context.mounted) Navigator.pop(context);
                          } catch (error) {
                            if (context.mounted) {
                              setState(() {
                                saving = false;
                                issue = readableError(error);
                              });
                            }
                          }
                        },
                  child: saving
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Confirm & Reset'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoutineStore>();
    final reminders = context.watch<Reminders>();
    final day = store.day(store.today);
    final timetable = store.templateFor(day.date);
    final daysLeft = timetable?.to.difference(day.date).inDays;
    final following =
        timetable != null &&
        store.templateFor(timetable.to.add(const Duration(days: 1))) != null;
    final canTrack = !store.busy;
    final scheme = Theme.of(context).colorScheme;
    final mode = DropdownButton<Mode>(
      value: day.mode,
      isExpanded: true,
      itemHeight: null,
      underline: const SizedBox.shrink(),
      dropdownColor: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(AppSpace.radius),
      onChanged: store.busy
          ? null
          : (next) {
              if (next != null) _change(context, store, day, next);
            },
      items: [
        for (final option in Mode.options(day.date))
          DropdownMenuItem(
            value: option,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StatusDot(modeColor(option, scheme)),
                const SizedBox(width: 8),
                Flexible(child: Text(option.label)),
              ],
            ),
          ),
      ],
    );
    final selector = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
        color: scheme.surface,
      ),
      child: SizedBox(
        width: MediaQuery.textScalerOf(context).scale(188),
        child: Semantics(label: 'Routine mode', child: mode),
      ),
    );
    final greeting = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          DateFormat('EEEE, d MMMM yyyy').format(day.date),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: AppSpace.xs),
        PageHeading(
          'Hello, $firstName.',
          subtitle: 'Focus on what matters today.',
        ),
      ],
    );
    return PagePanel(
      scrollKey: 'home',
      children: [
        if (timetable == null)
          greeting
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final inline =
                  constraints.maxWidth >= 540 &&
                  MediaQuery.textScalerOf(context).scale(14) <= 21;
              return inline
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(child: greeting),
                        const SizedBox(width: AppSpace.lg),
                        selector,
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        greeting,
                        const SizedBox(height: AppSpace.md),
                        Align(
                          alignment: Alignment.centerRight,
                          child: selector,
                        ),
                      ],
                    );
            },
          ),
        if (store.busy) const LinearProgressIndicator(),
        if (daysLeft != null && daysLeft >= 0 && daysLeft <= 3 && !following)
          Panel(
            border: warningText(scheme),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Your timetable expires soon.',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  'Your current timetable ends on ${displayDate(timetable!.to)}.',
                ),
                Text(
                  daysLeft == 0
                      ? 'Ends today.'
                      : '$daysLeft ${daysLeft == 1 ? 'day' : 'days'} remaining.',
                ),
                TextButton(
                  onPressed: () => openManager(context),
                  child: const Text('Routine Manager'),
                ),
              ],
            ),
          ),
        if (store.demo || store.offline || store.issue != null)
          Panel(
            child: Row(
              children: [
                Icon(
                  store.demo ? AppIcons.database : AppIcons.cloudOff,
                  color: scheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    store.issue ??
                        (store.demo
                            ? 'Local demo. Your data stays on this device.'
                            : store.syncLabel),
                  ),
                ),
                if (store.issue != null)
                  IconButton(
                    onPressed: store.dismissIssue,
                    tooltip: 'Dismiss sync issue',
                    icon: const Icon(AppIcons.close, size: AppIconSize.action),
                  ),
                if (store.offline)
                  TextButton(
                    onPressed: store.refresh,
                    child: const Text('Retry'),
                  ),
              ],
            ),
          ),
        if (Reminders.android && store.enabled) ...[
          if (reminders.allowed == false)
            const Panel(
              child: Text(
                'Android notifications are disabled. Open Settings to enable them.',
              ),
            ),
          if (reminders.exact == false)
            const Panel(
              child: Text(
                'Android may deliver reminders after the scheduled time. Open Settings for exact timing access.',
              ),
            ),
          for (final message in [
            reminders.permissionError,
            reminders.initializationError,
            reminders.schedulingError,
          ])
            if (message != null) Panel(child: Text(message)),
        ],
        if (timetable != null && day.mode == Mode.cheatDay)
          const Panel(
            child: PageHeading('Enjoy your Cheat Day!', subtitle: 'Rest day'),
          )
        else if (timetable == null || day.activities.isEmpty)
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const PageHeading(
                  'No routine configured.',
                  subtitle: 'Import a timetable that covers this routine date.',
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () => openManager(context),
                  icon: const Icon(
                    AppIcons.importFile,
                    size: AppIconSize.action,
                  ),
                  label: const Text('Import Timetable'),
                ),
              ],
            ),
          )
        else ...[
          LayoutBuilder(
            builder: (context, constraints) {
              final now = _NowCard(
                day: day,
                now: store.now,
                toggle: canTrack
                    ? (activity, value) =>
                          toggleActivity(context, store, day, activity, value)
                    : null,
              );
              final sideBySide = constraints.maxWidth >= 740;
              const nowFlex = 6;
              const studyFlex = 5;
              final study = PlannedStudyCard(
                day: day,
                now: store.now,
                width: sideBySide
                    ? (constraints.maxWidth - AppSpace.md) *
                          studyFlex /
                          (nowFlex + studyFlex)
                    : constraints.maxWidth,
              );
              if (!sideBySide) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [now, const SizedBox(height: 12), study],
                );
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: nowFlex, child: now),
                    const SizedBox(width: AppSpace.md),
                    Expanded(flex: studyFlex, child: study),
                  ],
                ),
              );
            },
          ),
          Text(
            "Today's Timeline",
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
          ),
          ActivityTimeline(
            day: day,
            now: store.now,
            onChanged: canTrack
                ? (activity, value) =>
                      toggleActivity(context, store, day, activity, value)
                : null,
          ),
        ],
      ],
    );
  }
}

Future<void> toggleActivity(
  BuildContext context,
  RoutineStore store,
  RoutineDay day,
  Activity activity,
  bool value,
) async {
  try {
    await store.toggle(day, activity, value);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Progress could not be written to device storage.'),
        ),
      );
    }
  }
}

class _NowCard extends StatelessWidget {
  const _NowCard({required this.day, required this.now, this.toggle});
  final RoutineDay day;
  final DateTime now;
  final void Function(Activity, bool)? toggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final format = context.select((RoutineStore store) => store.clockFormat);
    final current = day.activities
        .where(
          (a) =>
              !now.isBefore(a.starts(day.date)) &&
              now.isBefore(a.ends(day.date)),
        )
        .firstOrNull;
    final next = day.activities
        .where((a) => now.isBefore(a.starts(day.date)))
        .firstOrNull;
    final elapsed = current == null
        ? 0
        : now.difference(current.starts(day.date)).inSeconds;
    final total = (current?.minutes ?? 1) * 60;
    final completed = day.completed.contains(current?.id);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusDot(scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Happening now',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: scheme.secondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                '${clockTime(now, format)} IST',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontFeatures: numberFeatures,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (current == null)
            Text('No activity in progress', style: theme.textTheme.titleLarge)
          else ...[
            Row(
              children: [
                CategoryMark(current, tinted: true),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(current.name, style: theme.textTheme.titleLarge),
                      Text(
                        current.slot(day.date, format),
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              '${formatDuration((total - elapsed + 59) ~/ 60)} remaining',
              style: theme.textTheme.headlineSmall?.copyWith(
                color: successText(scheme),
              ),
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: (elapsed / total).clamp(0, 1).toDouble(),
              backgroundColor: scheme.outlineVariant,
              minHeight: 4,
              borderRadius: BorderRadius.circular(8),
            ),
            const SizedBox(height: 8),
            Text(
              '${formatDuration(elapsed ~/ 60)} elapsed',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: toggle == null
                  ? null
                  : () => toggle!(current, !completed),
              icon: Icon(
                completed ? AppIcons.undo : AppIcons.completed,
                size: AppIconSize.action,
              ),
              label: Text(completed ? 'Mark incomplete' : 'Mark as complete'),
            ),
          ],
          const SizedBox(height: 12),
          const Divider(),
          const SizedBox(height: 4),
          Text(
            'Up next',
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpace.xs),
          if (next == null)
            const Text('No more activities today')
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: Text(next.name, style: theme.textTheme.titleSmall),
                ),
                const SizedBox(width: AppSpace.sm),
                Expanded(
                  child: Text(
                    clockTime(next.starts(day.date), format),
                    textAlign: TextAlign.end,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFeatures: numberFeatures,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class PlannedStudyCard extends StatefulWidget {
  const PlannedStudyCard({
    super.key,
    required this.day,
    required this.now,
    required this.width,
  });
  final RoutineDay day;
  final DateTime now;
  final double width;

  @override
  State<PlannedStudyCard> createState() => _PlannedStudyCardState();
}

class _PlannedStudyCardState extends State<PlannedStudyCard> {
  int? _active;

  @override
  void didUpdateWidget(covariant PlannedStudyCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.day.mode != widget.day.mode ||
        oldWidget.day.date != widget.day.date ||
        oldWidget.day.templateId != widget.day.templateId) {
      _active = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subjects = Performance(
      [widget.day],
      widget.now,
      today: widget.day.date,
    ).subjects.entries.toList();
    final total = subjects.fold(0, (sum, entry) => sum + entry.value.planned);
    final active = subjects.elementAtOrNull(_active ?? subjects.length);
    return Panel(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
            child: Text(
              'Planned study by subject',
              style: theme.textTheme.titleLarge,
            ),
          ),
          if (subjects.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(AppSpace.lg, 12, AppSpace.lg, 0),
              child: Text('No self-study scheduled.'),
            )
          else ...[
            const SizedBox(height: 8),
            Center(
              child: SizedBox.square(
                dimension: 180,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PieChart(
                      PieChartData(
                        centerSpaceRadius: 56,
                        sectionsSpace: 3,
                        pieTouchData: PieTouchData(
                          touchCallback: (event, response) {
                            if (event is FlPanEndEvent ||
                                event is FlTapUpEvent) {
                              return;
                            }
                            final index = event.isInterestedForInteractions
                                ? response?.touchedSection?.touchedSectionIndex
                                : null;
                            final active = index != null && index >= 0
                                ? index
                                : null;
                            if (active != _active) {
                              setState(() => _active = active);
                            }
                          },
                        ),
                        sections: [
                          for (final (index, subject) in subjects.indexed)
                            PieChartSectionData(
                              value: subject.value.planned.toDouble(),
                              color: subjectColor(
                                subject.key.label,
                                theme.colorScheme,
                              ),
                              radius: _active == index ? 24 : 17,
                              showTitle: false,
                            ),
                        ],
                      ),
                      duration: motionDuration(context),
                    ),
                    IgnorePointer(
                      child: SizedBox(
                        width: 104,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              formatDuration(total),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Text(
                              'Total study',
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (active != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.lg,
                  0,
                  AppSpace.lg,
                  8,
                ),
                child: Text(
                  '${active.key.label} · ${formatDuration(active.value.planned)}',
                  style: TextStyle(
                    color: theme.colorScheme.secondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            _StudyLegend(
              width: widget.width,
              subjects: [
                for (final subject in subjects)
                  (
                    subject: subject.key,
                    label:
                        '${subject.key.label} · ${formatDuration(subject.value.planned)}',
                  ),
              ],
              onTap: (index) =>
                  setState(() => _active = _active == index ? null : index),
            ),
          ],
        ],
      ),
    );
  }
}

class _StudyLegend extends StatelessWidget {
  const _StudyLegend({
    required this.width,
    required this.subjects,
    required this.onTap,
  });

  final double width;
  final List<({StudySubject subject, String label})> subjects;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    const iconSize = AppIconSize.inline;
    const iconGap = 4.0;
    const minColumnGap = AppSpace.sm;
    final scheme = Theme.of(context).colorScheme;
    final direction = Directionality.of(context);
    final painter = TextPainter(
      textDirection: direction,
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      maxLines: 1,
    );
    final entryWidths = [
      for (final entry in subjects)
        (painter
                  ..text = TextSpan(
                    text: entry.label,
                    style: DefaultTextStyle.of(context).style,
                  )
                  ..layout())
                .width
                .ceilToDouble() +
            iconSize +
            iconGap,
    ];
    painter.dispose();

    final singleRowWidth =
        entryWidths.reduce((left, right) => left + right) +
        minColumnGap * (subjects.length - 1);
    final twoColumns = [0.0, 0.0];
    for (final (index, entryWidth) in entryWidths.indexed) {
      final column = index % 2;
      if (entryWidth > twoColumns[column]) twoColumns[column] = entryWidth;
    }
    final twoColumnWidth = twoColumns[0] + minColumnGap + twoColumns[1];
    final availableWidth = width - 2 * AppSpace.xs;
    final columns = singleRowWidth <= availableWidth
        ? subjects.length
        : subjects.length > 2 && twoColumnWidth <= availableWidth
        ? 2
        : 1;
    final contentWidth = switch (columns) {
      1 => entryWidths.reduce((left, right) => left > right ? left : right),
      2 when subjects.length > 2 => twoColumnWidth,
      _ => singleRowWidth,
    };
    final columnGap = columns == 1
        ? minColumnGap
        : minColumnGap +
              ((width - contentWidth - 2 * AppSpace.lg) / (columns - 1)).clamp(
                0.0,
                AppSpace.xl,
              );
    final columnWidths = switch (columns) {
      1 => [contentWidth.clamp(0.0, availableWidth)],
      2 when subjects.length > 2 => twoColumns,
      _ => entryWidths,
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xs,
        AppSpace.sm,
        AppSpace.xs,
        0,
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var start = 0; start < subjects.length; start += columns) ...[
              if (start != 0) const SizedBox(height: AppSpace.sm),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (
                    var index = start;
                    index < start + columns && index < subjects.length;
                    index++
                  ) ...[
                    if (index != start) SizedBox(width: columnGap),
                    SizedBox(
                      width: columnWidths[index % columns],
                      child: Tooltip(
                        message: subjects[index].label,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => onTap(index),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Icon(
                                  subjectIcon(subjects[index].subject),
                                  size: iconSize,
                                  color: subjectColor(
                                    subjects[index].subject.label,
                                    scheme,
                                  ),
                                ),
                                const SizedBox(width: iconGap),
                                Flexible(
                                  child: Text(
                                    subjects[index].label,
                                    softWrap: columns == 1,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
