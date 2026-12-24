import 'dart:async';

import 'package:studio_player/studio_player.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../app_state.dart';
import '../desktop_menu.dart';
import '../theme.dart';

const modeLabels = {
  PlayMode.sequence: '顺序播放',
  PlayMode.shuffle: '随机播放',
  PlayMode.listLoop: '列表循环',
  PlayMode.singleLoop: '单曲循环',
};
IconData modeIcon(PlayMode mode) => switch (mode) {
  PlayMode.sequence => PhosphorIconsRegular.listBullets,
  PlayMode.shuffle => PhosphorIconsRegular.shuffle,
  PlayMode.listLoop => PhosphorIconsRegular.repeat,
  PlayMode.singleLoop => PhosphorIconsRegular.repeatOnce,
};

const playerIconSize = 36.0;

ButtonStyle playerIconStyle(
  BuildContext context, {
  double size = playerIconSize,
  bool selected = false,
}) => desktopControlFeedback(context, playerIconBase(size), selected: selected);

ButtonStyle playerIconBase(double size) =>
    desktopIconStyle(size: size).copyWith(
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      mouseCursor: WidgetStateMouseCursor.clickable,
    );

const _modeCycle = [
  PlayMode.sequence,
  PlayMode.listLoop,
  PlayMode.singleLoop,
  PlayMode.shuffle,
];

ValueKey<(String?, String?)> playingArtworkKey(AppState app) => ValueKey((
  app.playback.queue.currentId,
  app.playback.committed?.entry?.ref.key,
));

class PlaybackModeButton extends StatefulWidget {
  const PlaybackModeButton({
    super.key,
    required this.app,
    this.showLabel = false,
  });
  final AppState app;
  final bool showLabel;

  @override
  State<PlaybackModeButton> createState() => _PlaybackModeButtonState();
}

class _PlaybackModeButtonState extends State<PlaybackModeButton> {
  OverlayEntry? _toastEntry;
  Timer? _toastTimer;

  void _dismissToast() {
    _toastTimer?.cancel();
    _toastTimer = null;
    if (_toastEntry?.mounted == true) {
      _toastEntry!.remove();
    }
    _toastEntry = null;
  }

  void _showModeFeedback(BuildContext context, PlayMode next) {
    final text = '已切换为${modeLabels[next]!}';
    final inModalSheet = ModalRoute.of(context) is ModalBottomSheetRoute;
    if (inModalSheet) {
      final overlay = Overlay.maybeOf(context, rootOverlay: true);
      if (overlay != null) {
        _dismissToast();
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final entry = OverlayEntry(
          builder: (overlayContext) => Positioned(
            left: 16,
            right: 16,
            bottom: 20,
            child: IgnorePointer(
              child: SafeArea(
                top: false,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Material(
                    color: colors.inverseSurface,
                    elevation: 6,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Text(
                        text,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onInverseSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        _toastEntry = entry;
        overlay.insert(entry);
        _toastTimer = Timer(const Duration(milliseconds: 1400), _dismissToast);
        return;
      }
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(text),
            duration: const Duration(milliseconds: 1400),
          ),
        );
    }
  }

  @override
  void dispose() {
    _dismissToast();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final showLabel = widget.showLabel;
    final compact = isCompactScreen(context);
    final mode = app.playback.queue.mode;
    if (compact) {
      final label = mode == PlayMode.shuffle ? '随机' : modeLabels[mode]!;
      void cycle() {
        final next =
            _modeCycle[(_modeCycle.indexOf(mode) + 1) % _modeCycle.length];
        mobileHapticSelection();
        app.playback.setMode(next);
        _showModeFeedback(context, next);
      }

      if (showLabel) {
        return Tooltip(
          message: modeLabels[mode],
          child: TextButton.icon(
            style: desktopButtonStyle(context).copyWith(
              minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 10),
              ),
            ),
            onPressed: cycle,
            icon: Icon(modeIcon(mode), size: 18),
            label: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
        );
      }
      return IconButton(
        tooltip: modeLabels[mode],
        style: playerIconStyle(context, size: 48),
        onPressed: cycle,
        icon: Icon(modeIcon(mode), size: 22),
      );
    }
    return DesktopPopupMenuButton<PlayMode>(
      tooltip: modeLabels[mode],
      style: showLabel
          ? desktopButtonStyle(context).copyWith(
              padding: const WidgetStatePropertyAll(EdgeInsets.zero),
              minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
            )
          : playerIconBase(playerIconSize),
      icon: showLabel ? null : Icon(modeIcon(mode), size: 20),
      onSelected: app.playback.setMode,
      itemBuilder: (_) => PlayMode.values
          .map(
            (item) => CheckedPopupMenuItem(
              value: item,
              checked: mode == item,
              child: Text(modeLabels[item]!),
            ),
          )
          .toList(),
      label: showLabel
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(modeIcon(mode), size: 16),
                const SizedBox(width: 4),
                Text(
                  mode == PlayMode.shuffle ? '随机' : modeLabels[mode]!,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            )
          : null,
    );
  }
}

class PlayButton extends StatelessWidget {
  const PlayButton({
    super.key,
    required this.app,
    this.size = 48,
    this.desktopFeedback = false,
  });
  final AppState app;
  final double size;
  final bool desktopFeedback;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final style = IconButton.styleFrom(
      padding: EdgeInsets.zero,
      backgroundColor: colors.primary,
      foregroundColor: colors.onPrimary,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return SizedBox.square(
      dimension: size,
      child: IconButton.filled(
        tooltip: app.playback.wantsPlaying ? '暂停播放' : '继续播放',
        onPressed:
            app.playback.queue.items.isEmpty && app.playback.committed == null
            ? null
            : () {
                mobileHapticSelection();
                app.playback.toggle();
              },
        style: desktopFeedback
            ? desktopControlFeedback(
                context,
                style.copyWith(
                  shape: const WidgetStatePropertyAll(CircleBorder()),
                  mouseCursor: WidgetStateMouseCursor.clickable,
                ),
                filledCircle: true,
              )
            : style,
        icon: app.playback.preparing && app.playback.wantsPlaying
            ? SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.onPrimary,
                ),
              )
            : TweenAnimationBuilder<double>(
                tween: Tween(end: app.playback.playing ? 1 : 0),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : desktopMotion,
                curve: desktopEnter,
                builder: (context, value, _) => CustomPaint(
                  size: Size.square(size * .46),
                  painter: _TransportGlyph(
                    value,
                    IconTheme.of(context).color ?? colors.onPrimary,
                  ),
                ),
              ),
      ),
    );
  }
}

class _TransportGlyph extends CustomPainter {
  const _TransportGlyph(this.progress, this.color);
  final double progress;
  final Color color;
  static const _play = [
    [Offset(8, 4.5), Offset(14, 8.25), Offset(14, 15.75), Offset(8, 19.5)],
    [Offset(14, 8.25), Offset(20, 12), Offset(20, 12), Offset(14, 15.75)],
  ];
  static const _pause = [
    [Offset(7, 6), Offset(9, 6), Offset(9, 18), Offset(7, 18)],
    [Offset(15, 6), Offset(17, 6), Offset(17, 18), Offset(15, 18)],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final fill = Paint()..color = color;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 2;
    for (var index = 0; index < _play.length; index++) {
      final vertices = List.generate(
        4,
        (point) =>
            Offset.lerp(_play[index][point], _pause[index][point], progress)!,
      );
      final path = Path()..addPolygon(vertices, true);
      canvas.drawPath(path, fill);
      canvas.drawPath(path, stroke);
    }
  }

  @override
  bool shouldRepaint(_TransportGlyph oldDelegate) =>
      progress != oldDelegate.progress || color != oldDelegate.color;
}

class PlaybackTransport extends StatelessWidget {
  const PlaybackTransport({
    super.key,
    required this.app,
    this.size = 44,
    this.gap = 16,
    this.buttonSize,
  });
  final AppState app;
  final double size;
  final double gap;
  final double? buttonSize;

  @override
  Widget build(BuildContext context) {
    final player = app.playback;
    final enabled = player.queue.items.isNotEmpty;
    final btnSize =
        buttonSize ?? (isCompactScreen(context) ? 48.0 : playerIconSize);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: '上一首',
          style: playerIconStyle(context, size: btnSize),
          onPressed: enabled
              ? () {
                  mobileHapticLight();
                  player.previous();
                }
              : null,
          icon: const Icon(PhosphorIconsFill.skipBack, size: 21),
        ),
        SizedBox(width: gap),
        PlayButton(app: app, size: size, desktopFeedback: true),
        SizedBox(width: gap),
        IconButton(
          tooltip: '下一首',
          style: playerIconStyle(context, size: btnSize),
          onPressed: enabled
              ? () {
                  mobileHapticLight();
                  player.next();
                }
              : null,
          icon: const Icon(PhosphorIconsFill.skipForward, size: 21),
        ),
      ],
    );
  }
}
