import 'performance.dart' show studySubject;
import 'routine.dart';

class StudyBlockCounts {
  const StudyBlockCounts({
    this.planned = 0,
    this.completed = 0,
    this.missed = 0,
  });

  final int planned, completed, missed;
  double get fraction => planned == 0 ? 0 : completed / planned;
  int get percent => (fraction * 100).round();

  StudyBlockCounts operator +(StudyBlockCounts other) => StudyBlockCounts(
    planned: planned + other.planned,
    completed: completed + other.completed,
    missed: missed + other.missed,
  );
}

class DailyBlockAnalytics {
  DailyBlockAnalytics(
    RoutineDay day,
    DateTime now, {
    required DateTime today,
    int? startMinutes,
  }) : date = day.date,
       endsAt = dayStart(
         day.date,
         startMinutes ??
             day.activities.firstOrNull?.dayStartMinutes ??
             defaultRoutineStartMinutes,
       ).add(const Duration(days: 1)),
       subjects = _countSubjects(day, now, today);

  final DateTime date, endsAt;
  final Map<String, StudyBlockCounts> subjects;
  late final total = subjects.values.fold(
    const StudyBlockCounts(),
    (sum, counts) => sum + counts,
  );

  static final _dedicatedSession = RegExp(
    r'\b(?:revision|pyqs?|practice|mock[ _-]+tests?|weak[ _-]+topics|error[ _-]+correction)\b',
    caseSensitive: false,
  );
  static final _blockSuffix = RegExp(
    r'\s*(?:[-\u2013\u2014:|]\s*)?\b(?:study\s+)?block\s*#?\s*\d+\s*$',
    caseSensitive: false,
  );
  static final _studySuffix = RegExp(r'\s+study$', caseSensitive: false);

  static Map<String, StudyBlockCounts> _countSubjects(
    RoutineDay day,
    DateTime now,
    DateTime today,
  ) {
    if (day.mode == Mode.cheatDay) return const {};
    final labels = <String, String>{};
    final subjects = <String, StudyBlockCounts>{};
    final future = day.date.isAfter(today);
    for (final activity in day.activities) {
      // Timetable categories identify learning. Legacy session names and IDs
      // also distinguish dedicated practice, revision and PYQ sessions.
      if (activity.category != Category.study ||
          _dedicatedSession.hasMatch(activity.name) ||
          _dedicatedSession.hasMatch(activity.id.replaceAll('_', ' '))) {
        continue;
      }
      final name = activity.name
          .replaceFirst(_blockSuffix, '')
          .replaceFirst(_studySuffix, '')
          .trim();
      final subject =
          studySubject(name)?.label ?? (name.isEmpty ? activity.name : name);
      final label = labels.putIfAbsent(subject.toLowerCase(), () => subject);
      final completed = !future && day.completed.contains(activity.id);
      final missed =
          !future &&
          activity.status(day.date, now, completed) == ActivityStatus.missed;
      final block = StudyBlockCounts(
        planned: 1,
        completed: completed ? 1 : 0,
        missed: missed ? 1 : 0,
      );
      subjects[label] = (subjects[label] ?? const StudyBlockCounts()) + block;
    }
    return Map.unmodifiable(subjects);
  }
}
