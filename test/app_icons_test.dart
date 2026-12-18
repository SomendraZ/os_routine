import 'package:flutter_test/flutter_test.dart';
import 'package:routine_os/domain/routine.dart';
import 'package:routine_os/features/roadmap.dart';
import 'package:routine_os/theme/app_icons.dart';

void main() {
  test('imported activity names and IDs select the matching icon', () {
    const cases = [
      ('id', 'Full Stack Development', Category.study, AppIcons.fullStack),
      ('id', 'Full Stack Project', Category.study, AppIcons.fullStackProject),
      ('dsa', 'Algorithms', Category.study, AppIcons.dsa),
      ('id', 'GATE CS', Category.study, AppIcons.gateCs),
      (
        'id',
        'Complete GATE Syllabus Revision',
        Category.revision,
        AppIcons.revision,
      ),
      ('id', 'GATE CS PYQs', Category.revision, AppIcons.pyqs),
      ('id', 'Subject-wise Practice', Category.study, AppIcons.practice),
      (
        'id',
        'Weak Topics & Error Correction',
        Category.revision,
        AppIcons.errorCorrection,
      ),
      ('id', 'Bathing & Dinner', Category.personal, AppIcons.bath),
      ('id', 'Freshen Up', Category.personal, AppIcons.freshenUp),
      ('id', 'Freshen Up & Meal', Category.personal, AppIcons.meals),
      ('id', 'Dinner', Category.personal, AppIcons.meals),
      ('id', 'UpGrad Classes', Category.class_, AppIcons.classes),
      ('id', 'Travel to UpGrad', Category.travel, AppIcons.travel),
      ('id', 'Independent reading', Category.study, AppIcons.study),
      ('id', 'Recap', Category.revision, AppIcons.revision),
    ];
    for (final (id, name, category, expected) in cases) {
      expect(
        activityIcon(Activity(id, name, 0, 30, category)),
        expected,
        reason: name,
      );
    }
  });

  test('roadmap tracks use the same icons as timetable subjects', () {
    const tracks = [
      ('full_stack', 'Full Stack Development'),
      ('full_stack_project', 'Full Stack Project'),
      ('dsa', 'DSA'),
      ('gate_cs', 'GATE CS'),
    ];
    for (final (id, name) in tracks) {
      expect(
        roadmapTrackIcon(id),
        activityIcon(Activity(id, name, 0, 30, Category.study)),
      );
    }
  });
}
