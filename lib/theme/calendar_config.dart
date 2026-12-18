import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_calendar/table_calendar.dart';

const calendarWeekStart = StartingDayOfWeek.monday;
const calendarLocalizations = _CalendarLocalizationsDelegate();

class _CalendarLocalizations extends DefaultMaterialLocalizations {
  const _CalendarLocalizations();

  @override
  int get firstDayOfWeekIndex => DateTime.monday;
}

class _CalendarLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _CalendarLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      DefaultMaterialLocalizations.delegate.isSupported(locale);

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      SynchronousFuture(const _CalendarLocalizations());

  @override
  bool shouldReload(_CalendarLocalizationsDelegate old) => false;
}
