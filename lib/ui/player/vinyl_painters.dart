part of 'playback_artwork.dart';

class _VinylGroovesPainter extends CustomPainter {
  const _VinylGroovesPainter({required this.isDark});
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    if (radius <= 0) return;

    // Subtle concentric vinyl track rings that rotate with the disc so the
    // grooves stay legible on dark surfaces.
    final groovePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85;
    for (var i = 0; i < 11; i++) {
      final frac = 0.54 + i * 0.04;
      groovePaint.color = Colors.white.withValues(
        alpha: (i.isEven ? 0.075 : 0.032) * (isDark ? 1.15 : 0.85),
      );
      canvas.drawCircle(center, radius * frac, groovePaint);
    }

    // Subtle rotating specular grain notch so spin is visible even on the
    // black rim outside the red center label.
    final markPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: isDark ? 0.14 : 0.10);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius * 0.82),
      -0.32,
      0.42,
      false,
      markPaint,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius * 0.66),
      2.65,
      0.38,
      false,
      markPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _VinylGroovesPainter oldDelegate) =>
      isDark != oldDelegate.isDark;
}

class _VinylSheenPainter extends CustomPainter {
  const _VinylSheenPainter({required this.isDark});
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    if (radius <= 0) return;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // Fixed-angle anisotropic vinyl sheen across the groove band only.
    final bandPath = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(rect)
      ..addOval(Rect.fromCircle(center: center, radius: radius * 0.49));
    final sheenPaint = Paint()
      ..shader = SweepGradient(
        colors: [
          Colors.transparent,
          Colors.white.withValues(alpha: isDark ? 0.18 : 0.14),
          Colors.transparent,
          Colors.transparent,
          Colors.white.withValues(alpha: isDark ? 0.13 : 0.10),
          Colors.transparent,
        ],
        stops: const [0.02, 0.12, 0.24, 0.52, 0.62, 0.74],
      ).createShader(rect);
    canvas.drawPath(bandPath, sheenPaint);

    // Crisp outer rim bevel so the record edge never blends into dark pages.
    canvas.drawCircle(
      center,
      radius - 0.75,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = isDark
            ? Colors.white.withValues(alpha: 0.20)
            : Colors.black.withValues(alpha: 0.14),
    );
    canvas.drawCircle(
      center,
      radius * 0.965,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = Colors.white.withValues(alpha: isDark ? 0.08 : 0.06),
    );
  }

  @override
  bool shouldRepaint(covariant _VinylSheenPainter oldDelegate) =>
      isDark != oldDelegate.isDark;
}

class _VinylTonearmPainter extends CustomPainter {
  const _VinylTonearmPainter({
    required this.engaged,
    required this.metallic,
    required this.accent,
  });

  final double engaged;
  final Color metallic;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final pivot = Offset(size.width * 0.68, size.height * 0.14);
    final angle = ui.lerpDouble(-0.46, 0.06, engaged) ?? 0.0;

    // Pivot base shadow + ring
    final basePaint = Paint()
      ..color = metallic.withValues(alpha: 0.28)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(pivot, size.width * 0.15, basePaint);
    canvas.drawCircle(
      pivot,
      size.width * 0.09,
      Paint()..color = metallic.withValues(alpha: 0.85),
    );

    canvas.save();
    canvas.translate(pivot.dx, pivot.dy);
    canvas.rotate(angle);

    final armLength = size.height * 0.68;
    final bendPoint = Offset(-size.width * 0.12, armLength * 0.68);
    final headTip = Offset(-size.width * 0.34, armLength);

    final armPath = Path()
      ..moveTo(0, 0)
      ..lineTo(bendPoint.dx, bendPoint.dy)
      ..lineTo(headTip.dx, headTip.dy);
    final shiftedShadow = armPath.shift(const Offset(2, 4));
    canvas.drawPath(
      shiftedShadow,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.08)
        ..strokeWidth = 8.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );
    canvas.drawPath(
      shiftedShadow,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.16)
        ..strokeWidth = 4.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );

    final armPaint = Paint()
      ..color = metallic
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    canvas.drawPath(armPath, armPaint);

    // Cartridge head
    final headRect = Rect.fromCenter(center: headTip, width: 9, height: 15);
    canvas.save();
    canvas.translate(headTip.dx, headTip.dy);
    canvas.rotate(0.46);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        headRect.shift(-headTip),
        const Radius.circular(3),
      ),
      Paint()..color = metallic,
    );
    canvas.drawCircle(
      const Offset(0, 4),
      2.2,
      Paint()..color = accent.withValues(alpha: 0.9),
    );
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _VinylTonearmPainter oldDelegate) =>
      engaged != oldDelegate.engaged ||
      metallic != oldDelegate.metallic ||
      accent != oldDelegate.accent;
}

class _VinylLabel extends StatelessWidget {
  const _VinylLabel({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) {
    Widget ring(double scale, Color color) => Container(
      width: size * scale,
      height: size * scale,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: color),
      ),
    );
    Widget text(
      String value,
      double top,
      double scale,
      FontWeight weight,
      double tracking,
    ) => Positioned(
      top: size * top,
      left: 0,
      right: 0,
      child: Text(
        value,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: const Color(0xFFF7DFC2),
          fontSize: size * scale,
          height: 1,
          fontWeight: weight,
          letterSpacing: size * tracking,
        ),
      ),
    );
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: ClipOval(
                child: OverflowBox(
                  minWidth: size * 3,
                  maxWidth: size * 3,
                  minHeight: size * 3,
                  maxHeight: size * 3,
                  child: Image.asset(
                    'assets/vinyl-black-red.webp',
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
            ring(1, const Color(0x12FFFFFF)),
            ring(.84, const Color(0x52F4D3B0)),
            ring(.16, const Color(0x42F4D3B0)),
            Container(
              width: size * .03,
              height: size * .03,
              decoration: BoxDecoration(
                color: const Color(0xFF211C1D),
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0x66D9C8BD)),
              ),
            ),
            text('BILIMUSIC', .20, .072, FontWeight.w700, .012),
            text('BiLiMusic', .33, .047, FontWeight.w600, .004),
            text('SIDE A        33⅓ RPM', .65, .039, FontWeight.w600, .002),
            text(
              'STEREO · ORIGINAL RECORDING',
              .76,
              .030,
              FontWeight.w500,
              .002,
            ),
          ],
        ),
      ),
    );
  }
}
