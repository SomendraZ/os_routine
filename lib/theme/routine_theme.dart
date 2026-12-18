import 'package:provider/provider.dart';
import 'package:material_ui/material_ui.dart';
import 'app_icons.dart';

class AppSpace {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const radius = 14.0;
}

const _dark = Color(0xFF141618);
const _cream = Color(0xFFFAF9F5);
const _emeraldLight = Color(0xFF047857);
const _emeraldDark = Color(0xFF34D399);
const numberFeatures = [FontFeature.tabularFigures()];

bool _isDark(ColorScheme scheme) => scheme.brightness == Brightness.dark;

Color successText(ColorScheme scheme) =>
    _isDark(scheme) ? const Color(0xFF22C55E) : const Color(0xFF15803D);
Color warningText(ColorScheme scheme) =>
    _isDark(scheme) ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
Color infoTone(ColorScheme scheme) =>
    _isDark(scheme) ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);
Color infoText(ColorScheme scheme) => infoTone(scheme);
Color lavenderTone(ColorScheme scheme) =>
    _isDark(scheme) ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED);
Color roseTone(ColorScheme scheme) =>
    _isDark(scheme) ? const Color(0xFFF472B6) : const Color(0xFFBE185D);

Color gamingTone(ColorScheme scheme) =>
    _isDark(scheme) ? const Color(0xFFE879F9) : const Color(0xFFA21CAF);

class RoutineChartTheme extends ThemeExtension<RoutineChartTheme> {
  const RoutineChartTheme({required this.planned, required this.completed});

  final Color planned;
  final Color completed;

  @override
  RoutineChartTheme copyWith({Color? planned, Color? completed}) =>
      RoutineChartTheme(
        planned: planned ?? this.planned,
        completed: completed ?? this.completed,
      );

  @override
  RoutineChartTheme lerp(RoutineChartTheme? other, double t) => other == null
      ? this
      : RoutineChartTheme(
          planned: Color.lerp(planned, other.planned, t)!,
          completed: Color.lerp(completed, other.completed, t)!,
        );
}

Duration motionDuration(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 180);

ThemeData routineTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final background = dark ? _dark : const Color(0xFFF3F1EB);
  final surface = dark ? const Color(0xFF1D2023) : _cream;
  final neutral = dark ? const Color(0xFF222629) : const Color(0xFFEAE8E0);
  final elevated = dark ? const Color(0xFF262A2D) : const Color(0xFFF7F5EF);
  final border = dark ? const Color(0xFF303438) : const Color(0xFFE0DED6);
  final text = dark ? const Color(0xFFF1F3F2) : const Color(0xFF292E2B);
  final muted = dark ? const Color(0xFFA0A5A3) : const Color(0xFF656D65);
  final outline = dark ? const Color(0xFF858B88) : const Color(0xFF858B82);
  final primary = dark ? _emeraldDark : _emeraldLight;
  final strong = dark ? const Color(0xFF10B981) : const Color(0xFF065F46);
  final onPrimary = dark ? _dark : _cream;
  final error = dark ? const Color(0xFFF87171) : const Color(0xFFDC2626);
  final selected = dark ? const Color(0xFF17382D) : const Color(0xFFDCEFE5);
  final scheme =
      ColorScheme.fromSeed(seedColor: primary, brightness: brightness).copyWith(
        primary: primary,
        onPrimary: onPrimary,
        secondary: strong,
        onSecondary: onPrimary,
        primaryContainer: selected,
        onPrimaryContainer: strong,
        secondaryContainer: selected,
        onSecondaryContainer: strong,
        surface: surface,
        surfaceContainerLowest: background,
        surfaceContainerLow: elevated,
        surfaceContainer: neutral,
        surfaceContainerHigh: elevated,
        surfaceContainerHighest: neutral,
        onSurface: text,
        onSurfaceVariant: muted,
        outline: outline,
        outlineVariant: border,
        surfaceTint: Colors.transparent,
        error: error,
        onError: onPrimary,
        errorContainer: Color.alphaBlend(error.withValues(alpha: .10), surface),
        onErrorContainer: error,
        inverseSurface: dark ? _cream : const Color(0xFF222629),
        onInverseSurface: dark
            ? const Color(0xFF292E2B)
            : const Color(0xFFF1F3F2),
        inversePrimary: dark ? _emeraldLight : _emeraldDark,
        scrim: _dark,
        shadow: _dark,
      );
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(AppSpace.radius),
    side: BorderSide(color: border),
  );
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(10),
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'Inter',
  );
  final type = base.textTheme.apply(
    fontFamily: 'Inter',
    bodyColor: text,
    displayColor: text,
  );
  final typography = type.copyWith(
    headlineMedium: type.headlineMedium?.copyWith(
      fontSize: 30,
      height: 1.18,
      fontWeight: FontWeight.w600,
      letterSpacing: -.65,
    ),
    headlineSmall: type.headlineSmall?.copyWith(
      fontSize: 27,
      height: 1.2,
      fontWeight: FontWeight.w600,
      fontFeatures: numberFeatures,
    ),
    titleLarge: type.titleLarge?.copyWith(
      fontSize: 19,
      height: 1.3,
      fontWeight: FontWeight.w600,
      letterSpacing: -.3,
    ),
    titleMedium: type.titleMedium?.copyWith(
      fontSize: 16,
      height: 1.35,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
    ),
    titleSmall: type.titleSmall?.copyWith(
      fontSize: 14,
      height: 1.35,
      fontWeight: FontWeight.w600,
    ),
    bodyLarge: type.bodyLarge?.copyWith(
      fontSize: 16,
      height: 1.5,
      letterSpacing: 0,
    ),
    bodyMedium: type.bodyMedium?.copyWith(
      fontSize: 14,
      height: 1.45,
      letterSpacing: 0,
    ),
    bodySmall: type.bodySmall?.copyWith(
      fontSize: 12,
      height: 1.45,
      letterSpacing: 0,
      color: muted,
    ),
    labelMedium: type.labelMedium?.copyWith(
      fontSize: 12,
      height: 1.35,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
    ),
    labelSmall: type.labelSmall?.copyWith(
      fontSize: 12,
      height: 1.3,
      letterSpacing: 0,
    ),
  );
  final overlay = WidgetStateProperty.resolveWith<Color?>((states) {
    if (states.contains(WidgetState.focused)) {
      return primary.withValues(alpha: .20);
    }
    if (states.contains(WidgetState.hovered)) {
      return primary.withValues(alpha: .08);
    }
    return null;
  });
  return base.copyWith(
    extensions: [
      RoutineChartTheme(
        planned: dark ? const Color(0xFF41494A) : const Color(0xFFD3D8CE),
        completed: primary,
      ),
    ],
    textTheme: typography,
    scaffoldBackgroundColor: background,
    iconTheme: IconThemeData(color: muted, size: AppIconSize.activity),
    dividerColor: border,
    dividerTheme: DividerThemeData(color: border, thickness: 1),
    cardTheme: CardThemeData(
      elevation: 0,
      color: surface,
      shape: shape,
      margin: EdgeInsets.zero,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: text,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: typography.titleLarge,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: elevated,
      elevation: 0,
      shape: shape,
      titleTextStyle: typography.titleLarge,
      contentTextStyle: typography.bodyMedium,
      barrierColor: _dark.withValues(alpha: .48),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: elevated,
      shape: shape,
      elevation: 0,
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(elevated),
        shape: WidgetStatePropertyAll(shape),
        elevation: const WidgetStatePropertyAll(1),
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: elevated,
      shape: shape,
      headerForegroundColor: text,
      dayOverlayColor: overlay,
      todayBorder: BorderSide(color: strong),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: strong,
      unselectedLabelColor: muted,
      indicatorColor: strong,
      dividerColor: border,
      overlayColor: overlay,
    ),
    tooltipTheme: TooltipThemeData(
      textStyle: typography.bodySmall?.copyWith(color: scheme.onInverseSurface),
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(8),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: typography.bodyMedium?.copyWith(
        color: scheme.onInverseSurface,
      ),
      actionTextColor: scheme.inversePrimary,
      behavior: SnackBarBehavior.floating,
      shape: buttonShape,
      elevation: 0,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: primary,
      linearTrackColor: neutral,
      linearMinHeight: 4,
      borderRadius: BorderRadius.circular(4),
    ),
    scrollbarTheme: ScrollbarThemeData(
      radius: const Radius.circular(8),
      thickness: const WidgetStatePropertyAll(5),
      thumbColor: WidgetStatePropertyAll(outline.withValues(alpha: .64)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 68,
      elevation: 0,
      backgroundColor: surface,
      indicatorColor: selected,
      indicatorShape: const StadiumBorder(),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => typography.labelSmall?.copyWith(
          color: states.contains(WidgetState.selected) ? strong : muted,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w500,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: AppIconSize.navigation,
          color: states.contains(WidgetState.selected) ? strong : muted,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      useIndicator: true,
      minWidth: 72,
      minExtendedWidth: 170,
      backgroundColor: surface,
      indicatorColor: selected,
      indicatorShape: const StadiumBorder(),
      selectedIconTheme: IconThemeData(
        color: strong,
        size: AppIconSize.navigation,
      ),
      unselectedIconTheme: IconThemeData(
        color: muted,
        size: AppIconSize.navigation,
      ),
      selectedLabelTextStyle: typography.labelLarge?.copyWith(
        color: strong,
        fontWeight: FontWeight.w600,
      ),
      unselectedLabelTextStyle: typography.labelLarge?.copyWith(color: muted),
    ),
    checkboxTheme: CheckboxThemeData(
      side: BorderSide(color: outline, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? primary : null,
      ),
      checkColor: WidgetStatePropertyAll(onPrimary),
      overlayColor: overlay,
    ),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return border;
        return states.contains(WidgetState.selected) ? primary : neutral;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.transparent
            : outline,
      ),
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? onPrimary : outline,
      ),
      overlayColor: overlay,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style:
          FilledButton.styleFrom(
            shape: buttonShape,
            minimumSize: const Size(48, 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          ).copyWith(
            overlayColor: overlay,
            side: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? BorderSide(color: text, width: 2)
                  : null,
            ),
          ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style:
          OutlinedButton.styleFrom(
            foregroundColor: strong,
            side: BorderSide(color: border),
            minimumSize: const Size(48, 44),
            shape: buttonShape,
          ).copyWith(
            overlayColor: overlay,
            side: WidgetStateProperty.resolveWith(
              (states) => BorderSide(
                color: states.contains(WidgetState.focused) ? strong : border,
                width: states.contains(WidgetState.focused) ? 2 : 1,
              ),
            ),
          ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: strong,
        minimumSize: const Size(44, 44),
        shape: buttonShape,
      ).copyWith(overlayColor: overlay),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: elevated,
      selectedColor: selected,
      side: BorderSide(color: border),
      labelStyle: typography.labelLarge,
      shape: buttonShape,
      checkmarkColor: strong,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: elevated,
      errorMaxLines: 4,
      labelStyle: typography.bodyMedium?.copyWith(color: muted),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpace.lg,
        vertical: 14,
      ),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: strong, width: 2),
      ),
    ),
  );
}

class ThemeToggle extends StatelessWidget {
  const ThemeToggle({super.key});

  @override
  Widget build(BuildContext context) {
    final change = context.watch<Future<void> Function(bool)?>();
    if (change == null) return const SizedBox.shrink();
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      tooltip: dark ? 'Switch to light mode' : 'Switch to dark mode',
      color: Theme.of(context).colorScheme.primary,
      icon: Icon(
        dark ? AppIcons.lightMode : AppIcons.darkMode,
        size: AppIconSize.action,
      ),
      onPressed: () async {
        try {
          await change(!dark);
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Could not save theme preference.')),
            );
          }
        }
      },
    );
  }
}
