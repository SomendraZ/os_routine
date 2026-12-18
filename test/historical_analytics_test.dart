import 'package:flutter_test/flutter_test.dart';
import 'package:routine_os/domain/daily_block_analytics.dart';
import 'package:routine_os/domain/historical_analytics.dart';
import 'package:routine_os/domain/routine.dart';

void main() {
  final first = DateTime.utc(2026, 12, 29);
  DateTime date(int offset) => first.add(Duration(days: offset));

  DailyBlockAnalytics record(
    int offset,
    int planned,
    int completed,
    DateTime now,
  ) {
    final day = RoutineDay(
      date(offset),
      planned == 0 ? Mode.cheatDay : Mode.regular,
      [
        for (var index = 0; index < planned; index++)
          Activity(
            'block-$index',
            'Full Stack Project',
            index * 60,
            (index + 1) * 60,
            Category.study,
            dayStartMinutes: 360,
          ),
      ],
      completed: {
        for (var index = 0; index < completed; index++) 'block-$index',
      },
    );
    return DailyBlockAnalytics(day, now, today: routineDate(now, 360));
  }

  test('weights completion across study and recorded non-study days', () {
    final now = dayStart(date(3), 360).add(const Duration(minutes: 75));
    final days = [
      record(0, 1, 1, now),
      record(1, 0, 0, now),
      record(2, 2, 2, now),
      record(3, 3, 0, now),
    ];
    final analytics = HistoricalAnalytics(days, date(3));
    expect(analytics.days.map((day) => day.date), [
      date(0),
      date(1),
      date(2),
      date(3),
    ]);
    expect(analytics.total.planned, 6);
    expect(analytics.total.completed, 3);
    expect(analytics.total.missed, 1);
    expect(blockPercentage(analytics.total), '50%');
    expect(blockPercentage(days[1].total), 'N/A');
    expect(analytics.subjects.keys, ['Full Stack Project']);
  });

  test('unknown dates remain gaps and contribute no missed blocks', () {
    final now = dayStart(date(4), 360);
    final analytics = HistoricalAnalytics([
      record(0, 1, 1, now),
      record(2, 2, 2, now),
      record(3, 3, 1, now),
      record(4, 1, 0, now),
    ], date(4));
    expect(analytics.hasGaps, isTrue);
    expect(analytics.total.missed, 2);
  });

  test('scheduled subjects stay in canonical order with zero completions', () {
    const labels = ['Full Stack', 'DSA', 'GATE CS', 'Full Stack Project'];
    for (var count = 0; count <= labels.length; count++) {
      final subjects = {
        for (final (index, label) in labels.indexed.toList().reversed)
          label: StudyBlockCounts(planned: index < count ? 10000 : 0),
      };
      final rows = scheduledSubjects(subjects);
      expect(rows.map((row) => row.key), labels.take(count));
      expect(rows.every((row) => row.value.completed == 0), isTrue);
    }
  });
}
