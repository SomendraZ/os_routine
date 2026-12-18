import 'package:material_ui/material_ui.dart';

import '../theme/app_icons.dart';
import '../theme/routine_theme.dart';
import 'dashboard.dart';

class ManagerMetadata extends StatelessWidget {
  const ManagerMetadata(this.items, {super.key});
  final List<(String, String)> items;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 520 ? 3 : 2;
      final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
      final theme = Theme.of(context);
      return Wrap(
        spacing: 12,
        runSpacing: 10,
        children: [
          for (final (label, value) in items)
            SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: theme.textTheme.bodySmall),
                  Text(value, style: theme.textTheme.titleSmall),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class ManagerSummaryRow extends StatelessWidget {
  const ManagerSummaryRow(
    this.title,
    this.detail,
    this.icon,
    this.color, {
    super.key,
  });
  final String title, detail;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        spacing: 10,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: color, size: AppIconSize.action),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleSmall),
                Text(detail, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class ManagerActions extends StatelessWidget {
  const ManagerActions({
    super.key,
    required this.viewLabel,
    required this.onView,
    required this.onExport,
    required this.onDelete,
  });
  final String viewLabel;
  final VoidCallback onView, onExport;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );
    const padding = EdgeInsets.symmetric(horizontal: 8, vertical: 8);
    final textStyle = TextButton.styleFrom(
      foregroundColor: successText(colors),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      shape: shape,
      padding: padding,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          style: textStyle,
          onPressed: onView,
          icon: const Icon(AppIcons.list, size: AppIconSize.action),
          label: Text(viewLabel),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: 4,
          children: [
            Flexible(
              child: TextButton.icon(
                style: textStyle,
                onPressed: onExport,
                icon: const Icon(AppIcons.exportFile, size: AppIconSize.action),
                label: const Text('Export JSON'),
              ),
            ),
            Flexible(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                  foregroundColor: colors.error,
                  side: BorderSide(color: colors.error),
                  shape: shape,
                  padding: padding,
                ),
                onPressed: onDelete,
                icon: const Icon(AppIcons.delete, size: AppIconSize.action),
                label: const Text('Delete'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

enum CheckState { waiting, checking, passed, failed }

class ImportValidationCard extends StatelessWidget {
  const ImportValidationCard({
    super.key,
    required this.title,
    required this.requirements,
    required this.checks,
    required this.summary,
    this.errors = const [],
  });

  final String title, summary;
  final List<(String, String, bool)> requirements;
  final List<(String, CheckState)> checks;
  final List<String> errors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final detected = requirements.where((row) => row.$3).length;
    return Panel(
      child: Column(
        spacing: 6,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            children: [
              Text(title, style: theme.textTheme.titleMedium),
              Text('$detected/${requirements.length} detected'),
            ],
          ),
          LinearProgressIndicator(value: detected / requirements.length),
          for (final (name, key, present) in requirements)
            Row(
              spacing: 8,
              children: [
                _CheckIcon(present ? CheckState.passed : CheckState.waiting),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: theme.textTheme.titleSmall),
                      Text(key, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                Text(
                  present ? 'Detected' : 'Missing',
                  style: TextStyle(
                    color: present
                        ? successText(colors)
                        : colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          const Divider(),
          Text('Validation checks', style: theme.textTheme.titleSmall),
          for (final (label, state) in checks)
            Row(
              spacing: 8,
              children: [
                _CheckIcon(state),
                Expanded(child: Text(label)),
              ],
            ),
          Semantics(liveRegion: true, child: Text(summary)),
          for (final error in errors)
            Text(error, style: TextStyle(color: colors.error)),
        ],
      ),
    );
  }
}

class _CheckIcon extends StatelessWidget {
  const _CheckIcon(this.state);
  final CheckState state;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (state == CheckState.checking) {
      return const SizedBox.square(
        dimension: 17,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          semanticsLabel: 'Validating',
        ),
      );
    }
    final (icon, color, label) = switch (state) {
      CheckState.waiting => (
        AppIcons.circle,
        colors.onSurfaceVariant,
        'Waiting',
      ),
      CheckState.passed => (AppIcons.completed, successText(colors), 'Passed'),
      CheckState.failed => (AppIcons.errorCorrection, colors.error, 'Failed'),
      CheckState.checking => throw StateError('Handled above'),
    };
    return Icon(
      icon,
      color: color,
      size: AppIconSize.status,
      semanticLabel: label,
    );
  }
}

class ImportJsonEditor extends StatelessWidget {
  const ImportJsonEditor({
    super.key,
    required this.controller,
    required this.label,
    required this.onChanged,
    required this.readOnly,
  });
  final TextEditingController controller;
  final String label;
  final ValueChanged<String> onChanged;
  final bool readOnly;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    onChanged: onChanged,
    readOnly: readOnly,
    minLines: 10,
    maxLines: 16,
    style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
    autocorrect: false,
    enableSuggestions: false,
    keyboardType: TextInputType.multiline,
    decoration: InputDecoration(
      labelText: label,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      contentPadding: const EdgeInsets.all(16),
    ),
  );
}
