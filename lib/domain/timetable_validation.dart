import 'dart:convert';

import 'routine.dart';

const importedModes = [Mode.regular, Mode.dayOff, Mode.sunday];

enum JsonSyntax {
  waiting('Waiting for input'),
  incomplete('Incomplete JSON'),
  invalid('Invalid JSON'),
  valid('Valid JSON');

  const JsonSyntax(this.label);
  final String label;
}

enum RoutineCheck { missing, incomplete, valid, invalid }

typedef RoutineValidation = ({RoutineCheck state, int? count, String? error});

class TimetableValidation {
  const TimetableValidation(
    this.syntax,
    this.routines, {
    this.error,
    this.data,
    this.activityChecks = const [null, null, null, null, null, null],
  });

  factory TimetableValidation.inspect(
    String input, {
    ClockFormat clockFormat = ClockFormat.twelveHour,
  }) {
    final source = input.trim();
    final checks = <Mode, RoutineValidation>{
      for (final mode in importedModes)
        mode: (state: RoutineCheck.missing, count: null, error: null),
    };
    if (source.isEmpty) return TimetableValidation(JsonSyntax.waiting, checks);
    final keys = _topLevelKeys(source)
        .map((key) => key == Timetable.legacySundayKey ? Mode.sunday.key : key)
        .toList();
    Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (error) {
      for (final mode in importedModes.where(
        (mode) => keys.contains(mode.key),
      )) {
        checks[mode] = (
          state: RoutineCheck.incomplete,
          count: null,
          error: null,
        );
      }
      final message = error.message.toLowerCase();
      final incomplete =
          error.offset == source.length ||
          message.contains('unexpected end') ||
          message.contains('unterminated');
      return TimetableValidation(
        incomplete ? JsonSyntax.incomplete : JsonSyntax.invalid,
        checks,
        error: incomplete ? null : error.message,
      );
    }

    if (decoded is! Map<String, dynamic>) {
      return TimetableValidation(
        JsonSyntax.valid,
        checks,
        activityChecks: const [false, null, null, null, null, null],
        error:
            'The combined JSON must be an object containing all three routines.',
      );
    }
    final Map<String, dynamic> normalized;
    try {
      normalized = Timetable.normalizeJson(decoded);
    } on FormatException catch (error) {
      return TimetableValidation(
        JsonSyntax.valid,
        checks,
        error: error.message,
      );
    }
    final unsupported = normalized.keys
        .where((key) => importedModes.every((mode) => mode.key != key))
        .join(', ');
    final duplicateKeys = keys.length != keys.toSet().length;
    final outcomes = <Mode, ActivityCheck?>{};
    final parsed = <Mode, List<Activity>>{};
    for (final mode in importedModes) {
      if (!normalized.containsKey(mode.key)) continue;
      final routine = normalized[mode.key];
      final activities = routine is Map ? routine['activities'] : null;
      final count = activities is List ? activities.length : null;
      try {
        parsed[mode] = Timetable.parseRoutine(
          routine,
          clockFormat: clockFormat,
        );
        final repeated = keys.where((key) => key == mode.key).length > 1;
        outcomes[mode] = repeated ? ActivityCheck.structure : null;
        checks[mode] = (
          state: repeated ? RoutineCheck.invalid : RoutineCheck.valid,
          count: count,
          error: repeated ? 'This routine key appears more than once.' : null,
        );
      } on FormatException catch (error) {
        outcomes[mode] = error is ActivityValidationError
            ? error.check
            : ActivityCheck.structure;
        checks[mode] = (
          state: RoutineCheck.invalid,
          count: count,
          error: error.message,
        );
      }
    }
    final complete = checks.values.every(
      (routine) => routine.state == RoutineCheck.valid,
    );
    String? boundaryError;
    if (complete) {
      try {
        Timetable.checkBoundaries(parsed);
      } on FormatException catch (error) {
        boundaryError = error.message;
      }
    }
    bool? result(ActivityCheck check) {
      if (check == ActivityCheck.boundary && boundaryError != null) {
        return false;
      }
      if (check == ActivityCheck.structure &&
          (outcomes.length != importedModes.length ||
              unsupported.isNotEmpty ||
              duplicateKeys)) {
        return false;
      }
      if (outcomes.containsValue(check)) return false;
      if (outcomes.length != importedModes.length ||
          unsupported.isNotEmpty ||
          duplicateKeys) {
        return null;
      }
      final failures = outcomes.values.nonNulls;
      final blocked = switch (check) {
        ActivityCheck.structure => failures.contains(ActivityCheck.timings),
        ActivityCheck.timings => failures.contains(ActivityCheck.structure),
        ActivityCheck.uniqueIds => failures.any(
          (issue) =>
              issue == ActivityCheck.structure ||
              issue == ActivityCheck.timings,
        ),
        ActivityCheck.overlap => failures.any(
          (issue) => issue != ActivityCheck.coverage,
        ),
        ActivityCheck.coverage || ActivityCheck.boundary => failures.isNotEmpty,
      };
      return blocked ? null : true;
    }

    return TimetableValidation(
      JsonSyntax.valid,
      checks,
      activityChecks: [for (final check in ActivityCheck.values) result(check)],
      error: unsupported.isNotEmpty
          ? 'Unsupported routine keys: $unsupported.'
          : duplicateKeys
          ? 'Each routine key must appear once.'
          : boundaryError,
      data:
          complete &&
              unsupported.isEmpty &&
              !duplicateKeys &&
              boundaryError == null
          ? normalized
          : null,
    );
  }

  final List<bool?> activityChecks;
  final JsonSyntax syntax;
  final Map<Mode, RoutineValidation> routines;
  final String? error;
  final Map<String, dynamic>? data;
  int get detected => routines.values
      .where((item) => item.state != RoutineCheck.missing)
      .length;

  static final _token = RegExp(r'"(?:[^"\\]|\\.)*"|[{}\[\]:,]|[^\s]');

  // Only root-level property names count as candidates during typing.
  static List<String> _topLevelKeys(String source) {
    final keys = <String>[];
    if (!source.startsWith('{')) return keys;
    var depth = 0;
    String? previous;
    String? candidate;
    for (final match in _token.allMatches(source)) {
      final token = match[0]!;
      if (token == ':' && candidate != null) {
        try {
          keys.add(jsonDecode(candidate) as String);
        } on FormatException {
          // A malformed key cannot represent a routine.
        }
      }
      candidate =
          depth == 1 &&
              token.startsWith('"') &&
              (previous == '{' || previous == ',')
          ? token
          : null;
      if (token == '{' || token == '[') depth++;
      if (token == '}' || token == ']') depth--;
      previous = token;
    }
    return keys;
  }
}
