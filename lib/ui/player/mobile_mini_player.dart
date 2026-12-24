import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../app_state.dart';
import '../theme.dart';
import '../widgets.dart';
import 'playback_controls.dart';

class MobileMiniPlayer extends StatefulWidget {
  const MobileMiniPlayer({
    super.key,
    required this.app,
    required this.onQueue,
    required this.onOpenPlayer,
  });

  final AppState app;
  final VoidCallback onQueue;
  final VoidCallback onOpenPlayer;

  @override
  State<MobileMiniPlayer> createState() => _MobileMiniPlayerState();
}

class _MobileMiniPlayerState extends State<MobileMiniPlayer>
    with SingleTickerProviderStateMixin {
  static const _maxDrag = 68.0;
  static const _triggerDistance = 44.0;
  static const _triggerVelocity = 250.0;

  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  double _dragOffset = 0;
  double _settleFrom = 0;
  bool _thresholdCrossed = false;

  @override
  void initState() {
    super.initState();
    _settle.addListener(() {
      if (!mounted) return;
      final t = Curves.easeOutCubic.transform(_settle.value);
      setState(() => _dragOffset = ui.lerpDouble(_settleFrom, 0, t) ?? 0);
    });
  }

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  void _animateBack() {
    if (_dragOffset == 0) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      setState(() => _dragOffset = 0);
      return;
    }
    _settleFrom = _dragOffset;
    _settle.forward(from: 0);
  }

  void _onDragStart(DragStartDetails _) {
    _settle.stop();
    _thresholdCrossed = false;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final hasQueue = widget.app.playback.queue.items.isNotEmpty;
    final factor = hasQueue ? 0.85 : 0.25;
    final next = (_dragOffset + details.delta.dx * factor).clamp(
      -_maxDrag,
      _maxDrag,
    );
    final crossed = hasQueue && next.abs() >= _triggerDistance;
    if (crossed && !_thresholdCrossed) {
      mobileHapticSelection();
    }
    _thresholdCrossed = crossed;
    setState(() => _dragOffset = next);
  }

  void _onDragEnd(DragEndDetails details) {
    final player = widget.app.playback;
    final v = details.primaryVelocity ?? 0;
    if (player.queue.items.isNotEmpty) {
      final goNext =
          (_dragOffset <= -_triggerDistance && v <= 0) ||
          (v < -_triggerVelocity && _dragOffset <= 0);
      final goPrevious =
          (_dragOffset >= _triggerDistance && v >= 0) ||
          (v > _triggerVelocity && _dragOffset >= 0);
      if (goNext) {
        mobileHapticLight();
        player.next();
      } else if (goPrevious) {
        mobileHapticLight();
        player.previous();
      }
    }
    _thresholdCrossed = false;
    _animateBack();
  }

  @override
  Widget build(BuildContext context) {
    final player = widget.app.playback;
    final entry = player.committed?.entry;
    final colors = Theme.of(context).colorScheme;
    final statusText = player.preparing
        ? '正在准备…'
        : player.buffering
        ? '正在缓冲…'
        : player.artists.isNotEmpty
        ? player.artists.join(' / ')
        : entry?.uploader ?? '点击进入完整播放';
    final dragProgress = (_dragOffset.abs() / _triggerDistance).clamp(0.0, 1.0);
    final hintColor = _dragOffset.abs() >= _triggerDistance
        ? colors.secondary
        : colors.onSurfaceVariant;
    final information = Tooltip(
      message: '打开正在播放',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: _onDragStart,
        onHorizontalDragUpdate: _onDragUpdate,
        onHorizontalDragEnd: _onDragEnd,
        onHorizontalDragCancel: () {
          _thresholdCrossed = false;
          _animateBack();
        },
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) < -250) {
            widget.onOpenPlayer();
          }
        },
        child: ClipRect(
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (_dragOffset > 6)
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Opacity(
                        opacity: dragProgress,
                        child: Icon(
                          PhosphorIconsFill.skipBack,
                          size: 18,
                          color: hintColor,
                        ),
                      ),
                    ),
                  ),
                ),
              if (_dragOffset < -6)
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Opacity(
                        opacity: dragProgress,
                        child: Icon(
                          PhosphorIconsFill.skipForward,
                          size: 18,
                          color: hintColor,
                        ),
                      ),
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(_dragOffset, 0),
                child: Opacity(
                  opacity: (1 - _dragOffset.abs() / 130).clamp(0.55, 1.0),
                  child: InkWell(
                    onTap: widget.onOpenPlayer,
                    borderRadius: BorderRadius.circular(10),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Artwork(
                            player.artwork,
                            size: 44,
                            radius: 9,
                            gaplessPlayback: true,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  player.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                Text(
                                  statusText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      child: Material(
        color: colors.surface,
        elevation: 2,
        shadowColor: Colors.black.withValues(alpha: 0.14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
              child: Row(
                children: [
                  Expanded(child: information),
                  const SizedBox(width: 8),
                  PlayButton(app: widget.app, size: 48),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: '播放队列',
                    style: desktopIconStyle(size: 48),
                    onPressed: widget.onQueue,
                    icon: const Icon(PhosphorIconsRegular.queue, size: 22),
                  ),
                ],
              ),
            ),
            ListenableBuilder(
              listenable: player.progress,
              builder: (_, _) => LinearProgressIndicator(
                value: player.duration > Duration.zero
                    ? (player.position.inMilliseconds /
                              player.duration.inMilliseconds)
                          .clamp(0, 1)
                    : 0,
                minHeight: 2,
                color: colors.secondary,
                backgroundColor: colors.outlineVariant.withValues(alpha: 0.4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
