import 'dart:convert';
import 'dart:math';

import '../data/repository.dart';

const roadmapTracks = {
  'full_stack': 'Full Stack',
  'full_stack_project': 'Full Stack Project',
  'dsa': 'DSA',
  'gate_cs': 'GATE CS',
};
const roadmapTypes = ['subject', 'chapter', 'topic', 'subtopic'];

enum Understanding {
  weak(2, 'Weak'),
  average(3, 'Average'),
  strong(4, 'Strong');

  const Understanding(this.code, this.label);
  final int code;
  final String label;
}

final _roadmapJsonToken = RegExp(r'"(?:[^"\\]|\\.)*"|[{}\[\]:,]|[^\s]');

/// Detects track IDs from complete entries typed so far in a partial document.
Set<String> detectRoadmapTracks(String source) {
  if (source.length > RoadmapDefinition.maxBytes) return {};
  final tracks = <String>{};
  var depth = 0;
  String? container;
  String? beforePrevious;
  String? previous;
  for (final match in _roadmapJsonToken.allMatches(source)) {
    final token = match[0]!;
    if (depth == 1 &&
        beforePrevious == '"tracks"' &&
        previous == ':' &&
        (token == '[' || token == '{')) {
      container = token;
    }
    final arrayId =
        container == '[' &&
        depth == 3 &&
        beforePrevious == '"id"' &&
        previous == ':';
    final mapKey =
        container == '{' &&
        depth == 2 &&
        token == ':' &&
        (beforePrevious == '{' || beforePrevious == ',');
    final candidate = arrayId
        ? token
        : mapKey
        ? previous
        : null;
    if (candidate != null && candidate.startsWith('"')) {
      try {
        final id = jsonDecode(candidate);
        if (id is String && roadmapTracks.containsKey(id)) tracks.add(id);
      } on FormatException {
        // An unfinished or invalid string does not identify a track.
      }
    }
    if (token == '{' || token == '[') depth++;
    if (token == '}' || token == ']') {
      depth--;
      if (depth == 1) container = null;
    }
    beforePrevious = previous;
    previous = token;
  }
  return tracks;
}

String roadmapUuid() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

Json roadmapObject(Object? value, String location) {
  if (value is! Map) throw FormatException('$location must be an object.');
  return Map<String, dynamic>.from(value);
}

class RoadmapNode {
  RoadmapNode(this.data)
    : children = [
        for (final child in data['children'] as List? ?? [])
          RoadmapNode(roadmapObject(child, 'Node')),
      ];

  final Json data;
  final List<RoadmapNode> children;
  String get id => data['id'] as String;
  String get name => data['name'] as String;
  String get type => data['type'] as String;
  bool get leaf => children.isEmpty && (type == 'topic' || type == 'subtopic');
  bool applies(String capability) => switch (capability) {
    'python' || 'cpp' =>
      (data['implementation_languages'] as List? ?? []).contains(capability),
    _ => data[capability] == true,
  };

  Iterable<RoadmapNode> get descendants sync* {
    yield this;
    for (final child in children) {
      yield* child.descendants;
    }
  }
}

enum RoadmapCheck { hierarchy, uniqueIds, topicStructure }

class RoadmapValidationError extends FormatException {
  const RoadmapValidationError(this.check, String message) : super(message);
  final RoadmapCheck check;
}

class RoadmapDefinition {
  RoadmapDefinition._(this.data)
    : tracks = {
        for (final track in data['tracks'] as List)
          track['id'] as String: RoadmapNode({
            ...roadmapObject(track, 'Track'),
            'type': 'track',
          }),
      };

  final Json data;
  final Map<String, RoadmapNode> tracks;
  String get title => data['title'] as String;
  late final List<RoadmapNode> nodes = List.unmodifiable(
    tracks.values.expand((track) => track.descendants.skip(1)),
  );
  late final Map<String, RoadmapNode> leaves = Map.unmodifiable({
    for (final node in nodes.where((node) => node.leaf)) node.id: node,
  });

  static const maxBytes = 1024 * 1024;
  static const maxNodes = 5000;
  static const maxDepth = 12;

  factory RoadmapDefinition.parse(String source) {
    return RoadmapDefinition.validate(roadmapObject(decode(source), 'Roadmap'));
  }

  static Object? decode(String source) {
    if (source.length > maxBytes || utf8.encode(source).length > maxBytes) {
      throw const FormatException('Roadmap JSON must be at most 1 MB.');
    }
    // Bound the JSON nesting before decoding deeply malformed inputs.
    var depth = 0;
    var quoted = false;
    var escaped = false;
    for (final char in source.codeUnits) {
      if (quoted) {
        if (escaped) {
          escaped = false;
        } else if (char == 92) {
          escaped = true;
        } else if (char == 34) {
          quoted = false;
        }
      } else if (char == 34) {
        quoted = true;
      } else if (char == 123 || char == 91) {
        if (++depth > 40) {
          throw const FormatException('JSON nesting is too deep.');
        }
      } else if (char == 125 || char == 93) {
        depth--;
      }
    }
    return jsonDecode(source);
  }

  factory RoadmapDefinition.validate(Json input) {
    final version = input['schema_version'];
    if (version != 1 && version != 2) {
      throw const FormatException('Use roadmap schema_version 1 or 2.');
    }
    final title = _name(
      input['title'] ?? (version == 1 ? input['name'] : null),
      'Roadmap title',
    );
    final tracks = <String, Json>{};
    final ids = {...roadmapTracks.keys};
    var count = 0;
    Json visit(
      Object? value,
      String track,
      String parent,
      int depth, [
      String? inferred,
    ]) {
      if (depth > maxDepth || ++count > maxNodes) {
        throw const FormatException(
          'Use at most 5,000 nodes and 12 nested levels.',
        );
      }
      final Json node;
      final String name;
      try {
        node = roadmapObject(value, 'Node');
        name = _name(
          node['name'] ?? (version == 1 ? node['title'] : null),
          'Node name',
        );
      } on FormatException catch (error) {
        throw RoadmapValidationError(
          RoadmapCheck.topicStructure,
          error.message,
        );
      }
      final id = node['id'];
      if (id is! String ||
          !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,119}$').hasMatch(id)) {
        throw RoadmapValidationError(
          RoadmapCheck.topicStructure,
          'Invalid stable ID for "$name".',
        );
      }
      if (!ids.add(id)) {
        throw RoadmapValidationError(
          RoadmapCheck.uniqueIds,
          'Duplicate ID "$id".',
        );
      }
      final type = node['type'] ?? inferred;
      final typeIndex = roadmapTypes.indexOf(type.toString());
      final parentIndex = roadmapTypes.indexOf(parent);
      if (typeIndex < 0 ||
          (parent == 'track' && typeIndex != 0) ||
          (parent != 'track' && typeIndex < 1) ||
          (parent != 'track' &&
              typeIndex <= parentIndex &&
              !(type == 'subtopic' && parent == 'subtopic'))) {
        throw FormatException('Invalid hierarchy at "$name".');
      }
      final children = [
        for (final (child, hint) in _children(node, version, type as String))
          visit(child, track, type, depth + 1, hint),
      ];
      if (children.isEmpty && (type == 'subject' || type == 'chapter')) {
        throw FormatException('"$name" must contain at least one topic.');
      }
      final Json metadata;
      try {
        metadata = _metadata(node, name);
      } on FormatException catch (error) {
        throw RoadmapValidationError(
          RoadmapCheck.topicStructure,
          error.message,
        );
      }
      const practice = ['practical', 'problems', 'pyqs'];
      for (final key in practice) {
        if (node.containsKey(key) && node[key] is! bool) {
          throw RoadmapValidationError(
            RoadmapCheck.topicStructure,
            'Invalid "$key" metadata for "$name".',
          );
        }
      }
      final languages = node['implementation_languages'] ?? [];
      if (languages is! List ||
          languages.any((value) => value != 'python' && value != 'cpp') ||
          languages.toSet().length != languages.length ||
          (languages.isNotEmpty && track != 'dsa') ||
          (children.isNotEmpty &&
              (languages.isNotEmpty ||
                  practice.any((key) => node[key] == true))) ||
          (node['practical'] == true &&
              track != 'full_stack' &&
              track != 'full_stack_project') ||
          (node['problems'] == true && track != 'dsa') ||
          (node['pyqs'] == true && track != 'gate_cs')) {
        throw RoadmapValidationError(
          RoadmapCheck.topicStructure,
          'Invalid practice metadata for "$name".',
        );
      }
      return {
        'id': id,
        'type': type,
        'name': name,
        ...metadata,
        if (languages.isNotEmpty)
          'implementation_languages': [
            'python',
            'cpp',
          ].where(languages.contains).toList(),
        for (final key in practice)
          if (node[key] == true) key: true,
        if (children.isNotEmpty) 'children': children,
      };
    }

    final inputTracks = input['tracks'];
    final rows = inputTracks is Map && version == 1
        ? [
            for (final entry in inputTracks.entries)
              {'id': entry.key, ...roadmapObject(entry.value, 'Track')},
          ]
        : _list(inputTracks, 'Tracks');
    for (final value in rows) {
      final track = roadmapObject(value, 'Track');
      final id = track['id'];
      if (id is! String ||
          !roadmapTracks.containsKey(id) ||
          tracks.containsKey(id)) {
        throw RoadmapValidationError(
          id is String && tracks.containsKey(id)
              ? RoadmapCheck.uniqueIds
              : RoadmapCheck.hierarchy,
          'Invalid or duplicate track ID "$id".',
        );
      }
      final name = track['name'] ?? (version == 1 ? track['title'] : null);
      if (name != roadmapTracks[id]) {
        throw FormatException(
          'The "$id" track must be named "${roadmapTracks[id]}".',
        );
      }
      final rows = _children(track, version, 'track');
      // Legacy tracks may list topics without a subject wrapper.
      String? legacyType((Object?, String?) row) =>
          (row.$1 is Map ? (row.$1 as Map)['type']?.toString() : null) ??
          row.$2;
      final children = <Object?>[];
      if (version == 1 && rows.any((row) => legacyType(row) != 'subject')) {
        children.addAll(
          rows
              .where((row) => legacyType(row) == 'subject')
              .map((row) => row.$1),
        );
        children.add({
          'id': '${id}_legacy_subject',
          'name': name,
          'type': 'subject',
          'children': [
            for (final row in rows.where((row) => legacyType(row) != 'subject'))
              {
                ...roadmapObject(row.$1, 'Legacy topic'),
                'type': legacyType(row) ?? 'topic',
              },
          ],
        });
      } else {
        children.addAll(rows.map((row) => row.$1));
      }
      tracks[id] = {
        'id': id,
        'name': name,
        ..._metadata(track, name as String),
        for (final key in ['target_date', 'revision_start_date'])
          if (track[key] != null) key: _date(track[key], key),
        'children': [
          for (final child in children)
            visit(child, id, 'track', 1, version == 1 ? 'subject' : null),
        ],
      };
    }
    for (final entry in roadmapTracks.entries) {
      if (!tracks.containsKey(entry.key)) {
        throw FormatException('Missing ${entry.value} track.');
      }
    }
    return RoadmapDefinition._({
      'schema_version': 2,
      'title': title,
      'tracks': [for (final id in roadmapTracks.keys) tracks[id]!],
    });
  }
}

List _list(Object? value, String location) {
  if (value is! List) throw FormatException('$location must be an array.');
  return value;
}

List<(Object?, String?)> _children(Json node, Object? version, String type) {
  const legacy = {
    'subjects': 'subject',
    'chapters': 'chapter',
    'topics': 'topic',
    'subtopics': 'subtopic',
  };
  if (version == 2 && legacy.keys.any(node.containsKey)) {
    throw const FormatException(
      'Use children arrays for the version 2 hierarchy.',
    );
  }
  return [
    if (node.containsKey('children'))
      for (final child in _list(node['children'], 'Children'))
        (
          child,
          version == 1
              ? switch (type) {
                  'track' => 'subject',
                  'subject' || 'chapter' => 'topic',
                  _ => 'subtopic',
                }
              : null,
        ),
    if (version == 1)
      for (final entry in legacy.entries)
        if (node.containsKey(entry.key))
          for (final child in _list(node[entry.key], entry.key))
            (child, entry.value),
  ];
}

String _name(Object? value, String label) {
  if (value is! String || value.trim().isEmpty || value.length > 160) {
    throw FormatException('$label must contain 1 to 160 characters.');
  }
  return value.trim();
}

String _date(Object? value, String field) {
  final parsed = value is String ? DateTime.tryParse(value) : null;
  if (value is! String ||
      !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
      parsed == null ||
      parsed.toIso8601String().split('T').first != value ||
      parsed.year < 1) {
    throw FormatException('Invalid $field. Use YYYY-MM-DD.');
  }
  return value;
}

Json _metadata(Json node, String name) {
  final description = node['description'];
  if (description != null &&
      (description is! String || description.length > 4000)) {
    throw FormatException('Invalid description for "$name".');
  }
  final resources = node['resources'] == null
      ? []
      : _list(node['resources'], 'Resources');
  if (resources.length > 20 ||
      resources.any(
        (item) => item is! String || item.trim().isEmpty || item.length > 1000,
      )) {
    throw FormatException('Invalid resources for "$name".');
  }
  return {
    'description': ?description,
    if (resources.isNotEmpty) 'resources': resources,
  };
}

class TopicProgress {
  const TopicProgress(this.data);
  final Json data;
  int get learning => data['learning'] as int? ?? 0;
  int get understanding => data['understanding'] as int? ?? 0;
  int get revision => data['revision'] as int? ?? 0;
  bool get completed => learning == 2;
  Understanding? get rating => switch (completed ? understanding : 0) {
    1 || 2 => Understanding.weak,
    3 => Understanding.average,
    4 || 5 => Understanding.strong,
    _ => null,
  };
  bool get needsRevision => revision == 1 || revision == 2;
  String? get token => data['token'] as String?;
  bool checked(String field) => data[field] == true;
  int count(String field) => data[field] as int? ?? 0;

  Json get values => {
    'learning': learning,
    'understanding': understanding,
    'revision': revision,
    for (final key in ['python', 'cpp', 'practical']) key: checked(key),
    for (final key in ['problems', 'pyqs']) key: count(key),
  };

  static Json validateBackup(Object? value) {
    final data = roadmapObject(value, 'Topic progress');
    final progress = TopicProgress(data);
    for (final (key, max) in [
      ('learning', 2),
      ('understanding', 5),
      ('revision', 3),
      ('problems', 2147483647),
      ('pyqs', 2147483647),
    ]) {
      final number = data[key];
      if (number is! int || number < 0 || number > max) {
        throw FormatException('Invalid "$key" in the progress backup.');
      }
    }
    for (final key in ['python', 'cpp', 'practical']) {
      if (data[key] is! bool) {
        throw FormatException('Invalid "$key" in the progress backup.');
      }
    }
    return {...progress.values, if (!progress.completed) 'understanding': 0};
  }
}

typedef RoadmapTotals = ({int completed, int total});

RoadmapTotals roadmapTotals(
  Iterable<RoadmapNode> nodes,
  TopicProgress Function(String) progress,
) {
  final leaves = {for (final node in nodes.where((node) => node.leaf)) node.id};
  return (
    completed: leaves.where((id) => progress(id).completed).length,
    total: leaves.length,
  );
}

enum RoadmapFilter {
  all('All'),
  completed('Completed'),
  remaining('Remaining'),
  weak('Weak'),
  average('Average'),
  strong('Strong'),
  needsRevision('Needs revision');

  const RoadmapFilter(this.label);
  final String label;

  bool matches(TopicProgress progress) => switch (this) {
    all => true,
    completed => progress.completed,
    remaining => !progress.completed,
    weak => progress.rating == Understanding.weak,
    average => progress.rating == Understanding.average,
    strong => progress.rating == Understanding.strong,
    needsRevision => progress.needsRevision,
  };
}

class RoadmapBranch {
  const RoadmapBranch(
    this.node,
    this.children,
    this.totals,
    this.levels,
    this.containerDepth,
  );
  final RoadmapNode node;
  final List<RoadmapBranch> children;
  final RoadmapTotals totals;
  final Map<String, RoadmapTotals> levels;
  final int containerDepth;

  bool get completed => totals.total > 0 && totals.completed == totals.total;

  String get completionLabel => [
    for (final type in ['chapter', 'topic', 'subtopic'])
      if (levels[type] case final count?)
        '${count.completed}/${count.total} $type${count.total == 1 ? '' : 's'}',
  ].join(' · ');

  static List<RoadmapBranch> build(
    List<RoadmapNode> nodes,
    TopicProgress Function(String) progress, {
    String query = '',
    RoadmapFilter filter = RoadmapFilter.all,
  }) {
    final search = query.trim().toLowerCase();
    final unfiltered = search.isEmpty && filter == RoadmapFilter.all;

    (RoadmapBranch, bool) visit(RoadmapNode node, bool ancestorMatches) {
      final matched =
          ancestorMatches || node.name.toLowerCase().contains(search);
      if (node.leaf) {
        final state = progress(node.id);
        return (
          RoadmapBranch(
            node,
            const [],
            (completed: state.completed ? 1 : 0, total: 1),
            const {},
            0,
          ),
          matched && filter.matches(state),
        );
      }

      final visible = <RoadmapBranch>[];
      final levels = <String, RoadmapTotals>{};
      var completed = 0;
      var total = 0;
      var deepestChild = 0;
      void add(String type, RoadmapTotals count) {
        final previous = levels[type];
        levels[type] = (
          completed: (previous?.completed ?? 0) + count.completed,
          total: (previous?.total ?? 0) + count.total,
        );
      }

      for (final child in node.children) {
        final (branch, shown) = visit(child, matched);
        if (shown) visible.add(branch);
        if (branch.containerDepth > deepestChild) {
          deepestChild = branch.containerDepth;
        }
        completed += branch.totals.completed;
        total += branch.totals.total;
        add(child.type, (completed: branch.completed ? 1 : 0, total: 1));
        branch.levels.forEach(add);
      }
      return (
        RoadmapBranch(
          node,
          visible,
          (completed: completed, total: total),
          levels,
          deepestChild + 1,
        ),
        unfiltered || visible.isNotEmpty,
      );
    }

    return [
      for (final node in nodes)
        if (visit(node, search.isEmpty) case (final branch, true)) branch,
    ];
  }
}
