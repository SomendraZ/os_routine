import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../theme/app_icons.dart';
import '../data/repository.dart';
import '../domain/routine.dart';
import '../services/reminders.dart';
import '../state/routine_store.dart';
import '../state/roadmap_store.dart';
import '../state/application_sync.dart';
import 'progress_export.dart';
import 'auth.dart';
import 'dashboard.dart';
import 'routine_manager.dart';
import 'roadmap_manager.dart';
import '../theme/brand.dart';
import '../theme/routine_theme.dart';

Future<void> _save(
  BuildContext context,
  RoutineStore store,
  Json changes,
) async {
  try {
    await store.updateSettings(changes);
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(readableError(error))));
    }
  }
}

class AlarmsPage extends StatelessWidget {
  const AlarmsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoutineStore>();
    final planned = alarmTimeline(store);
    final today = store.day(store.today);
    final canEditPreferences = store.enabled && !store.busy;
    return PagePanel(
      scrollKey: 'alarms',
      maxWidth: 760,
      children: [
        const PageHeading('Alarms', subtitle: 'Activity reminder settings'),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Reminder settings',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Activity reminders'),
                subtitle: Text(
                  '${formatDuration(reminderLead.inMinutes)} before each activity',
                ),
                value: store.enabled,
                onChanged: store.busy
                    ? null
                    : (value) => _save(context, store, {
                        'notifications_enabled': value,
                      }),
              ),
              const Divider(height: 1),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Sound'),
                value: store.sound,
                onChanged: !canEditPreferences
                    ? null
                    : (value) =>
                          _save(context, store, {'sound_enabled': value}),
              ),
              const Divider(height: 1),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Vibration'),
                value: store.vibration,
                onChanged: !canEditPreferences
                    ? null
                    : (value) =>
                          _save(context, store, {'vibration_enabled': value}),
              ),
            ],
          ),
        ),
        Text('Alarm timeline', style: Theme.of(context).textTheme.titleLarge),
        Text(displayDate(today.date)),
        if (planned.isEmpty)
          Panel(
            child: Text(
              store.enabled
                  ? 'No reminders in this routine cycle.'
                  : 'Activity reminders are off.',
            ),
          )
        else
          Panel(
            child: Column(
              children: [
                for (final (index, item) in planned.indexed) ...[
                  if (index != 0) const Divider(height: AppSpace.lg),
                  Row(
                    children: [
                      CategoryMark(item.activity),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              clockTime(item.time, store.clockFormat),
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontFeatures: numberFeatures),
                            ),
                            Text(item.activity.name),
                            Text(
                              'Starts at ${clockTime(item.activity.starts(item.date), store.clockFormat)}'
                              '${item.date != today.date ? " · Next Day" : ""}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Semantics(
                        label: 'Reminder for ${item.activity.name}',
                        child: Switch(
                          value: store.reminderEnabled(item.activity.id),
                          onChanged: !canEditPreferences
                              ? null
                              : (value) => _save(context, store, {
                                  'activity_reminders': {
                                    item.activity.id: value,
                                  },
                                }),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

String _initials(String? name) {
  final parts = (name ?? '')
      .trim()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty);
  return parts.isEmpty
      ? '?'
      : parts.take(2).map((part) => part.characters.first).join().toUpperCase();
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.user,
    required this.auth,
    required this.onAlarms,
  });
  final User? user;
  final GoTrueClient? auth;
  final VoidCallback onAlarms;

  Future<void> _editProfile(BuildContext context, String? initialName) async {
    final form = GlobalKey<FormState>();
    var name = initialName ?? '';
    var saving = false;
    String? issue;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => PopScope(
          canPop: !saving,
          child: AlertDialog(
            title: const Text('Edit profile'),
            content: Form(
              key: form,
              child: TextFormField(
                autofocus: true,
                initialValue: name,
                maxLength: 120,
                readOnly: saving,
                decoration: InputDecoration(
                  labelText: 'Full name',
                  helperText: user?.email,
                  errorText: issue,
                ),
                validator: (value) =>
                    value!.trim().isEmpty ? 'Enter your name.' : null,
                onChanged: (value) => name = value,
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (!form.currentState!.validate()) return;
                        setState(() {
                          saving = true;
                          issue = null;
                        });
                        try {
                          await auth!.updateUser(
                            UserAttributes(data: {'full_name': name.trim()}),
                          );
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
                child: Text(saving ? 'Saving…' : 'Save'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoutineStore>();
    final accountName = user?.userMetadata?['full_name']?.toString();
    return PagePanel(
      scrollKey: 'settings',
      maxWidth: 760,
      children: [
        const PageHeading(
          'Settings',
          subtitle: 'Manage your preferences and app settings.',
        ),
        _SettingsSection('Account', [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
              foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
              child: Text(
                _initials(
                  accountName ?? (store.demo ? 'Somendra' : user?.email),
                ),
              ),
            ),
            title: Text(
              accountName?.trim().isNotEmpty == true
                  ? accountName!
                  : store.demo
                  ? 'Somendra · Demo profile'
                  : 'Profile',
            ),
            subtitle: Text(user?.email ?? 'Local demo account'),
            trailing: auth == null
                ? null
                : const Icon(AppIcons.edit, size: AppIconSize.action),
            onTap: auth == null
                ? null
                : () => _editProfile(context, accountName),
          ),
          if (auth != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(AppIcons.logOut),
              title: const Text('Log out'),
              onTap: () async {
                try {
                  await auth!.signOut(scope: SignOutScope.local);
                } catch (error) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(readableError(error))),
                    );
                  }
                }
              },
            ),
        ]),
        _SettingsSection('Appearance', [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Dark Mode'),
            value: !store.light,
            onChanged: (value) async {
              try {
                await context.read<Future<void> Function(bool)>()(value);
              } catch (error) {
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(readableError(error))));
                }
              }
            },
          ),
        ]),
        const _SettingsSection('Permissions', [_Permissions()]),
        _SettingsSection('Preferences', [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(AppIcons.alarms),
            title: const Text('Notification settings'),
            trailing: const Icon(AppIcons.chevronRight),
            onTap: onAlarms,
          ),
          _TimeFormatRow(store: store),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(AppIcons.calendarClock),
            title: const Text('Routine day'),
            subtitle: Text(
              'Starts at ${clockTime(dayStart(store.today, store.activeDayStartMinutes), store.clockFormat)}',
            ),
          ),
        ]),
        _SettingsSection('Data management', [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(AppIcons.panelsTopLeft),
            title: const Text('Routine Manager'),
            subtitle: const Text('Manage and import timetables'),
            trailing: const Icon(AppIcons.chevronRight),
            onTap: () => openManager(context),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(AppIcons.roadmap),
            title: const Text('Roadmap Manager'),
            subtitle: const Text('Manage and import study roadmaps.'),
            trailing: const Icon(AppIcons.chevronRight),
            onTap: () => openRoadmapManager(context),
          ),
          const _SynchronizationRow(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(AppIcons.exportFile),
            title: const Text('Export progress data'),
            onTap: () => openProgressExport(
              context,
              ApplicationSync(store, context.read<RoadmapStore>()),
            ),
          ),
        ]),
        const ListTile(
          contentPadding: EdgeInsets.zero,
          leading: BrandMark(),
          title: Text('RoutineOS'),
          subtitle: Text('Version 1.0.0 \u00b7 Personal productivity OS'),
        ),
      ],
    );
  }
}

class _TimeFormatRow extends StatelessWidget {
  const _TimeFormatRow({required this.store});
  final RoutineStore store;

  @override
  Widget build(BuildContext context) {
    final selector = SegmentedButton<ClockFormat>(
      showSelectedIcon: false,
      style: const ButtonStyle(
        padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
        visualDensity: VisualDensity.compact,
      ),
      segments: [
        for (final format in ClockFormat.values)
          ButtonSegment(
            value: format,
            label: Text(format.key),
            tooltip: format.label,
          ),
      ],
      selected: {store.clockFormat},
      onSelectionChanged: store.cacheError
          ? null
          : (selection) async {
              try {
                await store.setClockFormat(selection.single);
              } catch (error) {
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(readableError(error))));
                }
              }
            },
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final inline =
            constraints.maxWidth >= 230 &&
            MediaQuery.textScalerOf(context).scale(14) <= 19;
        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(AppIcons.upcoming),
          title: const Text('Time format'),
          subtitle: inline
              ? Text(store.clockFormat.label)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Text(store.clockFormat.label), selector],
                ),
          trailing: inline ? selector : null,
        );
      },
    );
  }
}

class _SynchronizationRow extends StatefulWidget {
  const _SynchronizationRow();

  @override
  State<_SynchronizationRow> createState() => _SynchronizationRowState();
}

class _SynchronizationRowState extends State<_SynchronizationRow> {
  bool _refreshing = false;

  Future<void> _refresh(ApplicationSync sync) async {
    if (_refreshing || sync.syncing) return;
    setState(() => _refreshing = true);
    try {
      await sync.refresh();
      if (!mounted) return;
      final result = sync.status;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result == 'Synced'
                ? 'Routine and Roadmap data are synced.'
                : 'Synchronization: $result. Tap Synchronization for details.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final routine = context.watch<RoutineStore>();
    final roadmap = context.watch<RoadmapStore>();
    final sync = ApplicationSync(routine, roadmap);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(AppIcons.refreshCw),
      title: const Text('Synchronization'),
      subtitle: Text(sync.status),
      onTap: () => showDialog<void>(
        context: context,
        builder: (dialog) => ListenableBuilder(
          listenable: Listenable.merge([routine, roadmap]),
          builder: (_, _) => AlertDialog(
            title: const Text('Synchronization'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Text('Routine data: ${sync.routineStatus}'),
                Text('Roadmap data: ${sync.roadmapStatus}'),
                if (sync.pending > 0) Text('Pending changes: ${sync.pending}'),
                if (sync.lastSuccessful case final stamp?)
                  Text(
                    'Last successful synchronization: ${displayDate(ist(stamp))}, ${clockTime(stamp, routine.clockFormat)} IST',
                  ),
                if (routine.syncError ??
                        (routine.cacheError ? routine.issue : null)
                    case final message?)
                  Text(message),
                if (roadmap.syncError ??
                        (roadmap.cacheError ? roadmap.issue : null)
                    case final message?)
                  Text(message),
                if (routine.conflictCount + roadmap.conflictCount > 0)
                  Text(
                    '${routine.conflictCount + roadmap.conflictCount} changes could not be applied. Export progress data to review them.',
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
      trailing: routine.demo
          ? null
          : IconButton(
              tooltip: 'Refresh sync',
              onPressed: _refreshing || sync.syncing
                  ? null
                  : () => _refresh(sync),
              icon: _refreshing || sync.syncing
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(AppIcons.refreshCw),
            ),
    );
  }
}

class _Permissions extends StatefulWidget {
  const _Permissions();

  @override
  State<_Permissions> createState() => _PermissionsState();
}

class _PermissionsState extends State<_Permissions> {
  bool _sending = false;
  bool _requesting = false;

  void _feedback(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _sendTest(Reminders reminders, RoutineStore store) async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      final message = await reminders.sendTest(store);
      if (mounted) _feedback(message ?? 'Test notification sent.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _request(
    Reminders reminders,
    RoutineStore store, {
    required bool exactAlarm,
  }) async {
    if (_requesting) return;
    setState(() => _requesting = true);
    try {
      final message = await reminders.request(store, exactAlarm: exactAlarm);
      if (mounted && message != null) _feedback(message);
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!Reminders.android) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppSpace.lg),
        child: Text(
          'Phone reminders are scheduled on Android. Your preferences sync when you use a Supabase account.',
        ),
      );
    }
    final store = context.watch<RoutineStore>();
    final reminders = context.watch<Reminders>();
    final scheme = Theme.of(context).colorScheme;
    final success = successText(scheme);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PermissionRow(
          title: 'Notifications',
          granted: reminders.allowed,
          grantedLabel: 'Granted',
          deniedHelp: 'Allow notifications for RoutineOS in Android Settings.',
          onRequest: _requesting
              ? null
              : () => _request(reminders, store, exactAlarm: false),
        ),
        const Divider(height: 1),
        _PermissionRow(
          title: 'Alarms & reminders',
          granted: reminders.exact,
          grantedLabel: 'Allowed',
          deniedHelp:
              'Android may deliver reminders late. For exact timing, enable Alarms & reminders under Special app access.',
          onRequest: _requesting
              ? null
              : () => _request(reminders, store, exactAlarm: true),
        ),
        if (reminders.allowed == true && reminders.exact == true) ...[
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
            child: Row(
              children: [
                Icon(
                  AppIcons.completed,
                  color: success,
                  size: AppIconSize.status,
                ),
                const SizedBox(width: AppSpace.sm),
                Expanded(
                  child: Text(
                    'All notification permissions granted',
                    style: TextStyle(color: success),
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton.icon(
                      onPressed: _sending || !store.enabled
                          ? null
                          : () => _sendTest(reminders, store),
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.primary,
                        backgroundColor: scheme.primary.withValues(alpha: 0.12),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.md,
                          vertical: AppSpace.sm,
                        ),
                        minimumSize: const Size(0, 32),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: _sending
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(
                              AppIcons.bellRing,
                              size: AppIconSize.status,
                            ),
                      label: Text(_sending ? 'Sending' : 'Send test'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        for (final message in [
          reminders.permissionError,
          reminders.initializationError,
          reminders.schedulingError,
        ])
          if (message != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.md),
              child: Text(message, style: TextStyle(color: scheme.error)),
            ),
      ],
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.title,
    required this.granted,
    required this.grantedLabel,
    required this.deniedHelp,
    required this.onRequest,
  });

  final String title;
  final bool? granted;
  final String grantedLabel;
  final String deniedHelp;
  final VoidCallback? onRequest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tone = switch (granted) {
      true => successText(scheme),
      false => warningText(scheme),
      null => scheme.onSurfaceVariant,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
              const SizedBox(width: AppSpace.sm),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.sm,
                    vertical: AppSpace.xs,
                  ),
                  child: Text(switch (granted) {
                    true => grantedLabel,
                    false => 'Denied',
                    null => 'Unconfirmed',
                  }, style: theme.textTheme.labelMedium?.copyWith(color: tone)),
                ),
              ),
            ],
          ),
          if (granted == false) ...[
            const SizedBox(height: AppSpace.sm),
            Text(deniedHelp, style: theme.textTheme.bodySmall),
            TextButton(
              onPressed: onRequest,
              child: Text('Request ${title.toLowerCase()}'),
            ),
          ],
        ],
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection(this.title, this.children);
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Column(
    key: ValueKey(title),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(title, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: AppSpace.sm),
      Panel(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
        child: Column(
          children: [
            for (final (index, child) in children.indexed) ...[
              if (index != 0) const Divider(height: 1),
              child,
            ],
          ],
        ),
      ),
    ],
  );
}
