import 'dart:math' as math;

/// Allocates the controls against the measured playback bar, which can be
/// much narrower than the window when the lyrics stage constrains it.
class DesktopPlayerLayout {
  DesktopPlayerLayout({
    required double width,
    required bool immersive,
    required bool touch,
    required bool hasComments,
    required double playSize,
  }) {
    compact = width <= 1018;
    iconSize = immersive && compact && width >= 460 ? 32 : 36;
    transportButtonSize = touch ? 48 : 36;
    transportGap = width < 460 ? 4 : (compact ? 8 : 16);
    gap = immersive ? 0 : (compact ? 12 : 24);
    final transport = playSize + 2 * (transportButtonSize + transportGap);
    centerWidth = immersive
        ? transport
        : math.min(compact ? 320 : 420, width * .42);
    final sides = math.max(0.0, (width - centerWidth - gap * 2) / 2);
    final rightReserved = immersive ? iconSize * 2 : iconSize;
    queue = sides >= rightReserved + iconSize;
    favorite = immersive ? sides >= rightReserved + 2 * iconSize : !compact;
    comments = hasComments && sides >= rightReserved + 3 * iconSize;
    final volumeSpace = immersive
        ? sides - transportButtonSize
        : sides -
              rightReserved -
              (queue ? iconSize : 0) -
              (comments ? iconSize : 0);
    final preferredVolume = compact ? 96.0 : 130.0;
    extras = volumeSpace >= preferredVolume + 2 * iconSize;
    volume = volumeSpace >= iconSize;
    volumeWidth = math.min(
      preferredVolume,
      math.max(iconSize, volumeSpace - (extras ? 2 * iconSize : 0)),
    );
  }

  late final bool compact, queue, favorite, comments, extras, volume;
  late final double iconSize,
      transportButtonSize,
      transportGap,
      gap,
      centerWidth;
  late final double volumeWidth;
  bool get volumeSlider => volume && volumeWidth >= 76;
}
