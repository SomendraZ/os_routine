import 'dart:convert';
import 'package:intl/intl.dart';

const istOffset = Duration(hours: 5, minutes: 30);
// Used for uncovered dates and timetables saved before boundary detection.
const defaultRoutineStartMinutes = 240;
const routineDayBoundary = Duration(minutes: defaultRoutineStartMinutes);
const _legacyRoutineDayBoundary = Duration(hours: 2);
const reminderLead = Duration(minutes: 5);

DateTime ist(DateTime time) => time.toUtc().add(istOffset);
DateTime dateOnly(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);
DateTime routineDate(
  DateTime now, [
  int startMinutes = defaultRoutineStartMinutes,
]) => dateOnly(ist(now).subtract(Duration(minutes: startMinutes)));

int routineOffset(int clockMinutes, int startMinutes) =>
    (clockMinutes - startMinutes) % Duration.minutesPerDay;

String clockMinutesLabel(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
String dateKey(DateTime date) => DateFormat('yyyy-MM-dd').format(date);

enum ClockFormat {
  twelveHour('12h', '12-hour AM/PM', 'h:mm a'),
  twentyFourHour('24h', '24-hour format', 'HH:mm');

  const ClockFormat(this.key, this.label, this.pattern);
  final String key, label, pattern;
  static ClockFormat fromKey(Object? key) =>
      key == twentyFourHour.key ? twentyFourHour : twelveHour;
}

String clockTime(
  DateTime time, [
  ClockFormat format = ClockFormat.twelveHour,
]) => DateFormat(format.pattern).format(ist(time));
String displayDate(DateTime date) => DateFormat('EEE, d MMM yyyy').format(date);
DateTime dayStart(
  DateTime date, [
  int startMinutes = defaultRoutineStartMinutes,
]) => dateOnly(date).add(Duration(minutes: startMinutes)).subtract(istOffset);

String formatDuration(int minutes) {
  final hours = minutes ~/ 60;
  final remainder = minutes % 60;
  if (hours == 0) return '${remainder}m';
  if (remainder == 0) return '${hours}h';
  return '${hours}h ${remainder}m';
}

enum Mode {
  regular('Regular Day', 'regular'),
  dayOff('Day Off', 'day_off'),
  sunday('Sunday', 'sunday'),
  cheatDay('Cheat Day', 'cheat_day');

  const Mode(this.label, this.key);
  final String label, key;
  static Mode fromKey(String key) =>
      values.firstWhere((mode) => mode.key == key);

  static List<Mode> options(DateTime date) => date.weekday == DateTime.sunday
      ? [sunday, cheatDay]
      : [regular, dayOff, cheatDay];
}

enum Category {
  sleep,
  study,
  revision,
  class_,
  break_,
  travel,
  personal,
  gaming,
  freeTime,
}

enum ActivityStatus {
  completed('Completed'),
  missed('Missed'),
  inProgress('In Progress'),
  upcoming('Upcoming');

  const ActivityStatus(this.label);
  final String label;
}

enum ActivityCheck {
  structure,
  uniqueIds,
  timings,
  overlap,
  coverage,
  boundary,
}

class ActivityValidationError extends FormatException {
  const ActivityValidationError(this.check, String message) : super(message);
  final ActivityCheck check;
}

class Activity {
  const Activity(
    this.id,
    this.name,
    this.start,
    this.end,
    this.category, {
    this.dayStartMinutes = defaultRoutineStartMinutes,
  });
  final int dayStartMinutes;
  final String id, name;
  final int start, end;
  final Category category;
  int get minutes => end - start;
  bool get study => category == Category.study || category == Category.revision;
  DateTime starts(DateTime day) =>
      dayStart(day, dayStartMinutes).add(Duration(minutes: start));
  DateTime ends(DateTime day) =>
      dayStart(day, dayStartMinutes).add(Duration(minutes: end));
  DateTime reminder(DateTime day) => starts(day).subtract(reminderLead);
  String slot(DateTime day, [ClockFormat format = ClockFormat.twelveHour]) =>
      '${clockTime(starts(day), format)} – ${clockTime(ends(day), format)}';

  ActivityStatus status(DateTime day, DateTime now, bool complete) {
    if (complete) return ActivityStatus.completed;
    if (!now.isBefore(ends(day))) return ActivityStatus.missed;
    if (!now.isBefore(starts(day))) return ActivityStatus.inProgress;
    return ActivityStatus.upcoming;
  }

  static int _time(Object? value) {
    if (value is! String ||
        !RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(value)) {
      throw const ActivityValidationError(
        ActivityCheck.timings,
        'Times must use HH:mm (24-hour format).',
      );
    }
    return int.parse(value.substring(0, 2)) * 60 +
        int.parse(value.substring(3));
  }

  factory Activity.parse(Object? value) =>
      Activity._read(value)._normalize(defaultRoutineStartMinutes);

  factory Activity._read(Object? value) {
    if (value is! Map) {
      throw const FormatException('Each activity must be an object.');
    }
    final id = value['id'],
        name = value['name'],
        rawCategory = value['category'];
    if (id is! String || !RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(id)) {
      throw const FormatException(
        'Use lowercase activity IDs such as full_stack.',
      );
    }
    if (name is! String || name.trim().isEmpty || name.length > 120) {
      throw FormatException(
        'Enter an activity name for $id (up to 120 characters).',
      );
    }
    final category = Category.values
        .where(
          (item) =>
              (item == Category.freeTime
                  ? 'free_time'
                  : item.name.replaceFirst(RegExp(r'_$'), '')) ==
              rawCategory,
        )
        .firstOrNull;
    if (category == null) throw FormatException('Invalid category for $id.');
    final rawStart = _time(value['start_time']),
        rawEnd = _time(value['end_time']);
    final crossing = value['crosses_midnight'];
    if ((value.containsKey('crosses_midnight') &&
            (crossing is! bool || crossing != (rawEnd < rawStart))) ||
        rawStart == rawEnd) {
      throw ActivityValidationError(
        ActivityCheck.timings,
        'Invalid duration or crosses_midnight flag for $id.',
      );
    }
    return Activity(id, name.trim(), rawStart, rawEnd, category);
  }

  Activity _normalize(int boundary) {
    final offset = routineOffset(start, boundary);
    final finish = offset + routineOffset(end, start);
    if (finish > Duration.minutesPerDay) {
      throw ActivityValidationError(
        ActivityCheck.timings,
        '$name extends past the routine day boundary.',
      );
    }
    return Activity(
      id,
      name,
      offset,
      finish,
      category,
      dayStartMinutes: boundary,
    );
  }
}

enum TimetableStatus {
  active('Active'),
  upcoming('Upcoming'),
  expired('Expired');

  const TimetableStatus(this.label);
  final String label;
}

class Timetable {
  Timetable(
    this.id,
    this.from,
    this.to,
    Map<String, dynamic> json, {
    this.archived = false,
  }) : json = normalizeJson(json),
       legacy = false,
       routines = validate(json) {
    if (to.isBefore(from)) {
      throw const FormatException('End date must be on or after start date.');
    }
  }
  Timetable._saved(
    this.id,
    this.from,
    this.to,
    Map<String, dynamic> json,
    this.archived,
    int? boundary,
  ) : json = normalizeJson(json),
      legacy = boundary == null,
      routines = boundary == null
          ? _validate(normalizeJson(json), parseSavedRoutine)
          : validate(json) {
    if (to.isBefore(from)) {
      throw const FormatException('End date must be on or after start date.');
    }
  }

  final String id;
  final DateTime from, to;
  final bool archived, legacy;
  final Map<String, dynamic> json;
  final Map<Mode, List<Activity>> routines;
  int get dayStartMinutes => legacy
      ? defaultRoutineStartMinutes
      : routines[Mode.regular]!.first.dayStartMinutes;
  int get coveredDays => to.difference(from).inDays + 1;
  int get activityCount =>
      routines.values.fold(0, (sum, activities) => sum + activities.length);
  TimetableStatus statusOn(DateTime day) {
    if (archived || day.isAfter(to)) return TimetableStatus.expired;
    return day.isBefore(from)
        ? TimetableStatus.upcoming
        : TimetableStatus.active;
  }

  int daysRemainingOn(DateTime day) => statusOn(day) == TimetableStatus.active
      ? to.difference(day).inDays + 1
      : 0;

  bool covers(DateTime day) => !day.isBefore(from) && !day.isAfter(to);
  bool overlaps(Timetable other) =>
      !to.isBefore(other.from) && !from.isAfter(other.to);
  Map<String, dynamic> toJson() => {
    'id': id,
    'start_date': dateKey(from),
    'end_date': dateKey(to),
    'routine_data': json,
    'archived': archived,
    if (!legacy) 'day_start_minutes': dayStartMinutes,
  };
  factory Timetable.fromJson(Map<String, dynamic> json) => Timetable._saved(
    json['id'].toString(),
    DateTime.parse('${json['start_date']}T00:00:00Z'),
    DateTime.parse('${json['end_date']}T00:00:00Z'),
    Map<String, dynamic>.from(json['routine_data'] as Map),
    json['archived'] == true,
    json['day_start_minutes'] as int?,
  );

  static Map<String, dynamic> decode(String source) {
    final json = jsonDecode(source);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Expected a combined JSON object.');
    }
    return normalizeJson(json);
  }

  static const legacySundayKey = 'sunday_revision';

  static Map<String, dynamic> normalizeJson(Map<String, dynamic> json) {
    if (json.containsKey(legacySundayKey) && json.containsKey('sunday')) {
      throw const FormatException(
        'Use either sunday or the legacy Sunday key, not both.',
      );
    }
    final sunday = json['sunday'] ?? json[legacySundayKey];
    if (!json.containsKey(legacySundayKey) &&
        (sunday is! Map || sunday['name'] != 'Sunday Revision')) {
      return json;
    }
    return {
      ...{
        for (final entry in json.entries)
          if (entry.key != legacySundayKey) entry.key: entry.value,
      },
      'sunday': sunday is Map && sunday['name'] == 'Sunday Revision'
          ? {...sunday, 'name': 'Sunday'}
          : sunday,
    };
  }

  static Map<Mode, List<Activity>> validate(Map<String, dynamic> json) {
    final routines = _validate(normalizeJson(json), parseRoutine);
    checkBoundaries(routines);
    return Map.unmodifiable(routines);
  }

  static void checkBoundaries(Map<Mode, List<Activity>> routines) {
    final boundaries = routines.map(
      (mode, activities) => MapEntry(mode, activities.first.dayStartMinutes),
    );
    if (boundaries.values.toSet().length > 1) {
      final starts = boundaries.entries
          .map(
            (entry) => '${entry.key.label} (${clockMinutesLabel(entry.value)})',
          )
          .join(', ');
      throw ActivityValidationError(
        ActivityCheck.boundary,
        'Sleep must start at the same time in every mode. Detected $starts.',
      );
    }
  }

  static Map<Mode, List<Activity>> _validate(
    Map<String, dynamic> json,
    List<Activity> Function(Object?) parse,
  ) {
    final modes = Mode.values.where((mode) => mode != Mode.cheatDay);
    if (json.length != 3 || modes.any((mode) => !json.containsKey(mode.key))) {
      throw const FormatException(
        'Include exactly regular, day_off and sunday.',
      );
    }
    return {for (final mode in modes) mode: parse(json[mode.key])};
  }

  static List<Activity> parseRoutine(
    Object? routine, {
    ClockFormat clockFormat = ClockFormat.twelveHour,
  }) => _parseRoutine(routine, clockFormat);

  static List<Activity> parseSavedRoutine(Object? routine) {
    try {
      return _parseRoutine(
        routine,
        ClockFormat.twelveHour,
        defaultRoutineStartMinutes,
      );
    } on ActivityValidationError catch (error) {
      if (error.check != ActivityCheck.timings) rethrow;
      return _parseRoutine(
        routine,
        ClockFormat.twelveHour,
        _legacyRoutineDayBoundary.inMinutes,
      );
    }
  }

  static List<Activity> _parseRoutine(
    Object? routine,
    ClockFormat clockFormat, [
    int? savedBoundary,
  ]) {
    if (routine is! Map ||
        routine['name'] is! String ||
        (routine['name'] as String).trim().isEmpty) {
      throw const FormatException('Each routine needs a name.');
    }
    final rows = routine['activities'];
    if (rows is! List || rows.isEmpty) {
      throw const FormatException('Each routine needs activities.');
    }
    final rawActivities = <Activity>[];
    for (final (index, row) in rows.indexed) {
      try {
        rawActivities.add(Activity._read(row));
      } on FormatException catch (error) {
        final id = row is Map ? row['id'] : null;
        final label = id is String && id.isNotEmpty ? id : '#${index + 1}';
        throw ActivityValidationError(
          error is ActivityValidationError
              ? error.check
              : ActivityCheck.structure,
          'Activity $label: ${error.message}',
        );
      }
    }
    final ids = <String>{};
    for (final activity in rawActivities) {
      if (!ids.add(activity.id)) {
        throw ActivityValidationError(
          ActivityCheck.uniqueIds,
          'Duplicate activity ID: ${activity.id}.',
        );
      }
    }
    final boundary = savedBoundary ?? _sleepStart(rawActivities);
    final activities = [
      for (final activity in rawActivities) activity._normalize(boundary),
    ];
    activities.sort((a, b) => a.start.compareTo(b.start));
    Activity? previous;
    for (final activity in activities) {
      if (previous != null && activity.start < previous.end) {
        final day = DateTime.utc(2000);
        throw ActivityValidationError(
          ActivityCheck.overlap,
          'Overlapping activities in ${routine['name']}: '
          '${previous.name} (${previous.slot(day, clockFormat)}) overlaps '
          '${activity.name} (${activity.slot(day, clockFormat)}).',
        );
      }
      previous = activity;
    }
    if (savedBoundary == null) {
      var expected = 0;
      for (final activity in activities) {
        if (activity.start != expected) {
          throw ActivityValidationError(
            ActivityCheck.coverage,
            'Missing time before ${activity.name} in ${routine['name']}. Cover the full 24 hours.',
          );
        }
        expected = activity.end;
      }
      if (expected != Duration.minutesPerDay) {
        throw ActivityValidationError(
          ActivityCheck.coverage,
          'Missing time after ${activities.last.name} in ${routine['name']}. Cover the full 24 hours.',
        );
      }
    }
    return List.unmodifiable(activities);
  }

  static int _sleepStart(List<Activity> activities) {
    final sleep = activities.where(
      (activity) => activity.category == Category.sleep,
    );
    if (sleep.isEmpty) {
      throw const ActivityValidationError(
        ActivityCheck.boundary,
        'A Sleep activity is required to automatically determine the routine day start time.',
      );
    }
    if (sleep.length > 1) {
      throw const ActivityValidationError(
        ActivityCheck.boundary,
        'Use the sleep category for the primary Sleep activity only. Change the category of any naps.',
      );
    }
    return sleep.single.start;
  }
}

class RoutineDay {
  const RoutineDay(
    this.date,
    this.mode,
    this.activities, {
    this.id,
    this.generation = 0,
    this.completed = const {},
    this.templateId,
  });
  final DateTime date;
  final Mode mode;
  final List<Activity> activities;
  final String? id, templateId;
  final int generation;
  final Set<String> completed;
  int get count =>
      activities.where((activity) => completed.contains(activity.id)).length;
  double get fraction => activities.isEmpty ? 0 : count / activities.length;
  int get planned => activities
      .where((activity) => activity.study)
      .fold(0, (sum, activity) => sum + activity.minutes);
  int get studied => activities
      .where((activity) => activity.study && completed.contains(activity.id))
      .fold(0, (sum, activity) => sum + activity.minutes);
}
