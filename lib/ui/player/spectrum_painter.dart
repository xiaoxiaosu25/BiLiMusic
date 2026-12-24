part of 'playback_artwork.dart';

class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter({
    required Listenable repaint,
    required this.pcm,
    required this.pulse,
    required this.smoothed,
    required this.halo,
    required this.playing,
    required this.useNativePcm,
    required this.rate,
    required this.volume,
    required this.positionMs,
    required this.primaryColor,
    required this.secondaryColor,
  }) : super(repaint: repaint);

  final PlaybackPcm pcm;
  final Animation<double> pulse;
  final List<double> smoothed;
  final bool halo;
  final bool playing;
  final bool useNativePcm;
  final double rate;
  final double volume;
  final int Function() positionMs;
  final Color primaryColor;
  final Color secondaryColor;

  double _targetLevel(int index, int count, List<double> nativeLevels) {
    if (!playing) return 0.04;
    if (useNativePcm && pcm.hasRecentSignal && nativeLevels.isNotEmpty) {
      final first = index * nativeLevels.length ~/ count;
      final last = ((index + 1) * nativeLevels.length / count).ceil().clamp(
        first + 1,
        nativeLevels.length,
      );
      var peak = 0.0;
      for (var i = first; i < last; i++) {
        peak = math.max(peak, nativeLevels[i]);
      }
      final gain = volume > 0.02 && volume < 0.85
          ? (0.85 / volume).clamp(1.0, 2.2)
          : 1.0;
      return (peak * gain).clamp(0.06, 1.0);
    }
    // Zero-permission organic rhythm synthesizer driven by playback phase
    // (also serves as smooth fallback while WASAPI initializes or emits silent
    // frames on virtual/Bluetooth audio endpoints).
    final t =
        (pulse.value * 12.0 + (positionMs() % 12000) * 0.00012) *
        rate.clamp(0.5, 2.0);
    final norm = index / math.max(1, count - 1);
    final envelope = 0.35 + 0.65 * math.sin(norm * math.pi);
    final bassBeat =
        0.5 + 0.5 * math.sin(t * 3.8 + norm * 2.1) * math.cos(t * 1.9);
    final midWave = 0.5 + 0.5 * math.sin(t * 6.4 - norm * 9.5);
    final highSparkle = 0.5 + 0.5 * math.cos(t * 11.2 + norm * 16.0);
    final combined =
        envelope * (0.48 * bassBeat + 0.34 * midWave + 0.18 * highSparkle);
    return combined.clamp(0.08, 0.96);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      if (!playing) smoothed.fillRange(0, smoothed.length, 0.04);
      return;
    }
    final count = size.width < 260 ? 28 : (size.width < 340 ? 36 : 48);
    final nativeLevels = pcm.spectrum?.levels ?? const <double>[];

    for (var i = 0; i < count; i++) {
      final target = _targetLevel(i, count, nativeLevels);
      final prev = smoothed[i];
      final factor = target > prev ? 0.36 : 0.16;
      final next = prev + (target - prev) * factor;
      smoothed[i] = (!playing && (next - target).abs() < 0.006) ? target : next;
    }
    if (!playing) {
      for (var i = count; i < smoothed.length; i++) {
        smoothed[i] = 0.04;
      }
    }

    final center = size.center(Offset.zero);
    if (halo) {
      final radius = size.shortestSide * 0.29;
      final maxRay = size.shortestSide * 0.19;
      final rayCount = count * 2;
      final stroke = size.width < 300 ? 2.2 : 2.6;
      final glowPaint = Paint()
        ..color = primaryColor.withValues(alpha: playing ? 0.24 : 0.08)
        ..strokeWidth = stroke + 2.5
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
      final barPaint = Paint()
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..shader =
            SweepGradient(colors: [primaryColor, secondaryColor, primaryColor])
                .createShader(
                  Rect.fromCircle(center: center, radius: radius + maxRay),
                );

      for (var i = 0; i < rayCount; i++) {
        final energy = smoothed[i < count ? i : rayCount - i - 1];
        final angle = -math.pi / 2 + i * math.pi * 2 / rayCount;
        final axis = Offset(math.cos(angle), math.sin(angle));
        final start = center + axis * radius;
        final end = center + axis * (radius + 4 + energy * maxRay);
        if (playing) canvas.drawLine(start, end, glowPaint);
        canvas.drawLine(start, end, barPaint);
      }
    } else {
      final step = size.width / count;
      final barWidth = math.min(5.0, math.max(2.2, step * 0.50));
      final barPaint = Paint()
        ..strokeWidth = barWidth
        ..strokeCap = StrokeCap.round
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [primaryColor, secondaryColor, primaryColor],
        ).createShader(Offset.zero & size);
      final glowPaint = Paint()
        ..color = primaryColor.withValues(alpha: playing ? 0.22 : 0.06)
        ..strokeWidth = barWidth + 3
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);

      for (var i = 0; i < count; i++) {
        final half = 4 + smoothed[i] * size.height * 0.34;
        final x = step * (i + 0.5);
        final p1 = Offset(x, center.dy - half);
        final p2 = Offset(x, center.dy + half);
        if (playing) canvas.drawLine(p1, p2, glowPaint);
        canvas.drawLine(p1, p2, barPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrumPainter oldDelegate) =>
      pcm != oldDelegate.pcm ||
      halo != oldDelegate.halo ||
      playing != oldDelegate.playing ||
      useNativePcm != oldDelegate.useNativePcm ||
      rate != oldDelegate.rate ||
      volume != oldDelegate.volume ||
      primaryColor != oldDelegate.primaryColor ||
      secondaryColor != oldDelegate.secondaryColor;
}
