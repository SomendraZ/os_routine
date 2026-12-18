import 'routine.dart';

class Performance {
  Performance(this.days, this.now, {DateTime? today})
    : today = today ?? routineDate(now);
  final DateTime today;
  final List<RoutineDay> days;
  final DateTime now;
  Iterable<RoutineDay> get scored => days.where(
    (day) =>
        !day.date.isAfter(today) &&
        day.mode != Mode.cheatDay &&
        day.activities.isNotEmpty,
  );
  int get planned => scored.fold(0, (count, day) => count + day.planned);
  int get studied => scored.fold(0, (count, day) => count + day.studied);
  int get completed => scored.fold(0, (count, day) => count + day.count);
  int get scheduled =>
      scored.fold(0, (count, day) => count + day.activities.length);
  double get completion => scheduled == 0 ? 0 : completed / scheduled;
  int get missed => scored.fold(
    0,
    (sum, day) =>
        sum +
        day.activities
            .where(
              (activity) =>
                  activity.status(
                    day.date,
                    now,
                    day.completed.contains(activity.id),
                  ) ==
                  ActivityStatus.missed,
            )
            .length,
  );
  int get studyDays => scored.where((day) => day.studied > 0).length;
  int get studyTargets => scored.where((day) => day.planned > 0).length;
  int get streak {
    var count = 0;
    for (final day in days.reversed) {
      if (day.mode == Mode.cheatDay || day.planned == 0) continue;
      if (day.studied == 0) {
        if (day.date == today) continue;
        break;
      }
      count++;
    }
    return count;
  }

  int modeCount(Mode mode) => days
      .where(
        (day) =>
            day.mode == mode &&
            (day.activities.isNotEmpty || mode == Mode.cheatDay),
      )
      .length;

  int completedCategory(Category category) => scored.fold(
    0,
    (sum, day) =>
        sum +
        day.activities
            .where(
              (activity) =>
                  activity.category == category &&
                  day.completed.contains(activity.id),
            )
            .length,
  );

  Map<StudySubject, ({int planned, int done})> get subjects {
    final totals = <StudySubject, ({int planned, int done})>{};
    for (final day in scored) {
      for (final activity in day.activities.where(
        (activity) => activity.study,
      )) {
        final subject = studySubject(activity.name);
        if (subject == null) continue;
        final previous = totals[subject] ?? (planned: 0, done: 0);
        totals[subject] = (
          planned: previous.planned + activity.minutes,
          done:
              previous.done +
              (day.completed.contains(activity.id) ? activity.minutes : 0),
        );
      }
    }
    return {
      for (final subject in StudySubject.values)
        if (totals[subject] case final total? when total.planned > 0)
          subject: total,
    };
  }
}

enum StudySubject {
  fullStack('Full Stack'),
  fullStackProject('Full Stack Project'),
  dsa('DSA'),
  gateCs('GATE CS');

  const StudySubject(this.label);
  final String label;
}

final _subjectSeparators = RegExp(r'[^a-z0-9]+');

StudySubject? studySubject(String name) {
  final words = name.toLowerCase().replaceAll(_subjectSeparators, ' ').trim();
  final normalized = '$words ';
  if (normalized.startsWith('full stack project ') ||
      normalized.startsWith('fullstack project ')) {
    return StudySubject.fullStackProject;
  }
  if (normalized.startsWith('fullstack ')) return StudySubject.fullStack;
  if (normalized.startsWith('gatecs ')) return StudySubject.gateCs;
  return StudySubject.values
      .where(
        (subject) => normalized.startsWith('${subject.label.toLowerCase()} '),
      )
      .firstOrNull;
}
