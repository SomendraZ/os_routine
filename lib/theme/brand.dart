import 'package:material_ui/material_ui.dart';

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 36});
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _RoutineMark(scheme.primary, scheme.onPrimary),
      ),
    );
  }
}

class BrandWordmark extends StatelessWidget {
  const BrandWordmark({super.key});

  @override
  Widget build(BuildContext context) => Text(
    'RoutineOS',
    style: Theme.of(context).textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -.55,
    ),
  );
}

class _RoutineMark extends CustomPainter {
  const _RoutineMark(this.background, this.foreground);
  final Color background, foreground;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 32, size.height / 32);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 32, 32),
        const Radius.circular(9),
      ),
      Paint()..color = background,
    );
    final stroke = Paint()
      ..color = foreground
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.85
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawArc(
      const Rect.fromLTWH(7.5, 7.5, 17, 17),
      1.49,
      4.89,
      false,
      stroke,
    );
    canvas.drawPath(
      Path()
        ..moveTo(16, 11.1)
        ..lineTo(16, 16)
        ..lineTo(18.7, 17.4),
      stroke,
    );
    canvas.drawPath(
      Path()
        ..moveTo(17.8, 21.5)
        ..lineTo(20.1, 23.8)
        ..lineTo(25.1, 18.5),
      stroke,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RoutineMark oldDelegate) =>
      background != oldDelegate.background ||
      foreground != oldDelegate.foreground;
}
