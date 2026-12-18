import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/performance.dart';
import '../domain/routine.dart';

abstract final class AppIconSize {
  static const inline = 14.0;
  static const status = 16.0;
  static const action = 18.0;
  static const activity = 20.0;
  static const navigation = 24.0;
  static const feature = 32.0;
  static const emptyState = 48.0;
}

abstract final class AppIcons {
  static const home = LucideIcons.layoutDashboard;
  static const calendar = LucideIcons.calendarDays;
  static const roadmap = LucideIcons.map;
  static const analytics = LucideIcons.chartNoAxesCombined;
  static const alarms = LucideIcons.alarmClock;
  static const settings = LucideIcons.settings;
  static const fullStack = LucideIcons.codeXml;
  static const fullStackProject = LucideIcons.folderCode;
  static const dsa = LucideIcons.binary;
  static const gateCs = LucideIcons.graduationCap;
  static const study = LucideIcons.bookOpen;
  static const revision = LucideIcons.bookOpenCheck;
  static const pyqs = LucideIcons.fileQuestion;
  static const practice = LucideIcons.notebookPen;
  static const errorCorrection = LucideIcons.target;
  static const sleep = LucideIcons.moon;
  static const classes = LucideIcons.presentation;
  static const breakTime = LucideIcons.coffee;
  static const freeTime = LucideIcons.armchair;
  static const travel = LucideIcons.busFront;
  static const gaming = LucideIcons.gamepad2;
  static const bathing = LucideIcons.showerHead;
  static const meals = LucideIcons.utensils;
  static const completed = LucideIcons.circleCheck;
  static const upcoming = LucideIcons.clock;
  static const missed = LucideIcons.circleX;
  static const add = LucideIcons.plus;
  static const edit = LucideIcons.pencil;
  static const delete = LucideIcons.trash2;
  static const importFile = LucideIcons.fileUp;
  static const exportFile = LucideIcons.fileDown;
  static const search = LucideIcons.search;
  static const lightMode = LucideIcons.sun;
  static const close = LucideIcons.x;
  static const undo = LucideIcons.undo2;
  static const batteryFull = LucideIcons.batteryFull;
  static const batteryLow = LucideIcons.batteryLow;
  static const batteryMedium = LucideIcons.batteryMedium;
  static const bellRing = LucideIcons.bellRing;
  static const book = LucideIcons.book;
  static const calendarCheck = LucideIcons.calendarCheck;
  static const calendarClock = LucideIcons.calendarClock;
  static const calendarX = LucideIcons.calendarX;
  static const check = LucideIcons.check;
  static const chevronDown = LucideIcons.chevronDown;
  static const chevronLeft = LucideIcons.chevronLeft;
  static const chevronRight = LucideIcons.chevronRight;
  static const circle = LucideIcons.circle;
  static const cloudOff = LucideIcons.cloudOff;
  static const copy = LucideIcons.copy;
  static const database = LucideIcons.database;
  static const equal = LucideIcons.equal;
  static const fileJson = LucideIcons.fileJson;
  static const folder = LucideIcons.folder;
  static const folderOpen = LucideIcons.folderOpen;
  static const list = LucideIcons.list;
  static const lockKeyhole = LucideIcons.lockKeyhole;
  static const logOut = LucideIcons.logOut;
  static const mail = LucideIcons.mail;
  static const package = LucideIcons.package;
  static const packageOpen = LucideIcons.packageOpen;
  static const panelsTopLeft = LucideIcons.panelsTopLeft;
  static const refreshCw = LucideIcons.refreshCw;
  static const rotateCcw = LucideIcons.rotateCcw;
  static const shieldCheck = LucideIcons.shieldCheck;
  static const slidersHorizontal = LucideIcons.slidersHorizontal;
  static const square = LucideIcons.square;
  static const squareCheck = LucideIcons.squareCheck;
  static const triangleAlert = LucideIcons.triangleAlert;
  static const user = LucideIcons.circleUserRound;
  static const libraryRevision = LucideIcons.libraryBig;
  static const mockTest = LucideIcons.clipboardCheck;
  static const timedMockTest = LucideIcons.clipboardList;
  static const timer = LucideIcons.timer;
  static const codingPractice = LucideIcons.terminal;
  static const bath = LucideIcons.bath;
  static const freshenUp = LucideIcons.droplets;
  static const darkMode = sleep;
}

IconData subjectIcon(StudySubject? subject) => switch (subject) {
  StudySubject.fullStack => AppIcons.fullStack,
  StudySubject.fullStackProject => AppIcons.fullStackProject,
  StudySubject.dsa => AppIcons.dsa,
  StudySubject.gateCs => AppIcons.gateCs,
  null => AppIcons.study,
};

StudySubject? activityStudySubject(Activity activity) =>
    studySubject(activity.name) ??
    studySubject(activity.id) ??
    (_gateSubject.hasMatch(_activityWords(activity.name))
        ? StudySubject.gateCs
        : null);

final _gateSubject = RegExp(r'\bgate(?: ?cs)?\b');
final _activitySeparators = RegExp(r'[^a-z0-9]+');
final _errorCorrection = RegExp(r'\b(error correction|weak topics?)\b');
final _pyqs = RegExp(r'\b(pyqs?|previous year questions?)\b');
final _revision = RegExp(r'\b(revision|review)\b');
final _practice = RegExp(r'\bpractice\b');
final _bathing = RegExp(r'\b(bath|bathing|shower|showering)\b');

IconData activityIcon(Activity activity) => switch (activity.category) {
  Category.sleep => AppIcons.sleep,
  Category.class_ => AppIcons.classes,
  Category.break_ => AppIcons.breakTime,
  Category.travel => AppIcons.travel,
  Category.personal => _personalActivityIcon(activity),
  Category.gaming => AppIcons.gaming,
  Category.freeTime => AppIcons.freeTime,
  Category.study || Category.revision => _studyActivityIcon(activity),
};

String _activityWords(String value) =>
    value.toLowerCase().replaceAll(_activitySeparators, ' ').trim();

IconData _personalActivityIcon(Activity activity) {
  final words = _activityWords('${activity.name} ${activity.id}');
  final includesMeal = RegExp(r'\b(dinner|meal|lunch)\b').hasMatch(words);
  if (words.contains('freshen up')) {
    return includesMeal ? AppIcons.meals : AppIcons.freshenUp;
  }
  if (_bathing.hasMatch(words)) {
    return includesMeal ? AppIcons.bath : AppIcons.bathing;
  }
  return AppIcons.meals;
}

IconData _studyActivityIcon(Activity activity) {
  final words = _activityWords('${activity.name} ${activity.id}');
  if (_errorCorrection.hasMatch(words)) return AppIcons.errorCorrection;
  if (_pyqs.hasMatch(words)) return AppIcons.pyqs;
  if (words.contains('subject wise revision')) return AppIcons.libraryRevision;
  if (words.contains('mock test') && words.contains('timed practice')) {
    return AppIcons.timedMockTest;
  }
  if (words.contains('mock test')) return AppIcons.mockTest;
  if (words.contains('timed practice')) return AppIcons.timer;
  if (words.contains('coding practice')) return AppIcons.codingPractice;
  if (_practice.hasMatch(words)) return AppIcons.practice;
  if (activity.category == Category.revision || _revision.hasMatch(words)) {
    return AppIcons.revision;
  }
  return subjectIcon(activityStudySubject(activity));
}
