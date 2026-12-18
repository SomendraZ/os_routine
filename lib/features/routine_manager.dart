import '../theme/app_icons.dart';
import 'management_widgets.dart';
import 'dart:async';
import 'dart:convert';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../domain/routine.dart';
import '../domain/timetable_validation.dart';
import '../theme/routine_theme.dart';
import '../state/routine_store.dart';
import 'auth.dart';
import 'dashboard.dart';

final _syntax = const JsonEncoder.withIndent('  ').convert({
  for (final mode in importedModes)
    mode.key: {
      'name': mode.label,
      'activities': [
        {
          'id': 'sleep',
          'name': 'Sleep',
          'start_time': '06:00',
          'end_time': '15:00',
          'category': 'sleep',
        },
        {
          'id': 'activity_1',
          'name': 'Activity name',
          'start_time': '15:00',
          'end_time': '06:00',
          'category': 'personal',
          'crosses_midnight': true,
        },
      ],
    },
});

Future<void> openManager(BuildContext context) {
  final store = context.read<RoutineStore>();
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ChangeNotifierProvider.value(
        value: store,
        child: const RoutineManager(),
      ),
    ),
  );
}

Future<void> exportJson(
  BuildContext context,
  String filename,
  Object data,
) async {
  final json = const JsonEncoder.withIndent('  ').convert(data);
  try {
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            Uint8List.fromList(utf8.encode(json)),
            mimeType: 'application/json',
          ),
        ],
        fileNameOverrides: [filename],
      ),
    );
  } catch (_) {
    try {
      await Clipboard.setData(ClipboardData(text: json));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('JSON copied to clipboard.')),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('The JSON export could not be shared or copied.'),
          ),
        );
      }
    }
  }
}

class RoutineManager extends StatelessWidget {
  const RoutineManager({super.key});

  void _openImport(BuildContext context, RoutineStore store) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider.value(
          value: store,
          child: const _ImportPage(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoutineStore>();
    final templates = [...store.templates]
      ..sort((a, b) => b.from.compareTo(a.from));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Routine Manager'),
        actions: const [ThemeToggle()],
      ),
      body: PagePanel(
        children: [
          const PageHeading(
            'Timetable versions',
            subtitle: 'Manage your scheduled routines and date ranges.',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: store.busy ? null : () => _openImport(context, store),
              icon: const Icon(AppIcons.importFile, size: AppIconSize.action),
              label: const Text('Import Timetable'),
            ),
          ),
          if (templates.isEmpty)
            const Panel(child: Text('No timetable versions yet.')),
          for (final template in templates)
            _VersionCard(template: template, today: store.today),
        ],
      ),
    );
  }
}

String _title(Timetable template) {
  final start = DateFormat('d MMM');
  final end = DateFormat('d MMM yyyy');
  return 'Timetable · ${template.from.year == template.to.year ? start.format(template.from) : end.format(template.from)} – ${end.format(template.to)}';
}

String _days(int value) => '$value ${value == 1 ? 'day' : 'days'}';
String _activities(int value) =>
    '$value ${value == 1 ? 'activity' : 'activities'}';
String _studyLabel(Mode mode) => mode == Mode.sunday ? 'revision' : 'study';
int _studyMinutes(List<Activity> activities) => activities
    .where((item) => item.study)
    .fold(0, (total, item) => total + item.minutes);

class _StatusBadge extends StatelessWidget {
  const _StatusBadge(this.status);
  final TimetableStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = switch (status) {
      TimetableStatus.active => successText(scheme),
      TimetableStatus.upcoming => scheme.secondary,
      TimetableStatus.expired => scheme.onSurfaceVariant,
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          status.label,
          style: TextStyle(color: color, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

class _VersionCard extends StatelessWidget {
  const _VersionCard({required this.template, required this.today});
  final Timetable template;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final store = context.watch<RoutineStore>();
    final status = template.statusOn(today);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                _title(template),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              _StatusBadge(status),
              if (template.archived)
                Text('Replaced', style: theme.textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: 12),
          ManagerMetadata([
            ('Start date', displayDate(template.from)),
            ('End date', displayDate(template.to)),
            ('Covered days', _days(template.coveredDays)),
            if (status == TimetableStatus.active)
              ('Days remaining', _days(template.daysRemainingOn(today))),
            ('Routine types', '${template.routines.length}'),
            ('Total activities', '${template.activityCount}'),
          ]),
          const Divider(),
          for (final mode in importedModes)
            ManagerSummaryRow(
              mode.label,
              '${_activities(template.routines[mode]!.length)} · ${formatDuration(_studyMinutes(template.routines[mode]!))} ${_studyLabel(mode)}',
              switch (mode) {
                Mode.regular => AppIcons.calendarCheck,
                Mode.dayOff => AppIcons.breakTime,
                _ => AppIcons.revision,
              },
              modeColor(mode, theme.colorScheme),
            ),
          const Divider(),
          ManagerActions(
            viewLabel: 'View Timetable',
            onView: () => _showTemplate(context, template, today),
            onExport: () => exportJson(
              context,
              'routine-os-${dateKey(template.from)}.json',
              template.json,
            ),
            onDelete: store.busy
                ? null
                : () => showDialog<void>(
                    context: context,
                    builder: (_) => _DeleteTimetableDialog(
                      store: store,
                      template: template,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _DeleteTimetableDialog extends StatefulWidget {
  const _DeleteTimetableDialog({required this.store, required this.template});

  final RoutineStore store;
  final Timetable template;

  @override
  State<_DeleteTimetableDialog> createState() => _DeleteTimetableDialogState();
}

class _DeleteTimetableDialogState extends State<_DeleteTimetableDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _delete() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.store.deleteTimetable(widget.template);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Routine permanently deleted.')),
      );
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = readableError(error);
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final template = widget.template;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        constraints: const BoxConstraints(maxWidth: 520),
        scrollable: true,
        icon: Icon(AppIcons.triangleAlert, color: scheme.error),
        title: const Text('Delete Routine'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _title(template),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text('Start date: ${displayDate(template.from)}'),
            Text('End date: ${displayDate(template.to)}'),
            Text(_days(template.coveredDays)),
            const SizedBox(height: AppSpace.md),
            const Text(
              'Are you sure you want to delete this routine?\n\nAll associated study blocks, schedules, completion history and analytics data will be permanently deleted.\n\nThis action cannot be undone.',
            ),
            if (_busy)
              const LinearProgressIndicator(
                semanticsLabel: 'Deleting timetable',
              ),
            if (_error != null)
              Semantics(
                liveRegion: true,
                child: Text(_error!, style: TextStyle(color: scheme.error)),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: _busy ? null : _delete,
            child: const Text('Delete Permanently'),
          ),
        ],
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(value, style: theme.textTheme.bodyMedium),
      ],
    );
  }
}

Future<bool?> _showTemplate(
  BuildContext context,
  Timetable template,
  DateTime today, {
  bool preview = false,
}) {
  final store = context.read<RoutineStore>();
  return showDialog<bool>(
    context: context,
    builder: (_) => ChangeNotifierProvider.value(
      value: store,
      child: _TimetableDialog(
        template: template,
        today: today,
        preview: preview,
      ),
    ),
  );
}

class _TimetableDialog extends StatefulWidget {
  const _TimetableDialog({
    required this.template,
    required this.today,
    required this.preview,
  });
  final Timetable template;
  final DateTime today;
  final bool preview;

  @override
  State<_TimetableDialog> createState() => _TimetableDialogState();
}

class _TimetableDialogState extends State<_TimetableDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: importedModes.length,
    vsync: this,
  );

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final format = context.select((RoutineStore store) => store.clockFormat);
    final tabHeight = MediaQuery.textScalerOf(context).scale(34) + 14;
    final template = widget.template;
    final mode = importedModes[_tabs.index];
    final activities = template.routines[mode]!;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 740,
        height: 720,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.preview
                          ? 'Confirm timetable import'
                          : 'View timetable',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context, false),
                    icon: const Icon(AppIcons.close, size: AppIconSize.action),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          _title(template),
                          style: theme.textTheme.titleMedium,
                        ),
                        _StatusBadge(template.statusOn(widget.today)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 16,
                      runSpacing: 8,
                      children: [
                        _Detail('Start date', displayDate(template.from)),
                        _Detail('End date', displayDate(template.to)),
                        _Detail('Covered days', _days(template.coveredDays)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TabBar(
                      controller: _tabs,
                      labelPadding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.xs,
                      ),
                      onTap: (_) => setState(() {}),
                      tabs: [
                        for (final item in importedModes)
                          Tab(
                            height: tabHeight,
                            child: Text(
                              item.label,
                              textAlign: TextAlign.center,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 16,
                      runSpacing: 8,
                      children: [
                        _Detail('Activities', '${activities.length}'),
                        _Detail(
                          'Planned ${_studyLabel(mode)}',
                          formatDuration(_studyMinutes(activities)),
                        ),
                        _Detail(
                          'Total scheduled',
                          formatDuration(
                            activities.fold(
                              0,
                              (total, item) => total + item.minutes,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final wide = constraints.maxWidth >= 510;
                        return Column(
                          children: [
                            if (wide)
                              const _ScheduleRow(
                                slot: 'Time slot',
                                name: 'Activity',
                                duration: 'Duration',
                                header: true,
                              ),
                            for (final activity in activities) ...[
                              const Divider(height: 1),
                              if (wide)
                                _ScheduleRow(
                                  slot: activity.slot(template.from, format),
                                  name: activity.name,
                                  activity: activity,
                                  duration: formatDuration(activity.minutes),
                                )
                              else
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    children: [
                                      CategoryMark(activity),
                                      const SizedBox(width: AppSpace.sm),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              activity.name,
                                              style: theme.textTheme.titleSmall,
                                            ),
                                            Text(
                                              activity.slot(
                                                template.from,
                                                format,
                                              ),
                                              style: theme.textTheme.bodySmall,
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(formatDuration(activity.minutes)),
                                    ],
                                  ),
                                ),
                            ],
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(widget.preview ? 'Back' : 'Close'),
                    ),
                    if (widget.preview)
                      FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Confirm import'),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScheduleRow extends StatelessWidget {
  const _ScheduleRow({
    required this.slot,
    required this.name,
    required this.duration,
    this.header = false,
    this.activity,
  });
  final String slot, name, duration;
  final bool header;
  final Activity? activity;

  @override
  Widget build(BuildContext context) {
    final style = header ? Theme.of(context).textTheme.titleSmall : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(flex: 4, child: Text(slot, style: style)),
          const SizedBox(width: 12),
          Expanded(
            flex: 5,
            child: Row(
              children: [
                if (activity case final item?) ...[
                  CategoryMark(item),
                  const SizedBox(width: AppSpace.sm),
                ],
                Expanded(child: Text(name, style: style)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: Text(duration, textAlign: TextAlign.end, style: style),
          ),
        ],
      ),
    );
  }
}

class _ImportPage extends StatefulWidget {
  const _ImportPage();

  @override
  State<_ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<_ImportPage> {
  final _source = TextEditingController();
  TimetableValidation _validation = TimetableValidation.inspect('');
  Timer? _debounce;
  DateTime? _start, _end;
  String? _issue;
  bool _checking = false, _busy = false, _dateChecking = false;
  int _dateRequest = 0;
  bool _datesVerified = false;
  String? _dateError;
  List<({DateTime from, DateTime to})> _collisions = const [];

  bool get _ready =>
      !_busy &&
      !_checking &&
      !_dateChecking &&
      _datesVerified &&
      _dateError == null &&
      _collisions.isEmpty &&
      _start != null &&
      _end != null &&
      !_end!.isBefore(_start!) &&
      _validation.data != null;

  void _changed(String value) {
    _debounce?.cancel();
    setState(() {
      _issue = null;
      _checking = value.trim().isNotEmpty;
      if (!_checking) _validation = TimetableValidation.inspect('');
    });
    if (!_checking) return;
    _debounce = Timer(const Duration(milliseconds: 300), () {
      setState(() {
        _validation = TimetableValidation.inspect(
          value,
          clockFormat: context.read<RoutineStore>().clockFormat,
        );
        _checking = false;
      });
    });
  }

  Future<void> _pick(bool start) async {
    final today = context.read<RoutineStore>().today;
    final first = start ? DateTime.utc(2000) : _start ?? DateTime.utc(2000);
    final last = start
        ? _end ?? DateTime.utc(2100, 12, 31)
        : DateTime.utc(2100, 12, 31);
    var initial = (start ? _start : _end) ?? today;
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    final chosen = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      currentDate: today,
    );
    if (chosen != null && mounted) {
      setState(() {
        _issue = null;
        if (start) {
          _start = dateOnly(chosen);
        } else {
          _end = dateOnly(chosen);
        }
      });
      await _checkDates();
    }
  }

  Future<bool> _checkDates() async {
    final request = ++_dateRequest;
    final start = _start, end = _end;
    if (start == null || end == null) return false;
    final store = context.read<RoutineStore>();
    setState(() {
      _dateChecking = true;
      _datesVerified = false;
      _dateError = null;
      _collisions = const [];
    });
    try {
      final conflicts = await store.checkTimetableDates(start, end);
      if (!mounted || request != _dateRequest) return false;
      setState(() {
        _collisions = conflicts;
        _datesVerified = true;
      });
      return conflicts.isEmpty;
    } catch (error) {
      if (mounted && request == _dateRequest) {
        setState(
          () => _dateError =
              'Unable to check timetable dates. ${readableError(error)}',
        );
      }
      return false;
    } finally {
      if (mounted && request == _dateRequest) {
        setState(() => _dateChecking = false);
      }
    }
  }

  Future<void> _copySyntax() async {
    try {
      await Clipboard.setData(ClipboardData(text: _syntax));
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('JSON syntax copied.')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not copy JSON syntax.')),
        );
      }
    }
  }

  Future<void> _import() async {
    if (!_ready || context.read<RoutineStore>().busy) return;
    final store = context.read<RoutineStore>();
    final start = _start!, end = _end!;
    setState(() {
      _busy = true;
      _issue = null;
    });
    try {
      final template = Timetable(
        '${dateKey(start)}_${DateTime.now().microsecondsSinceEpoch}',
        start,
        end,
        _validation.data!,
      );
      if (!await _checkDates() || !mounted) return;
      if (await _showTemplate(context, template, store.today, preview: true) !=
              true ||
          !mounted) {
        return;
      }
      if (!await _checkDates() || !mounted) return;
      await store.import(template);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        setState(() => _issue = readableError(error));
        await _checkDates();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Import Timetable'),
        actions: const [ThemeToggle()],
      ),
      body: PagePanel(
        children: [
          Row(
            spacing: AppSpace.md,
            children: [
              Expanded(
                child: _RoutineDateField(
                  label: 'Start date',
                  date: _start,
                  hasError: _collisions.isNotEmpty,
                  onPressed: _busy ? null : () => _pick(true),
                ),
              ),
              Expanded(
                child: _RoutineDateField(
                  label: 'End date',
                  date: _end,
                  hasError: _collisions.isNotEmpty,
                  onPressed: _busy ? null : () => _pick(false),
                ),
              ),
            ],
          ),
          if (_start == null || _end == null)
            const Text('Choose a start and end date. Both dates are included.'),
          if (_dateChecking)
            const LinearProgressIndicator(
              semanticsLabel: 'Checking timetable dates',
            ),
          if (_dateError != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _checkDates,
                child: Text(
                  '$_dateError Retry',
                  style: TextStyle(color: scheme.error),
                ),
              ),
            ),
          if (_collisions.isNotEmpty)
            Panel(
              border: scheme.error,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(AppIcons.calendarX, color: scheme.error),
                  Text(
                    'Timetable overlaps',
                    style: TextStyle(
                      color: scheme.error,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Text(
                    'The selected date range overlaps an existing timetable.',
                  ),
                  Text(
                    'Requested: ${displayDate(_start!)} ? ${displayDate(_end!)}',
                  ),
                  for (final conflict in _collisions) ...[
                    Text(
                      'Existing: ${displayDate(conflict.from)} ? ${displayDate(conflict.to)}',
                    ),
                    Text(
                      'Overlapping dates: ${displayDate(conflict.from.isAfter(_start!) ? conflict.from : _start!)} ? ${displayDate(conflict.to.isBefore(_end!) ? conflict.to : _end!)}',
                    ),
                  ],
                  const Text(
                    'Choose a different date range or delete the existing timetable first.',
                  ),
                  TextButton(
                    onPressed: _dateChecking ? null : _checkDates,
                    child: const Text('Recheck dates'),
                  ),
                ],
              ),
            ),
          _validationCard(),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextButton.icon(
                onPressed: _copySyntax,
                icon: const Icon(AppIcons.copy, size: AppIconSize.action),
                label: const Text('Copy JSON Syntax'),
              ),
              const Text(
                'Example JSON structure. Replace the sample activities with your complete timetable before importing.',
              ),
            ],
          ),
          ImportJsonEditor(
            controller: _source,
            label: 'Combined routine JSON',
            onChanged: _changed,
            readOnly: _busy,
          ),
          if (_issue != null)
            Text(_issue!, style: TextStyle(color: scheme.error)),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              onPressed: _ready ? _import : null,
              child: Text(
                _busy ? 'Preparing timetable…' : 'Validate & Preview',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _validationCard() {
    final empty = _source.text.trim().isEmpty;
    final hasDates = _start != null && _end != null;
    final datesValid = hasDates && !_end!.isBefore(_start!);
    CheckState status(bool? result) => result == null
        ? CheckState.waiting
        : result
        ? CheckState.passed
        : CheckState.failed;
    final syntax = _checking
        ? CheckState.checking
        : status(empty ? null : _validation.syntax == JsonSyntax.valid);
    final details = _checking
        ? List<bool?>.filled(ActivityCheck.values.length, null)
        : _validation.activityChecks;
    return ImportValidationCard(
      title: 'Required routines',
      requirements: [
        for (final mode in importedModes)
          (
            mode.label,
            'Required key: ${mode.key}',
            !empty && _validation.routines[mode]!.state != RoutineCheck.missing,
          ),
      ],
      checks: [
        ('Valid JSON syntax', syntax),
        for (final (index, label) in [
          'Valid routine structure',
          'Unique activity IDs within each routine',
          'Valid activity timings',
        ].indexed)
          (label, status(details[index])),
        ('Valid date range', status(hasDates ? datesValid : null)),
        ('No overlapping activities', status(details[3])),
        ('Complete 24-hour coverage', status(details[4])),
        ('Consistent Sleep start across modes', status(details[5])),
        (
          'No overlapping timetable dates',
          _dateChecking
              ? CheckState.checking
              : status(
                  datesValid && (_datesVerified || _dateError != null)
                      ? _datesVerified && _collisions.isEmpty
                      : null,
                ),
        ),
      ],
      summary: empty
          ? 'Waiting for input'
          : _checking || _dateChecking
          ? 'Validating…'
          : _ready
          ? 'All validation checks passed'
          : _validation.syntax != JsonSyntax.valid
          ? _validation.syntax.label
          : !hasDates && _validation.data != null
          ? 'Choose a start and end date'
          : 'Review the validation checks',
      errors: [
        if (!_checking) ...[
          ?_validation.error,
          for (final mode in importedModes)
            if (_validation.routines[mode]!.error case final error?)
              '${mode.label}: $error',
        ],
      ],
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _source.dispose();
    super.dispose();
  }
}

class _RoutineDateField extends StatefulWidget {
  const _RoutineDateField({
    required this.label,
    required this.date,
    required this.onPressed,
    required this.hasError,
  });

  final String label;
  final DateTime? date;
  final VoidCallback? onPressed;
  final bool hasError;

  @override
  State<_RoutineDateField> createState() => _RoutineDateFieldState();
}

class _RoutineDateFieldState extends State<_RoutineDateField> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final date = widget.date;
    final enabled = widget.onPressed != null;
    const radius = BorderRadius.all(Radius.circular(10));
    final outline = OutlineInputBorder(
      borderRadius: radius,
      gapPadding: AppSpace.xs,
      borderSide: BorderSide(
        color: widget.hasError ? scheme.error : scheme.outlineVariant,
      ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      child: InkWell(
        borderRadius: radius,
        onTap: widget.onPressed,
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: InputDecorator(
          isFocused: _focused && enabled,
          isEmpty: date == null,
          decoration: InputDecoration(
            enabled: enabled,
            labelText: widget.label,
            floatingLabelBehavior: FloatingLabelBehavior.always,
            floatingLabelStyle: theme.textTheme.labelMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
            filled: false,
            contentPadding: const EdgeInsets.all(AppSpace.md),
            border: outline,
            enabledBorder: outline,
            disabledBorder: outline,
            focusedBorder: outline.copyWith(
              borderSide: BorderSide(
                color: widget.hasError ? scheme.error : scheme.primary,
                width: 2,
              ),
            ),
          ),
          child: Row(
            spacing: AppSpace.sm,
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    date == null
                        ? 'Select date'
                        : DateFormat('d MMM yyyy').format(date),
                    maxLines: 1,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: date == null
                          ? scheme.onSurfaceVariant
                          : scheme.onSurface,
                      fontWeight: date == null
                          ? FontWeight.w400
                          : FontWeight.w600,
                    ),
                  ),
                ),
              ),
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(AppSpace.sm),
                ),
                child: Icon(AppIcons.calendar, color: scheme.primary, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
