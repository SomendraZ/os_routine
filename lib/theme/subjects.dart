import 'package:material_ui/material_ui.dart';
import '../domain/performance.dart';
import '../domain/routine.dart';
import 'app_icons.dart';
import 'routine_theme.dart';

Color activityColor(Activity activity, ColorScheme scheme) =>
    switch (activity.category) {
      Category.study || Category.revision => subjectColor(
        activityStudySubject(activity)?.label ?? activity.name,
        scheme,
      ),
      Category.sleep ||
      Category.break_ ||
      Category.freeTime ||
      Category.personal => roseTone(scheme),
      Category.class_ || Category.travel => lavenderTone(scheme),
      Category.gaming => gamingTone(scheme),
    };

Color subjectColor(String subject, ColorScheme scheme) {
  final dark = scheme.brightness == Brightness.dark;
  switch (studySubject(subject)) {
    case StudySubject.fullStack:
      return dark ? const Color(0xFFFF3B30) : const Color(0xFFDC2626);
    case StudySubject.fullStackProject:
      return dark ? const Color(0xFFFFAB00) : const Color(0xFFB45309);
    case StudySubject.dsa:
      return dark ? const Color(0xFF2979FF) : const Color(0xFF1D4ED8);
    case StudySubject.gateCs:
      return dark ? const Color(0xFF22C55E) : const Color(0xFF15803D);
    case null:
      break;
  }
  final palette = dark
      ? const [
          Color(0xFFB58891),
          Color(0xFFA4A77C),
          Color(0xFF7F9DA2),
          Color(0xFFB99085),
          Color(0xFFBAA284),
          Color(0xFF9B9AB6),
        ]
      : const [
          Color(0xFF9D174D),
          Color(0xFF4D7C0F),
          Color(0xFF0E7490),
          Color(0xFF9A3412),
          Color(0xFFA16207),
          Color(0xFF4338CA),
        ];
  final index = subject.toLowerCase().codeUnits.fold(
    0,
    (hash, unit) => (hash * 31 + unit) % palette.length,
  );
  return palette[index];
}
