import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme/app_icons.dart';
import '../domain/roadmap.dart';
import '../state/roadmap_store.dart';
import '../theme/routine_theme.dart';
import 'dashboard.dart';
import 'management_widgets.dart';
import 'roadmap.dart';
import 'routine_manager.dart';
import 'syllabus_tree.dart';

String roadmapError(Object error) => switch (error) {
  FormatException() => error.message,
  StateError() => error.message.toString(),
  PostgrestException() when error.code == 'PGRST202' =>
    'Roadmap sync is unavailable. Apply the Study Roadmaps migration to your Supabase project.',
  PostgrestException() => error.message,
  _ =>
    'The roadmap operation failed. Check your connection or device storage and try again.',
};

Future<void> openRoadmapManager(BuildContext context) {
  final store = context.read<RoadmapStore>();
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ChangeNotifierProvider.value(
        value: store,
        child: const RoadmapManager(),
      ),
    ),
  );
}

void _notice(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

class RoadmapManager extends StatelessWidget {
  const RoadmapManager({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoadmapStore>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Roadmap Manager'),
        actions: const [ThemeToggle()],
      ),
      body: PagePanel(
        children: [
          const PageHeading(
            'Study roadmaps',
            subtitle: 'Manage and import study roadmaps.',
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              onPressed: store.loading || store.managing
                  ? null
                  : () => _openEditor(context),
              icon: const Icon(AppIcons.importFile, size: AppIconSize.action),
              label: const Text('Import Roadmap'),
            ),
          ),
          if (store.loading)
            const Center(child: CircularProgressIndicator())
          else if (store.books.isEmpty)
            const Panel(child: Text('No roadmap configured.')),
          for (final book in store.books) _BookCard(book: book),
        ],
      ),
    );
  }
}

Future<void> _openEditor(BuildContext context) {
  final store = context.read<RoadmapStore>();
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ChangeNotifierProvider.value(
        value: store,
        child: const _RoadmapEditor(),
      ),
    ),
  );
}

List<(String, String)> _metadata(RoadmapDefinition definition) => [
  ('Tracks', '${definition.tracks.length}'),
  (
    'Subjects',
    '${definition.nodes.where((node) => node.type == 'subject').length}',
  ),
  ('Learning tasks', '${definition.leaves.length}'),
];

class _BookCard extends StatelessWidget {
  const _BookCard({required this.book});
  final RoadmapBook book;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoadmapStore>();
    final definition = book.definition;
    final theme = Theme.of(context);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            definition.title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          ManagerMetadata(_metadata(definition)),
          const Divider(),
          for (final entry in definition.tracks.entries)
            ManagerSummaryRow(
              entry.value.name,
              '${entry.value.descendants.where((node) => node.leaf).length} learning tasks',
              roadmapTrackIcon(entry.key),
              roadmapTrackColor(entry.key, theme.colorScheme),
            ),
          const Divider(),
          ManagerActions(
            viewLabel: 'View Roadmap',
            onView: () => showDialog<void>(
              context: context,
              builder: (_) => ChangeNotifierProvider.value(
                value: store,
                child: _ViewRoadmap(book),
              ),
            ),
            onExport: () =>
                exportJson(context, 'study-roadmap.json', definition.data),
            onDelete: store.managing ? null : () => _delete(context, store),
          ),
        ],
      ),
    );
  }

  Future<void> _delete(BuildContext context, RoadmapStore store) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Delete Roadmap?'),
        scrollable: true,
        content: Text(
          '“${book.definition.title}” and its associated learning progress will be permanently deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialog).colorScheme.error,
              foregroundColor: Theme.of(dialog).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Delete Roadmap'),
          ),
        ],
      ),
    );
    if (!context.mounted || confirmed != true || store.managing) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await store.saveDefinition(null, current: book);
      messenger.showSnackBar(const SnackBar(content: Text('Roadmap deleted.')));
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(roadmapError(error))));
    }
  }
}

class _ViewRoadmap extends StatefulWidget {
  const _ViewRoadmap(this.book);
  final RoadmapBook book;

  @override
  State<_ViewRoadmap> createState() => _ViewRoadmapState();
}

class _ViewRoadmapState extends State<_ViewRoadmap> {
  String _track = roadmapTracks.keys.first;
  final _expanded = <String>{};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final store = context.watch<RoadmapStore>();
    final book = store.book(widget.book.id) ?? widget.book;
    final definition = book.definition;
    final track = definition.tracks[_track]!;
    final rows = SyllabusRow.visible(
      RoadmapBranch.build(track.children, (id) => store.topic(book, id)),
      (node) => _expanded.contains(node.id),
    );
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
                      'View Roadmap',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close dialog',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(AppIcons.close, size: AppIconSize.action),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                itemCount: rows.length + 1,
                itemBuilder: (_, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 10,
                      children: [
                        Text(
                          definition.title,
                          style: theme.textTheme.titleMedium,
                        ),
                        ManagerMetadata(_metadata(definition)),
                        CourseSelector(
                          selected: _track,
                          onSelected: (id) => setState(() => _track = id),
                        ),
                        ?_details(track),
                        if (rows.isEmpty)
                          const Text('This track has no imported topics.'),
                      ],
                    );
                  }
                  final row = rows[index - 1];
                  final node = row.branch.node;
                  final details = _details(node);
                  final expandable =
                      node.children.isNotEmpty || details != null;
                  return SyllabusTile(
                    key: ValueKey(node.id),
                    row: row,
                    details: details,
                    onTap: expandable
                        ? () => setState(() {
                            if (!_expanded.remove(node.id)) {
                              _expanded.add(node.id);
                            }
                          })
                        : null,
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget? _details(RoadmapNode node) {
    final entries = <String>[
      if (node.data['description'] case final String description) description,
      for (final resource in node.data['resources'] as List? ?? [])
        resource as String,
      if (node.data['target_date'] case final String date) 'Target date: $date',
      if (node.data['revision_start_date'] case final String date)
        'Revision starts: $date',
      if (node.applies('python')) 'Python implementation',
      if (node.applies('cpp')) 'C++ implementation',
      if (node.applies('practical')) 'Practical implementation',
      if (node.applies('problems')) 'Problem solving',
      if (node.applies('pyqs')) 'Previous-year questions',
    ];
    if (entries.isEmpty) {
      return null;
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final entry in entries) SelectableText(entry)],
      ),
    );
  }
}

final _syntax = const JsonEncoder.withIndent('  ').convert({
  'schema_version': 2,
  'title': 'Study roadmap example',
  'tracks': [
    for (final track in roadmapTracks.entries)
      {
        'id': track.key,
        'name': track.value,
        if (track.key == 'gate_cs') 'revision_start_date': '2027-01-16',
        'children': [
          {
            'id': '${track.key}_subject',
            'type': 'subject',
            'name': 'Example subject',
            'children': [
              {
                'id': '${track.key}_topic',
                'type': 'topic',
                'name': 'Example topic',
                if (track.key == 'dsa')
                  'implementation_languages': ['python', 'cpp'],
              },
            ],
          },
        ],
      },
  ],
});

class _RoadmapEditor extends StatefulWidget {
  const _RoadmapEditor();

  @override
  State<_RoadmapEditor> createState() => _RoadmapEditorState();
}

class _RoadmapEditorState extends State<_RoadmapEditor> {
  final _controller = TextEditingController();
  Timer? _debounce;
  _RoadmapValidation? _validation;
  bool _checking = false;
  bool _busy = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _changed(String text) {
    _debounce?.cancel();
    setState(() {
      _checking = text.trim().isNotEmpty;
      if (!_checking) _validation = null;
    });
    if (_checking) {
      _debounce = Timer(const Duration(milliseconds: 280), () {
        setState(() {
          _validation = _RoadmapValidation(text);
          _checking = false;
        });
      });
    }
  }

  Future<void> _copySyntax() async {
    try {
      await Clipboard.setData(ClipboardData(text: _syntax));
      if (mounted) _notice(context, 'JSON syntax copied.');
    } catch (_) {
      if (mounted) _notice(context, 'Could not copy JSON syntax.');
    }
  }

  Future<void> _preview() async {
    if (_busy || _checking || _validation?.definition == null) return;
    final source = _controller.text;
    final store = context.read<RoadmapStore>();
    setState(() => _busy = true);
    try {
      final definition = RoadmapDefinition.parse(source);
      final approved = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Confirm roadmap import'),
          scrollable: true,
          content: SizedBox(
            width: 480,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                Text(definition.title),
                ManagerMetadata(_metadata(definition)),
                for (final name in roadmapTracks.values) Text(name),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Import Roadmap'),
            ),
          ],
        ),
      );
      if (!mounted || approved != true) return;
      await store.saveDefinition(RoadmapDefinition.parse(source));
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) _notice(context, roadmapError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _validation;
    final syntax = _checking
        ? CheckState.checking
        : result?.syntax ?? CheckState.waiting;
    CheckState check(RoadmapCheck item) => _checking
        ? CheckState.waiting
        : result?.definition != null
        ? CheckState.passed
        : result?.failed == item
        ? CheckState.failed
        : CheckState.waiting;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Import Roadmap'),
          actions: const [ThemeToggle()],
        ),
        body: PagePanel(
          children: [
            const Text(
              'Paste your roadmap JSON below. Include all four required tracks.',
            ),
            ImportValidationCard(
              title: 'Required roadmap tracks',
              requirements: [
                for (final entry in roadmapTracks.entries)
                  (
                    entry.value,
                    'Required ID: ${entry.key}',
                    result?.tracks.contains(entry.key) ?? false,
                  ),
              ],
              checks: [
                ('Valid JSON syntax', syntax),
                (
                  'Supported schema version',
                  _checking
                      ? CheckState.waiting
                      : result?.schema ?? CheckState.waiting,
                ),
                ('Valid hierarchy', check(RoadmapCheck.hierarchy)),
                ('Unique node IDs', check(RoadmapCheck.uniqueIds)),
                ('Valid topic structure', check(RoadmapCheck.topicStructure)),
              ],
              summary: _checking
                  ? 'Validating…'
                  : result == null
                  ? 'Waiting for input'
                  : result.definition != null
                  ? 'All validation checks passed'
                  : 'Review the validation checks',
              errors: [if (!_checking && result?.error != null) result!.error!],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextButton.icon(
                  onPressed: _copySyntax,
                  icon: const Icon(AppIcons.copy, size: AppIconSize.action),
                  label: const Text('Copy JSON Syntax'),
                ),
                const Text(
                  'Replace the example subjects and topics with your complete roadmap. Use stable, unique IDs.',
                ),
              ],
            ),
            ImportJsonEditor(
              controller: _controller,
              label: 'Roadmap JSON',
              onChanged: _changed,
              readOnly: _busy,
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton(
                onPressed: _busy || _checking || result?.definition == null
                    ? null
                    : _preview,
                child: Text(
                  _busy ? 'Preparing roadmap…' : 'Validate & Preview',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoadmapValidation {
  _RoadmapValidation(String source) {
    Object? root;
    try {
      root = RoadmapDefinition.decode(source);
      syntax = CheckState.passed;
    } on FormatException catch (issue) {
      syntax = CheckState.failed;
      tracks.addAll(detectRoadmapTracks(source));
      error = issue.message;
      return;
    }
    try {
      final data = roadmapObject(root, 'Roadmap');
      final rawTracks = data['tracks'];
      if (rawTracks is List) {
        tracks.addAll(
          rawTracks
              .whereType<Map>()
              .map((track) => track['id'])
              .whereType<String>(),
        );
      } else if (rawTracks is Map && data['schema_version'] == 1) {
        for (final entry in rawTracks.entries) {
          final value = entry.value;
          if (value is Map) {
            final id = value['id'] ?? entry.key;
            if (id is String) tracks.add(id);
          }
        }
      }
      final version = data['schema_version'];
      schema = version == 1 || version == 2
          ? CheckState.passed
          : CheckState.failed;
      definition = RoadmapDefinition.validate(data);
    } on FormatException catch (issue) {
      error = issue.message;
      if (schema != CheckState.failed) {
        failed = issue is RoadmapValidationError
            ? issue.check
            : RoadmapCheck.hierarchy;
      }
    }
  }

  final tracks = <String>{};
  CheckState syntax = CheckState.waiting;
  CheckState schema = CheckState.waiting;
  RoadmapCheck? failed;
  String? error;
  RoadmapDefinition? definition;
}
