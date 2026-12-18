import 'package:flutter_test/flutter_test.dart';
import 'package:routine_os/domain/daily_block_analytics.dart';
import 'package:routine_os/domain/routine.dart';

void main() {
  final day = DateTime.utc(2026, 12, 16);

  test(
    'counts scheduled learning once and groups a new subject by block name',
    () {
      final activities = [
        const Activity('a', 'Full Stack - Block 1', 0, 120, Category.study),
        const Activity('b', 'Full Stack - Block 2', 120, 210, Category.study),
        const Activity('c', 'Databases-Block 1', 210, 300, Category.study),
        const Activity('d', 'databases - Block 2', 300, 360, Category.study),
        const Activity('e', 'DSA', 360, 450, Category.study),
        const Activity('revision', 'GATE CS', 450, 480, Category.revision),
        const Activity(
          'full_stack_pyqs',
          'Full Stack',
          480,
          500,
          Category.study,
        ),
        const Activity('practice', 'DSA Practice', 500, 520, Category.study),
        for (final category in Category.values.where(
          (category) =>
              category != Category.study && category != Category.revision,
        ))
          Activity(
            category.name,
            'Class or personal activity',
            520,
            600,
            category,
          ),
      ];
      final now = dayStart(day).add(const Duration(minutes: 270));
      final result = DailyBlockAnalytics(
        RoutineDay(day, Mode.dayOff, activities, completed: {'a', 'revision'}),
        now,
        today: day,
      );
      expect(result.total.planned, 5);
      expect(result.total.completed, 1);
      expect(result.total.missed, 1);
      expect(result.total.percent, 20);
      expect(result.subjects.keys, ['Full Stack', 'Databases', 'DSA']);
      expect(result.subjects['Full Stack']!.planned, 2);
      expect(result.subjects['Full Stack']!.completed, 1);
      expect(result.subjects['Full Stack']!.missed, 1);
      expect(result.subjects['Databases']!.planned, 2);
      expect(result.subjects['Databases']!.missed, 0);
      expect(result.subjects['DSA']!.missed, 0);
    },
  );

  test(
    'uses the real overnight end and handles future, complete and empty days',
    () {
      final night = Activity(
        'night',
        'GATE CS',
        900,
        1200,
        Category.study,
        dayStartMinutes: 360,
      );
      final scheduled = RoutineDay(day, Mode.regular, [night]);
      final end = night.ends(day);
      expect(routineDate(end, 360), day);
      expect(DailyBlockAnalytics(scheduled, end, today: day).total.missed, 1);
      expect(
        DailyBlockAnalytics(
          scheduled,
          end.subtract(const Duration(minutes: 1)),
          today: day,
        ).total.missed,
        0,
      );
      expect(
        DailyBlockAnalytics(
          scheduled,
          end,
          today: day.subtract(const Duration(days: 1)),
        ).total.missed,
        0,
      );
      final future = DailyBlockAnalytics(
        scheduled,
        dayStart(day),
        today: day.subtract(const Duration(days: 1)),
      );
      expect(future.total.planned, 1);
      expect(future.total.percent, 0);
      final completed = DailyBlockAnalytics(
        RoutineDay(day, Mode.regular, [night], completed: {'night'}),
        end,
        today: day,
      );
      expect(completed.total.percent, 100);
      expect(completed.total.missed, 0);
      final empty = DailyBlockAnalytics(
        RoutineDay(day, Mode.cheatDay, []),
        end,
        today: day,
      );
      expect(empty.total.percent, 0);
      expect(empty.subjects, isEmpty);
    },
  );
}
