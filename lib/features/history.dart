import 'dart:math' as math;
import 'package:intl/intl.dart';
import 'package:fl_chart/fl_chart.dart';
// table_calendar uses the legacy Material ancestor.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as legacy;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:table_calendar/table_calendar.dart';
import '../theme/app_icons.dart';
import '../domain/daily_block_analytics.dart';
import '../domain/routine.dart';
import '../domain/historical_analytics.dart';
import '../domain/performance.dart' show StudySubject, studySubject;
import 'package:lucide_flutter/lucide_flutter.dart';
import '../state/routine_store.dart';
import '../theme/routine_theme.dart';
import '../theme/subjects.dart';
import '../theme/calendar_config.dart';
import 'dashboard.dart';
import 'home.dart' show toggleActivity;

class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});
  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {
  DateTime? _selected, _focused;
  DateTime? _resolvedSelection;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoutineStore>();
    final scheme = Theme.of(context).colorScheme;
    final previous = _resolvedSelection;
    final unavailable =
        previous != null && !store.hasAssignedTimetable(previous)
        ? previous
        : null;
    final requested = _selected ?? unavailable ?? store.today;
    final chosen = store.nearestAssignedDate(requested);
    if (unavailable != null || (_selected != null && chosen != requested)) {
      _selected = chosen;
      _focused = chosen;
    }
    _resolvedSelection = chosen;
    final day = chosen == null ? null : store.day(chosen);
    final future = chosen?.isAfter(store.today) ?? false;
    var first = DateTime.utc(store.today.year - 5);
    var last = DateTime.utc(store.today.year + 6);
    for (final template in store.templates) {
      if (template.from.isBefore(first)) first = template.from;
      if (template.to.isAfter(last)) last = template.to;
    }
    if (chosen != null && chosen.isBefore(first)) first = chosen;
    if (chosen != null && chosen.isAfter(last)) last = chosen;
    final focus = _focused ?? chosen ?? store.today;
    final cell = BorderRadius.circular(12);
    return PagePanel(
      scrollKey: 'calendar',
      maxWidth: 880,
      children: [
        const PageHeading(
          'Calendar',
          subtitle: 'Review routines and update completed activities.',
        ),
        Panel(
          child: Column(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: legacy.Theme(
                  data: legacy.ThemeData(
                    brightness: scheme.brightness,
                    fontFamily: 'Inter',
                  ),
                  child: legacy.Material(
                    type: legacy.MaterialType.transparency,
                    child: TableCalendar<void>(
                      firstDay: first,
                      lastDay: last,
                      focusedDay: focus.isBefore(first)
                          ? first
                          : focus.isAfter(last)
                          ? last
                          : focus,
                      currentDay: store.today,
                      enabledDayPredicate: (date) =>
                          store.hasAssignedTimetable(dateOnly(date)),
                      selectedDayPredicate: (date) => isSameDay(date, chosen),
                      onDaySelected: (date, focused) {
                        if (!store.hasAssignedTimetable(dateOnly(date))) return;
                        setState(() {
                          _selected = dateOnly(date);
                          _focused = focused;
                        });
                      },
                      onPageChanged: (date) => _focused = date,
                      startingDayOfWeek: calendarWeekStart,
                      daysOfWeekHeight:
                          MediaQuery.textScalerOf(context).scale(14) + 16,
                      rowHeight:
                          MediaQuery.textScalerOf(context).scale(16) + 30,
                      daysOfWeekStyle: DaysOfWeekStyle(
                        weekdayStyle: TextStyle(color: scheme.onSurfaceVariant),
                        weekendStyle: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                      headerStyle: HeaderStyle(
                        formatButtonVisible: false,
                        titleCentered: true,
                        titleTextStyle: Theme.of(
                          context,
                        ).textTheme.titleMedium!,
                        leftChevronIcon: Icon(
                          AppIcons.chevronLeft,
                          color: scheme.onSurface,
                        ),
                        rightChevronIcon: Icon(
                          AppIcons.chevronRight,
                          color: scheme.onSurface,
                        ),
                      ),
                      calendarStyle: CalendarStyle(
                        defaultTextStyle: TextStyle(color: scheme.onSurface),
                        disabledTextStyle: TextStyle(
                          color: scheme.onSurfaceVariant.withValues(alpha: .45),
                        ),
                        weekendTextStyle: TextStyle(color: scheme.onSurface),
                        outsideTextStyle: TextStyle(
                          color: scheme.onSurfaceVariant,
                        ),
                        defaultDecoration: BoxDecoration(borderRadius: cell),
                        weekendDecoration: BoxDecoration(borderRadius: cell),
                        disabledDecoration: BoxDecoration(borderRadius: cell),
                        outsideDecoration: BoxDecoration(borderRadius: cell),
                        selectedTextStyle: TextStyle(
                          color: scheme.onPrimaryContainer,
                          fontWeight: FontWeight.bold,
                        ),
                        selectedDecoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: cell,
                          border: isSameDay(chosen, store.today)
                              ? Border.all(color: scheme.primary)
                              : null,
                        ),
                        todayTextStyle: TextStyle(
                          color: scheme.onPrimaryContainer,
                          fontWeight: FontWeight.bold,
                        ),
                        todayDecoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: cell,
                          border: Border.all(color: scheme.primary),
                        ),
                      ),
                      calendarBuilders: CalendarBuilders(
                        markerBuilder: (context, date, _) {
                          if (!store.hasAssignedTimetable(dateOnly(date))) {
                            return null;
                          }
                          final routine = store.day(dateOnly(date));
                          return Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              key: ValueKey('routine-dot-${dateKey(date)}'),
                              width: 6,
                              height: 6,
                              margin: const EdgeInsets.only(bottom: 2),
                              decoration: BoxDecoration(
                                color: modeColor(routine.mode, scheme),
                                shape: BoxShape.circle,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
              if (store.templates.isNotEmpty) ...[
                const SizedBox(height: 12),
                const _CalendarLegend(key: ValueKey('routine-legend')),
              ],
            ],
          ),
        ),
        if (day == null)
          const Text('No schedule for today')
        else ...[
          _SubjectCompletionCard(
            heading: 'Daily Completion',
            header: _CalendarDateHeader(day: day),
            rows: scheduledSubjects(
              DailyBlockAnalytics(day, store.now, today: store.today).subjects,
            ),
          ),
          if (day.activities.isNotEmpty)
            ActivityTimeline(
              day: day,
              now: store.now,
              onChanged: future || store.busy
                  ? null
                  : (activity, value) =>
                        toggleActivity(context, store, day, activity, value),
            ),
        ],
      ],
    );
  }
}

class _CalendarDateHeader extends StatelessWidget {
  const _CalendarDateHeader({required this.day});
  final RoutineDay day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = modeColor(day.mode, scheme);
    return Row(
      spacing: AppSpace.sm,
      children: [
        Container(
          padding: const EdgeInsets.all(AppSpace.sm),
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(AppIcons.calendar, color: scheme.primary),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                DateFormat('EEEE').format(day.date),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              Text(
                DateFormat('dd MMM yyyy').format(day.date),
                key: const ValueKey('selected-calendar-date'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        Flexible(
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.sm,
                  vertical: AppSpace.xs,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .12),
                  border: Border.all(color: color.withValues(alpha: .35)),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: AppSpace.xs,
                  children: [
                    StatusDot(color),
                    Text(
                      day.mode.label,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({super.key, required this.active});
  final bool active;
  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage> {
  DateTime? _anchor;
  bool _allTime = false;
  int _page = 0;

  void _select(DateTime? date) => setState(() {
    _anchor = date;
    _allTime = false;
  });

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return const SizedBox.shrink();
    final store = context.watch<RoutineStore>();
    final today = store.today;
    final history = store.historicalAnalytics;
    final days = history.days;
    final first = days.firstOrNull?.date ?? today;
    final anchor = _anchor;
    final date = anchor == null || anchor.isAfter(today)
        ? today
        : anchor.isBefore(first)
        ? first
        : anchor;
    final daily = days.where((day) => day.date == date).firstOrNull;
    final total = _allTime ? history.total : daily?.total;
    final subjects = _allTime ? history.subjects : daily?.subjects;
    final rows = scheduledSubjects(subjects ?? const {});
    final scheme = Theme.of(context).colorScheme;
    final page = math.min(_page, math.max(0, (days.length - 1) ~/ 20));
    return PagePanel(
      scrollKey: 'analytics',
      children: [
        const PageHeading(
          'Analytics',
          subtitle: 'Track your daily study block progress and completion.',
        ),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Daily'),
              selected: !_allTime,
              onSelected: (_) => _select(_anchor),
            ),
            ChoiceChip(
              label: const Text('All Time'),
              selected: _allTime,
              onSelected: (_) => setState(() => _allTime = true),
            ),
          ],
        ),
        if (!_allTime)
          _AnalyticsDateSelector(
            date: date,
            isToday: date == today,
            onPrevious: date.isAfter(first)
                ? () => _select(date.subtract(const Duration(days: 1)))
                : null,
            onNext: date.isBefore(today)
                ? () => _select(date.add(const Duration(days: 1)))
                : null,
            onToday: () => _select(null),
            onPickDate: () async {
              final selected = await showDatePicker(
                context: context,
                initialDate: date,
                firstDate: first,
                lastDate: today,
                currentDate: today,
              );
              if (mounted && selected != null) {
                _select(dateOnly(selected));
              }
            },
          ),
        if (_allTime && days.isNotEmpty)
          _AnalyticsDatePanel(
            child: Text(
              '${displayDate(first)} – ${displayDate(days.last.date)}',
              textAlign: TextAlign.center,
            ),
          ),
        if (store.loading || (store.syncing && days.isEmpty))
          const LinearProgressIndicator(),
        if (store.syncError != null || store.cacheError)
          Panel(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(store.syncError ?? 'Saved routine data is unavailable.'),
                TextButton(
                  onPressed: store.refresh,
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        if (_allTime && history.hasGaps)
          const Text(
            'Some routine dates have no verified plan and are excluded from totals.',
          ),
        if ((!_allTime && daily == null) || days.isEmpty)
          Panel(
            child: Text(
              store.loading || (store.syncing && days.isEmpty)
                  ? 'Loading historical analytics…'
                  : _allTime
                  ? 'No historical records available.'
                  : date == today &&
                        store.templates.isEmpty &&
                        (store.demo || store.hasSnapshot)
                  ? 'No timetable configured.'
                  : 'Historical data unavailable for this date.',
            ),
          )
        else ...[
          MetricsGrid([
            (
              icon: LucideIcons.chartPie,
              label: 'Study Block Completion',
              value: '${total!.completed}',
              suffix: '/${total.planned}',
              color: lavenderTone(scheme),
            ),
            (
              icon: LucideIcons.listX,
              label: 'Missed Study Blocks',
              value: '${total.missed}',
              suffix: null,
              color: scheme.error,
            ),
          ]),
          _SubjectCompletionCard(heading: 'Subject Completion', rows: rows),
          _ComparisonChart(rows: rows),
          if (_allTime) ...[
            _HistoryTrend(days: days),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Daily Performance History',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: AppSpace.lg),
                  for (final (index, day)
                      in days.reversed.skip(page * 20).take(20).indexed) ...[
                    if (index > 0) const SizedBox(height: AppSpace.md),
                    _SubjectCompletionCard(
                      heading: DateFormat('EEEE, d MMM yyyy').format(day.date),
                      rows: scheduledSubjects(day.subjects),
                      onTap: (rowContext) {
                        Scrollable.maybeOf(
                          rowContext,
                          axis: Axis.vertical,
                        )?.position.jumpTo(0);
                        _select(day.date);
                      },
                    ),
                  ],
                  if (days.length > 20)
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'Newer records',
                          onPressed: page > 0
                              ? () => setState(() => _page = page - 1)
                              : null,
                          icon: const Icon(AppIcons.chevronLeft),
                        ),
                        Text(
                          'Page ${page + 1} of ${(days.length / 20).ceil()}',
                        ),
                        IconButton(
                          tooltip: 'Older records',
                          onPressed: (page + 1) * 20 < days.length
                              ? () => setState(() => _page = page + 1)
                              : null,
                          icon: const Icon(AppIcons.chevronRight),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }
}

class _AnalyticsDateSelector extends StatelessWidget {
  const _AnalyticsDateSelector({
    required this.date,
    required this.isToday,
    required this.onPrevious,
    required this.onNext,
    required this.onToday,
    required this.onPickDate,
  });

  final DateTime date;
  final bool isToday;
  final VoidCallback? onPrevious, onNext;
  final VoidCallback onToday, onPickDate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = isToday ? scheme.primary : scheme.onSurface;
    return SizedBox(
      height: 56,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _AnalyticsDatePanel(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  IconButton(
                    tooltip: 'Previous day',
                    onPressed: onPrevious,
                    icon: const Icon(AppIcons.chevronLeft),
                  ),
                  Expanded(
                    child: InkWell(
                      onTap: onPickDate,
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(displayDate(date)),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next day',
                    onPressed: onNext,
                    icon: const Icon(AppIcons.chevronRight),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          SizedBox(
            width: 64,
            child: Panel(
              padding: EdgeInsets.zero,
              color: isToday ? scheme.primaryContainer : null,
              border: isToday ? scheme.primary.withValues(alpha: .35) : null,
              child: Semantics(
                button: true,
                selected: isToday,
                child: InkWell(
                  onTap: onToday,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.xs),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(AppIcons.calendar, color: color, size: 18),
                        const SizedBox(height: 2),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Today',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: color,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AnalyticsDatePanel extends StatelessWidget {
  const _AnalyticsDatePanel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Panel(
    padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Center(child: child),
    ),
  );
}

String _analyticsSubjectName(String subject) =>
    subject == StudySubject.fullStackProject.label ? 'FS Project' : subject;

class _SubjectPerformance extends StatelessWidget {
  const _SubjectPerformance({
    required this.label,
    required this.counts,
    this.accentMissed = false,
  });
  final String label;
  final StudyBlockCounts counts;
  final bool accentMissed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = subjectColor(label, theme.colorScheme);
    final identity = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(subjectIcon(studySubject(label)), color: color, size: 18),
        const SizedBox(width: 8),
        Flexible(
          child: label == StudySubject.fullStackProject.label
              ? FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _analyticsSubjectName(label),
                    style: theme.textTheme.titleSmall,
                  ),
                )
              : Text(
                  _analyticsSubjectName(label),
                  style: theme.textTheme.titleSmall,
                ),
        ),
      ],
    );
    final stats = Text.rich(
      TextSpan(
        text: '${counts.completed}/${counts.planned} blocks · ',
        children: [
          TextSpan(
            text: '${counts.missed} missed',
            style: accentMissed
                ? TextStyle(color: warningText(theme.colorScheme))
                : null,
          ),
        ],
      ),
      textAlign: TextAlign.end,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: identity),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              flex: 2,
              child: Align(alignment: Alignment.centerRight, child: stats),
            ),
          ],
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: counts.fraction,
          color: color,
          backgroundColor: color.withValues(
            alpha: theme.colorScheme.brightness == Brightness.dark ? .32 : .22,
          ),
          minHeight: 4,
          borderRadius: BorderRadius.circular(4),
        ),
      ],
    );
  }
}

class _SubjectCompletionCard extends StatelessWidget {
  const _SubjectCompletionCard({
    required this.heading,
    required this.rows,
    this.onTap,
    this.header,
  });
  final String heading;
  final Widget? header;
  final List<MapEntry<String, StudyBlockCounts>> rows;
  final ValueChanged<BuildContext>? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final content = Padding(
      padding: const EdgeInsets.all(AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (header case final dateHeader?) ...[
            dateHeader,
            const SizedBox(height: AppSpace.md),
            Divider(height: 1, color: scheme.outlineVariant),
            const SizedBox(height: AppSpace.md),
          ],
          Text(
            heading,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpace.lg),
          if (rows.isEmpty) const Text('No study blocks scheduled.'),
          for (final (index, row) in rows.indexed) ...[
            if (index > 0) const SizedBox(height: AppSpace.md),
            _SubjectPerformance(
              label: row.key,
              counts: row.value,
              accentMissed: header != null,
            ),
          ],
        ],
      ),
    );
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? content
          : InkWell(onTap: () => onTap!(context), child: content),
    );
  }
}

class _HistoryTrend extends StatelessWidget {
  const _HistoryTrend({required this.days});
  final List<DailyBlockAnalytics> days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = theme.extension<RoutineChartTheme>()!;
    final label = theme.textTheme.labelSmall;
    final peak = days.fold(1, (peak, day) => math.max(peak, day.total.planned));
    final step = math.max(1, (peak / 4).ceil());
    final maxY = (peak / step).ceil() * step;
    final dateFormat = DateFormat('d MMM');
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Daily Study Block Trend', style: theme.textTheme.titleLarge),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              _Legend('Planned Blocks', colors.planned),
              _Legend('Completed Blocks', colors.completed),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
              final axisWidth = 34 * scale;
              final slotWidth = math.max(
                58 * scale,
                (constraints.maxWidth - axisWidth) / days.length,
              );
              final plotWidth = slotWidth * days.length;
              final rodWidth = math.min(slotWidth * .55, 32.0);
              final headroom = 22 * scale;
              final plotHeight = math.max(160.0, 125 * scale);
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: axisWidth + plotWidth,
                  child: Column(
                    children: [
                      SizedBox(
                        height: headroom + plotHeight + 8 * scale,
                        child: Stack(
                          children: [
                            Positioned(
                              left: axisWidth,
                              right: 0,
                              top: headroom,
                              height: plotHeight,
                              child: _ChartCompletionOverlay(
                                itemCount: days.length,
                                detailsFor: (index) {
                                  final day = days[index];
                                  return (
                                    heading: displayDate(day.date),
                                    icon: null,
                                    counts: day.total,
                                    color: colors.completed,
                                  );
                                },
                                builder: (onTouch) => BarChart(
                                  key: const ValueKey(
                                    'daily-study-block-trend',
                                  ),
                                  duration: Duration.zero,
                                  BarChartData(
                                    maxY: maxY.toDouble(),
                                    minY: 0,
                                    alignment: BarChartAlignment.spaceAround,
                                    titlesData: const FlTitlesData(show: false),
                                    borderData: FlBorderData(show: false),
                                    gridData: FlGridData(
                                      drawVerticalLine: false,
                                      horizontalInterval: step.toDouble(),
                                      getDrawingHorizontalLine: (_) => FlLine(
                                        color: scheme.outlineVariant,
                                        strokeWidth: 1,
                                      ),
                                    ),
                                    barTouchData: BarTouchData(
                                      handleBuiltInTouches: false,
                                      touchCallback: onTouch,
                                      touchExtraThreshold:
                                          const EdgeInsets.symmetric(
                                            vertical: 8,
                                          ),
                                      allowTouchBarBackDraw: true,
                                    ),
                                    barGroups: [
                                      for (final (index, day) in days.indexed)
                                        BarChartGroupData(
                                          x: index,
                                          barRods: [
                                            BarChartRodData(
                                              toY: day.total.completed
                                                  .toDouble(),
                                              width: rodWidth,
                                              color: colors.completed,
                                              borderRadius:
                                                  const BorderRadius.vertical(
                                                    top: Radius.circular(4),
                                                  ),
                                              backDrawRodData:
                                                  BackgroundBarChartRodData(
                                                    show: true,
                                                    toY: day.total.planned
                                                        .toDouble(),
                                                    color: colors.planned,
                                                  ),
                                            ),
                                          ],
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            for (var tick = 0; tick <= maxY; tick += step)
                              Positioned(
                                left: 0,
                                width: axisWidth - 5,
                                top:
                                    headroom +
                                    plotHeight * (1 - tick / maxY) -
                                    8 * scale,
                                height: 16 * scale,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerRight,
                                  child: Text('$tick', style: label),
                                ),
                              ),
                            for (final (index, day) in days.indexed)
                              Positioned(
                                left: axisWidth + index * slotWidth,
                                width: slotWidth,
                                top:
                                    headroom +
                                    plotHeight *
                                        (1 - day.total.planned / maxY) -
                                    headroom +
                                    3,
                                height: headroom - 5,
                                child: IgnorePointer(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      '${day.total.completed}/${day.total.planned}',
                                      style: label,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.only(left: axisWidth, top: 4),
                        child: Row(
                          children: [
                            for (final day in days)
                              Expanded(
                                child: Text(
                                  dateFormat.format(day.date),
                                  textAlign: TextAlign.center,
                                  style: label,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ComparisonChart extends StatelessWidget {
  const _ComparisonChart({required this.rows});
  final List<MapEntry<String, StudyBlockCounts>> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final label = theme.textTheme.labelSmall!.copyWith(color: scheme.onSurface);
    final peak = rows.fold(0, (max, row) => math.max(max, row.value.planned));
    final interval = math.max(1, (peak / 4).ceil());
    final axisMax = (peak / interval).ceil() * interval;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Planned vs. Completed Study Blocks',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          if (rows.isEmpty)
            const Text('No study blocks scheduled.')
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final painter = TextPainter(
                  text: TextSpan(text: '$axisMax', style: label),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                )..layout();
                final axisWidth = math.min(
                  painter.width + 8,
                  constraints.maxWidth / 4,
                );
                final labelHeight = painter.height;
                painter.dispose();
                final groupWidth =
                    (constraints.maxWidth - axisWidth) / rows.length;
                final rodWidth = (groupWidth * .28).clamp(1.0, 24.0);

                final plotHeight = math.max(
                  constraints.maxWidth < 500 ? 164.0 : 228.0,
                  labelHeight * 8,
                );
                final headroom = labelHeight + 8;
                return Column(
                  children: [
                    SizedBox(
                      height: plotHeight + headroom + labelHeight / 2,
                      child: Stack(
                        children: [
                          Positioned(
                            left: axisWidth,
                            right: 0,
                            top: headroom,
                            height: plotHeight,
                            child: _ChartCompletionOverlay(
                              itemCount: rows.length,
                              detailsFor: (index) {
                                final row = rows[index];
                                return (
                                  heading: _analyticsSubjectName(row.key),
                                  icon: subjectIcon(studySubject(row.key)),
                                  counts: row.value,
                                  color: subjectColor(row.key, scheme),
                                );
                              },
                              builder: (onTouch) => BarChart(
                                duration: Duration.zero,
                                BarChartData(
                                  minY: 0,
                                  maxY: axisMax.toDouble(),
                                  alignment: BarChartAlignment.spaceAround,
                                  titlesData: const FlTitlesData(show: false),
                                  borderData: FlBorderData(show: false),
                                  gridData: FlGridData(
                                    drawVerticalLine: false,
                                    horizontalInterval: interval.toDouble(),
                                    getDrawingHorizontalLine: (_) => FlLine(
                                      color: scheme.outlineVariant,
                                      strokeWidth: 1,
                                    ),
                                  ),
                                  barTouchData: BarTouchData(
                                    handleBuiltInTouches: false,
                                    touchCallback: onTouch,
                                    touchExtraThreshold:
                                        const EdgeInsets.symmetric(
                                          vertical: 8,
                                          horizontal: 4,
                                        ),
                                  ),
                                  barGroups: [
                                    for (final (index, row) in rows.indexed)
                                      BarChartGroupData(
                                        x: index,
                                        barsSpace: 0,
                                        barRods: [
                                          for (final (series, (count, opacity))
                                              in [
                                                (row.value.planned, .30),
                                                (row.value.completed, 1.0),
                                              ].indexed)
                                            BarChartRodData(
                                              toY: count.toDouble(),
                                              width: rodWidth,
                                              color: subjectColor(
                                                row.key,
                                                scheme,
                                              ).withValues(alpha: opacity),
                                              borderRadius: BorderRadius.only(
                                                topLeft: series == 0
                                                    ? const Radius.circular(4)
                                                    : Radius.zero,
                                                topRight: series == 1
                                                    ? const Radius.circular(4)
                                                    : Radius.zero,
                                              ),
                                            ),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          for (var tick = 0; tick <= axisMax; tick += interval)
                            Positioned(
                              top:
                                  headroom +
                                  plotHeight * (1 - tick / axisMax) -
                                  labelHeight / 2,
                              left: 0,
                              width: axisWidth - 4,
                              height: labelHeight,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text('$tick', style: label),
                              ),
                            ),
                          for (final (index, row) in rows.indexed)
                            for (final (series, count) in [
                              row.value.planned,
                              row.value.completed,
                            ].indexed)
                              Positioned(
                                left:
                                    axisWidth +
                                    (index + .5) * groupWidth +
                                    (series - 1) * rodWidth,
                                width: rodWidth,
                                height: labelHeight,
                                top:
                                    headroom +
                                    plotHeight * (1 - count / axisMax) -
                                    labelHeight -
                                    3,
                                child: IgnorePointer(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text('$count', style: label),
                                  ),
                                ),
                              ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.only(left: axisWidth, top: 5),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final row in rows)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                child:
                                    row.key ==
                                        StudySubject.fullStackProject.label
                                    ? FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          _analyticsSubjectName(row.key),
                                          style: label,
                                        ),
                                      )
                                    : Text(
                                        row.key,
                                        textAlign: TextAlign.center,
                                        style: label,
                                      ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}

typedef _CompletionDetails = ({
  String heading,
  IconData? icon,
  StudyBlockCounts counts,
  Color color,
});

class _ChartCompletionOverlay extends StatefulWidget {
  const _ChartCompletionOverlay({
    required this.itemCount,
    required this.detailsFor,
    required this.builder,
  });

  final int itemCount;

  final _CompletionDetails Function(int index) detailsFor;
  final Widget Function(BaseTouchCallback<BarTouchResponse> onTouch) builder;

  @override
  State<_ChartCompletionOverlay> createState() =>
      _ChartCompletionOverlayState();
}

class _ChartCompletionOverlayState extends State<_ChartCompletionOverlay> {
  final _portal = OverlayPortalController();
  int? _group;
  Offset _anchor = Offset.zero;

  void _hide() {
    if (_group == null) return;
    _group = null;
    _portal.hide();
  }

  void _handleTouch(FlTouchEvent event, BarTouchResponse? response) {
    final hover = event is FlPointerHoverEvent || event is FlPointerEnterEvent;
    final tap = event is FlTapUpEvent;
    final spot = response?.spot;
    final position = event.localPosition;
    if ((!hover && !tap) || spot == null || position == null) {
      _hide();
      return;
    }
    final chart = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    setState(() {
      _group = spot.touchedBarGroupIndex;
      _anchor = chart.localToGlobal(position, ancestor: overlay);
    });
    if (!_portal.isShowing) _portal.show();
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: (context) {
      final group = _group;
      if (group == null || group >= widget.itemCount) {
        return const SizedBox.shrink();
      }
      return IgnorePointer(
        child: CustomSingleChildLayout(
          delegate: _CompletionTooltipPosition(
            _anchor,
            MediaQuery.paddingOf(context),
          ),
          child: _AnalyticsCompletionTooltip(details: widget.detailsFor(group)),
        ),
      );
    },
    child: TapRegion(
      onTapOutside: (_) => _hide(),
      child: widget.builder(_handleTouch),
    ),
  );
}

class _CompletionTooltipPosition extends SingleChildLayoutDelegate {
  const _CompletionTooltipPosition(this.anchor, this.padding);
  final Offset anchor;
  final EdgeInsets padding;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.min(
          218,
          math.max(0, constraints.maxWidth - padding.horizontal - 16),
        ),
        maxHeight: math.max(0, constraints.maxHeight - padding.vertical - 16),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final left = padding.left + 8;
    final top = padding.top + 8;
    final right = math.max(
      left,
      size.width - padding.right - childSize.width - 8,
    );
    final bottom = math.max(
      top,
      size.height - padding.bottom - childSize.height - 8,
    );
    final above = anchor.dy - childSize.height - 12;
    return Offset(
      (anchor.dx - childSize.width / 2).clamp(left, right),
      (above >= top ? above : anchor.dy + 12).clamp(top, bottom),
    );
  }

  @override
  bool shouldRelayout(_CompletionTooltipPosition oldDelegate) =>
      anchor != oldDelegate.anchor || padding != oldDelegate.padding;
}

class _AnalyticsCompletionTooltip extends StatelessWidget {
  const _AnalyticsCompletionTooltip({required this.details});
  final _CompletionDetails details;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final counts = details.counts;
    final color = details.color;
    return Material(
      key: const ValueKey('analytics-completion-tooltip'),
      color: scheme.surfaceContainerHigh.withValues(alpha: 1),
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (details.icon case final icon?) ...[
                  Icon(icon, size: 16, color: color),
                  const SizedBox(width: AppSpace.sm),
                ],
                Expanded(
                  child: Text(
                    details.heading,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.sm),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text.rich(
                TextSpan(
                  text: '${counts.completed}',
                  children: [
                    TextSpan(
                      text: '/${counts.planned}',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: color.withValues(alpha: .65),
                      ),
                    ),
                  ],
                ),
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
            ),
            Text(
              'Study Block Completion',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpace.sm),
            LinearProgressIndicator(
              value: counts.fraction,
              color: color,
              backgroundColor: color.withValues(alpha: .28),
              minHeight: 4,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: AppSpace.md),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Missed blocks',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                Text(
                  '${counts.missed}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: warningText(scheme),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CalendarLegend extends StatelessWidget {
  const _CalendarLegend({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 286;
        final fontSize = compact ? 11.0 : 12.0;
        final style = theme.textTheme.bodySmall?.copyWith(fontSize: fontSize);
        final singleLine =
            constraints.maxWidth >= 232 &&
            MediaQuery.textScalerOf(context).scale(fontSize) <= fontSize * 1.15;
        final entries = [
          for (final mode in Mode.values)
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 3,
              children: [
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: modeColor(mode, theme.colorScheme),
                  ),
                ),
                if (singleLine)
                  Text(mode.label, style: style)
                else
                  Flexible(child: Text(mode.label, style: style)),
              ],
            ),
        ];
        final spacing = compact ? 5.0 : 9.0;
        return Center(
          child: singleLine
              ? FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: spacing,
                    children: entries,
                  ),
                )
              : Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: spacing,
                  runSpacing: 6,
                  children: entries,
                ),
        );
      },
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend(this.label, this.color);
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      StatusDot(color),
      const SizedBox(width: AppSpace.sm),
      Flexible(
        child: Text(label, style: Theme.of(context).textTheme.bodySmall),
      ),
    ],
  );
}
