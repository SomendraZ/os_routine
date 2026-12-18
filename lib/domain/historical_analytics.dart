import 'daily_block_analytics.dart';

class HistoricalAnalytics {
  HistoricalAnalytics(this.days, DateTime today) {
    DateTime? previous;
    for (final day in days) {
      if (previous != null && day.date.difference(previous).inDays != 1) {
        hasGaps = true;
      }
      previous = day.date;
      total += day.total;
      for (final entry in day.subjects.entries) {
        subjects.update(
          entry.key,
          (counts) => counts + entry.value,
          ifAbsent: () => entry.value,
        );
      }
    }
    if (previous != null && previous.isBefore(today)) {
      hasGaps = true;
    }
  }

  final List<DailyBlockAnalytics> days;
  final subjects = <String, StudyBlockCounts>{};
  StudyBlockCounts total = const StudyBlockCounts();
  bool hasGaps = false;
}

const _subjectOrder = ['Full Stack', 'DSA', 'GATE CS', 'Full Stack Project'];

List<MapEntry<String, StudyBlockCounts>> scheduledSubjects(
  Map<String, StudyBlockCounts> subjects,
) => [
  for (final label in {..._subjectOrder, ...subjects.keys})
    if (subjects[label] case final counts? when counts.planned > 0)
      MapEntry(label, counts),
];

String blockPercentage(StudyBlockCounts counts) {
  if (counts.planned == 0) return 'N/A';
  final percent = counts.fraction * 100;
  return '${percent.toStringAsFixed(percent == percent.round() ? 0 : 2)}%';
}
