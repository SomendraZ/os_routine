import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/app_icons.dart';
import '../domain/roadmap.dart';
import '../theme/routine_theme.dart';

class SyllabusRow {
  const SyllabusRow(
    this.branch,
    this.ancestors,
    this.open, {
    this.last = false,
  });
  final RoadmapBranch branch;
  final List<int> ancestors;
  int get depth => ancestors.length;
  final bool open, last;

  static List<SyllabusRow> visible(
    List<RoadmapBranch> roots,
    bool Function(RoadmapNode) isOpen,
  ) {
    final rows = <SyllabusRow>[];
    void append(RoadmapBranch branch, List<int> ancestors) {
      final open = isOpen(branch.node);
      rows.add(SyllabusRow(branch, ancestors, open));
      if (open) {
        for (final child in branch.children) {
          append(child, [...ancestors, branch.containerDepth]);
        }
      }
    }

    for (final root in roots) {
      append(root, const []);
      final row = rows.removeLast();
      rows.add(SyllabusRow(row.branch, row.ancestors, row.open, last: true));
    }
    return rows;
  }
}

class SyllabusTile extends StatelessWidget {
  const SyllabusTile({
    super.key,
    required this.row,
    this.onTap,
    this.onCompletion,
    this.editable = false,
    this.trailing,
    this.badge,
    this.details,
  });

  final SyllabusRow row;
  final VoidCallback? onTap;
  final ValueChanged<bool?>? onCompletion;
  final bool editable;
  final Widget? trailing, badge, details;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _build(context, constraints.maxWidth),
  );

  Widget _build(BuildContext context, double width) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final branch = row.branch;
    final subject = branch.node.type == 'subject';
    final (icon, color, size) = switch (branch.containerDepth) {
      _ when branch.node.leaf => (
        branch.completed ? AppIcons.squareCheck : AppIcons.square,
        branch.completed ? colors.primary : colors.onSurfaceVariant,
        AppIconSize.action,
      ),
      >= 3 => (
        row.open ? AppIcons.packageOpen : AppIcons.package,
        colors.primary,
        AppIconSize.activity,
      ),
      2 => (
        row.open ? AppIcons.folderOpen : AppIcons.folder,
        infoTone(colors),
        AppIconSize.activity,
      ),
      _ => (
        row.open ? AppIcons.study : AppIcons.book,
        lavenderTone(colors),
        AppIconSize.activity,
      ),
    };
    final style = subject
        ? theme.textTheme.titleMedium
        : theme.textTheme.bodyMedium;
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final step = width < 340 ? 6.0 : 10.0;
    final depth = math.min(row.depth, width < 340 ? 4 : 7);
    final indent = depth * step;
    final compact = width - indent < 250 || scale > 1.45;
    final leaf = branch.node.leaf;
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (badge != null)
          SizedBox(
            width: (66 * scale).clamp(66, 120).toDouble(),
            child: Center(child: badge),
          ),
        ?trailing,
      ],
    );
    final duration = motionDuration(context);
    final label = branch.completionLabel;
    final tile = Padding(
      padding: EdgeInsets.only(bottom: row.last ? AppSpace.sm : 0),
      child: Material(
        color: leaf && branch.completed
            ? Color.alphaBlend(
                colors.primary.withValues(alpha: 0.07),
                colors.surfaceContainerLow,
              )
            : colors.surfaceContainerLow,
        borderRadius: BorderRadius.vertical(
          top: row.depth == 0 ? const Radius.circular(12) : Radius.zero,
          bottom: row.last ? const Radius.circular(12) : Radius.zero,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            for (var level = 0; level < depth; level++)
              PositionedDirectional(
                start: 12 + level * step,
                top: 0,
                bottom: 0,
                width: 1.5,
                child: ColoredBox(
                  color: switch (row.ancestors[level]) {
                    >= 3 => colors.primary,
                    2 => infoTone(colors),
                    _ => lavenderTone(colors),
                  }.withValues(alpha: 0.44),
                ),
              ),
            if (leaf && !row.last)
              PositionedDirectional(
                start: 12 + indent,
                end: 0,
                bottom: 0,
                height: 1,
                child: ColoredBox(
                  color: colors.outlineVariant.withValues(alpha: 0.65),
                ),
              ),
            InkWell(
              onTap: onTap,
              child: Padding(
                padding: EdgeInsetsDirectional.fromSTEB(8 + indent, 1, 4, 1),
                child: Row(
                  children: [
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: editable && branch.node.leaf
                          ? Checkbox(
                              value: branch.completed,
                              activeColor: colors.primary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(4),
                              ),
                              side: BorderSide(
                                color: colors.outline,
                                width: 1.5,
                              ),
                              semanticLabel: 'Complete ${branch.node.name}',
                              onChanged: onCompletion,
                            )
                          : Center(
                              child: AnimatedSwitcher(
                                duration: duration,
                                child: Icon(
                                  icon,
                                  key: ValueKey(icon),
                                  size: size,
                                  color: color,
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            branch.node.name,
                            style: style?.copyWith(
                              fontWeight: branch.node.leaf
                                  ? FontWeight.w400
                                  : subject || branch.node.type == 'chapter'
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                          if (label.isNotEmpty)
                            Text(
                              label,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          if (compact &&
                              leaf &&
                              (badge != null || trailing != null))
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: controls,
                            ),
                          if (row.open) ?details,
                        ],
                      ),
                    ),
                    if (!compact && leaf) controls,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (row.depth == 0 || duration == Duration.zero) return tile;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: duration,
      curve: Curves.easeOut,
      child: tile,
      builder: (_, opacity, child) => Opacity(opacity: opacity, child: child),
    );
  }
}
