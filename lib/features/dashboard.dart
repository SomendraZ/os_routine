import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../theme/app_icons.dart';
import '../theme/routine_theme.dart';
import '../theme/brand.dart';
import '../theme/subjects.dart';
import '../domain/routine.dart';
import '../state/routine_store.dart';
import 'home.dart';
import 'history.dart';
import 'settings.dart';
import 'roadmap.dart';

enum DashboardDestination {
  home(AppIcons.home, 'Home'),
  calendar(AppIcons.calendar, 'Calendar'),
  analytics(AppIcons.analytics, 'Analytics'),
  roadmap(AppIcons.roadmap, 'Roadmap'),
  alarms(AppIcons.alarms, 'Alarms'),
  settings(AppIcons.settings, 'Settings');

  const DashboardDestination(this.icon, this.label);

  final IconData icon;
  final String label;
}

class Dashboard extends StatelessWidget {
  const Dashboard({
    super.key,
    required this.user,
    required this.auth,
    required this.selected,
    required this.onSelect,
  });
  final User? user;
  final GoTrueClient? auth;
  final DashboardDestination selected;
  final ValueChanged<DashboardDestination> onSelect;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoutineStore>();
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final name = user?.userMetadata?['full_name']?.toString().trim();
    final firstName = name == null || name.isEmpty
        ? user?.email?.split('@').first ?? 'Somendra'
        : name.split(RegExp(r'\s+')).first;
    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            if (wide) ...[
              NavigationRail(
                backgroundColor: Theme.of(context).colorScheme.surface,
                extended: MediaQuery.sizeOf(context).width >= 1240,
                leading: const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpace.xl),
                  child: BrandMark(),
                ),
                labelType: MediaQuery.sizeOf(context).width >= 1240
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.all,
                selectedIndex: selected.index,
                onDestinationSelected: (index) =>
                    onSelect(DashboardDestination.values[index]),
                destinations: [
                  for (final destination in DashboardDestination.values)
                    NavigationRailDestination(
                      icon: Icon(destination.icon),
                      label: Text(destination.label),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
            ],
            Expanded(
              child: Column(
                children: [
                  _DashboardHeader(wide: wide),
                  const Divider(height: 1),
                  Expanded(
                    child: store.loading
                        ? const Center(
                            child: CircularProgressIndicator(
                              semanticsLabel: 'Loading routines',
                            ),
                          )
                        : IndexedStack(
                            index: selected.index,
                            sizing: StackFit.expand,
                            children: [
                              for (final destination
                                  in DashboardDestination.values)
                                switch (destination) {
                                  DashboardDestination.home => HomePage(
                                    firstName: firstName,
                                  ),
                                  DashboardDestination.calendar =>
                                    const CalendarPage(),
                                  DashboardDestination.analytics =>
                                    AnalyticsPage(
                                      active: selected == destination,
                                    ),
                                  DashboardDestination.roadmap =>
                                    const RoadmapPage(),
                                  DashboardDestination.alarms =>
                                    const AlarmsPage(),
                                  DashboardDestination.settings => SettingsPage(
                                    user: user,
                                    auth: auth,
                                    onAlarms: () =>
                                        onSelect(DashboardDestination.alarms),
                                  ),
                                },
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: selected.index,
              labelBehavior:
                  MediaQuery.sizeOf(context).width < 400 ||
                      MediaQuery.textScalerOf(context).scale(12) > 15
                  ? NavigationDestinationLabelBehavior.onlyShowSelected
                  : NavigationDestinationLabelBehavior.alwaysShow,
              onDestinationSelected: (index) =>
                  onSelect(DashboardDestination.values[index]),
              destinations: [
                for (final destination in DashboardDestination.values)
                  NavigationDestination(
                    icon: Icon(destination.icon),
                    label: destination.label,
                  ),
              ],
            ),
    );
  }
}

class _DashboardHeader extends StatelessWidget {
  const _DashboardHeader({required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: wide ? AppSpace.xxl : AppSpace.lg,
      vertical: AppSpace.sm,
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1120),
      child: const Row(
        children: [
          BrandMark(),
          SizedBox(width: AppSpace.md),
          Expanded(child: BrandWordmark()),
          ThemeToggle(),
        ],
      ),
    ),
  );
}

class PagePanel extends StatelessWidget {
  const PagePanel({
    super.key,
    required this.children,
    this.scrollKey,
    this.maxWidth = 1120,
    this.itemCount = 0,
    this.spacing = AppSpace.lg,
    this.itemBuilder,
  });
  final List<Widget> children;
  final String? scrollKey;
  final double maxWidth, spacing;

  final int itemCount;
  final IndexedWidgetBuilder? itemBuilder;

  @override
  Widget build(BuildContext context) {
    final padding = EdgeInsets.symmetric(
      horizontal: MediaQuery.sizeOf(context).width >= 1000
          ? AppSpace.xxl
          : AppSpace.lg,
      vertical: AppSpace.xl,
    );
    final key = scrollKey == null ? null : PageStorageKey(scrollKey!);
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final child in children)
          Padding(
            padding: EdgeInsets.only(bottom: spacing),
            child: child,
          ),
      ],
    );
    Widget constrain(Widget child) => Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: SizedBox(width: double.infinity, child: child),
      ),
    );

    if (itemBuilder == null) {
      return ListView(
        primary: false,
        key: key,
        padding: padding,
        children: [constrain(header)],
      );
    }
    return ListView.builder(
      primary: false,
      key: key,
      padding: padding,
      itemCount: itemCount + 1,
      itemBuilder: (context, index) =>
          constrain(index == 0 ? header : itemBuilder!(context, index - 1)),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.color,
    this.border,
    this.padding = const EdgeInsets.all(AppSpace.lg),
  });
  final Widget child;
  final Color? color, border;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => Card(
    color: color,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppSpace.radius),
      side: border == null
          ? BorderSide(color: Theme.of(context).colorScheme.outlineVariant)
          : BorderSide(color: border!),
    ),
    child: Padding(padding: padding, child: child),
  );
}

class StatusDot extends StatelessWidget {
  const StatusDot(this.color, {super.key});
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 7,
    child: DecoratedBox(
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    ),
  );
}

class MetricsGrid extends StatelessWidget {
  const MetricsGrid(this.metrics, {super.key});

  final List<
    ({IconData icon, String value, String? suffix, String label, Color color})
  >
  metrics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, metric) in metrics.indexed) ...[
            if (index > 0) const SizedBox(width: AppSpace.md),
            Expanded(
              child: Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      metric.icon,
                      color: metric.color,
                      size: AppIconSize.activity,
                    ),
                    const SizedBox(height: AppSpace.sm),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text.rich(
                        TextSpan(
                          text: metric.value,
                          children: [
                            if (metric.suffix case final suffix?)
                              TextSpan(
                                text: suffix,
                                style: TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w600,
                                  color: metric.color.withValues(alpha: .65),
                                ),
                              ),
                          ],
                        ),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontSize: 32,
                          fontWeight: FontWeight.bold,
                          color: metric.color,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpace.xs),
                    Text(metric.label, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class PageHeading extends StatelessWidget {
  const PageHeading(this.title, {super.key, this.subtitle});
  final String title;
  final String? subtitle;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: Theme.of(context).textTheme.headlineMedium),
      if (subtitle != null)
        Padding(
          padding: const EdgeInsets.only(top: AppSpace.xs),
          child: Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
        ),
    ],
  );
}

Color modeColor(Mode mode, ColorScheme scheme) => switch (mode) {
  Mode.regular => successText(scheme),
  Mode.dayOff => warningText(scheme),
  Mode.sunday => infoTone(scheme),
  Mode.cheatDay => lavenderTone(scheme),
};

class ActivityTimeline extends StatelessWidget {
  const ActivityTimeline({
    super.key,
    required this.day,
    required this.now,
    this.onChanged,
  });
  final RoutineDay day;
  final DateTime now;
  final void Function(Activity, bool)? onChanged;

  @override
  Widget build(BuildContext context) => Panel(
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        for (final (index, activity) in day.activities.indexed) ...[
          if (index != 0) const Divider(height: 1, indent: 16, endIndent: 16),
          TimelineEntry(
            day: day,
            activity: activity,
            now: now,
            toggle: onChanged == null
                ? null
                : (value) => onChanged!(activity, value),
          ),
        ],
      ],
    ),
  );
}

class TimelineEntry extends StatelessWidget {
  const TimelineEntry({
    super.key,
    required this.day,
    required this.activity,
    required this.now,
    this.toggle,
  });
  final RoutineDay day;
  final Activity activity;
  final DateTime now;
  final ValueChanged<bool>? toggle;

  @override
  Widget build(BuildContext context) {
    final checked = day.completed.contains(activity.id);
    final status = activity.status(day.date, now, checked);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ongoing =
        !now.isBefore(activity.starts(day.date)) &&
        now.isBefore(activity.ends(day.date));
    final statusColor = switch (status) {
      ActivityStatus.completed =>
        ongoing && scheme.brightness == Brightness.light
            ? scheme.secondary
            : successText(scheme),
      ActivityStatus.missed => scheme.error,
      ActivityStatus.inProgress => infoText(scheme),
      ActivityStatus.upcoming => scheme.onSurfaceVariant,
    };
    final accent = activityColor(activity, scheme);
    final slot = Text(
      activity.slot(
        day.date,
        context.select((RoutineStore store) => store.clockFormat),
      ),
      style: theme.textTheme.bodySmall,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ongoing ? accent.withValues(alpha: .08) : null,
        border: ongoing
            ? Border(left: BorderSide(color: accent, width: 2))
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.lg,
          vertical: AppSpace.md,
        ),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final columns =
                bounds.maxWidth >= 580 &&
                MediaQuery.textScalerOf(context).scale(12) <= 17;
            return Row(
              children: [
                CategoryMark(activity),
                const SizedBox(width: AppSpace.md),
                if (columns) ...[
                  SizedBox(width: 152, child: slot),
                  const SizedBox(width: AppSpace.sm),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!columns) slot,
                      Text(activity.name, style: theme.textTheme.titleMedium),
                      Text(
                        '${formatDuration(activity.minutes)} · ${status.label}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: statusColor,
                        ),
                      ),
                    ],
                  ),
                ),
                if (toggle != null) ...[
                  const SizedBox(width: AppSpace.sm),
                  Semantics(
                    label: 'Complete ${activity.name}',
                    child: Switch(value: checked, onChanged: toggle),
                  ),
                ],
                if (toggle == null) ...[
                  const SizedBox(width: AppSpace.sm),
                  Icon(
                    switch (status) {
                      ActivityStatus.completed => AppIcons.completed,
                      ActivityStatus.missed => AppIcons.missed,
                      ActivityStatus.inProgress ||
                      ActivityStatus.upcoming => AppIcons.upcoming,
                    },
                    size: AppIconSize.status,
                    color: statusColor,
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class CategoryMark extends StatelessWidget {
  const CategoryMark(
    this.activity, {
    super.key,
    this.iconSize = AppIconSize.activity,
    this.containerSize = 40,
    this.tinted = true,
  });
  final Activity activity;
  final double iconSize, containerSize;
  final bool tinted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = activityColor(activity, scheme);
    final icon = Icon(activityIcon(activity), size: iconSize, color: color);
    if (!tinted) return icon;
    return Container(
      width: containerSize,
      height: containerSize,
      decoration: BoxDecoration(
        color: color.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(10),
      ),
      alignment: Alignment.center,
      child: icon,
    );
  }
}
