import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:routine_os/domain/routine.dart';
import 'package:routine_os/theme/subjects.dart';

void main() {
  test('activity identities share the specified colors in both themes', () {
    const cases = [
      ('Full Stack Revision', Category.revision, 0xFFFF3B30, 0xFFDC2626),
      ('DSA Practice', Category.study, 0xFF2979FF, 0xFF1D4ED8),
      ('GATE CS PYQs', Category.revision, 0xFF22C55E, 0xFF15803D),
      ('Full Stack Project', Category.study, 0xFFFFAB00, 0xFFB45309),
      ('UpGrad Classes', Category.class_, 0xFFA78BFA, 0xFF7C3AED),
      ('Travel Back', Category.travel, 0xFFA78BFA, 0xFF7C3AED),
      ('Sleep', Category.sleep, 0xFFF472B6, 0xFFBE185D),
      ('Break', Category.break_, 0xFFF472B6, 0xFFBE185D),
      ('Free Time', Category.freeTime, 0xFFF472B6, 0xFFBE185D),
      ('Freshen Up & Meal', Category.personal, 0xFFF472B6, 0xFFBE185D),
      ('Gaming', Category.gaming, 0xFFE879F9, 0xFFA21CAF),
    ];
    for (final (name, category, dark, light) in cases) {
      final activity = Activity('id', name, 0, 30, category);
      expect(
        activityColor(activity, const ColorScheme.dark()),
        Color(dark),
        reason: name,
      );
      expect(
        activityColor(activity, const ColorScheme.light()),
        Color(light),
        reason: name,
      );
    }
  });
}
