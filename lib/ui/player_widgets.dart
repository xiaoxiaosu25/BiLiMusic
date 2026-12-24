export 'queue_pane.dart' show QueuePane;

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:studio_player/studio_player.dart';

import '../app_state.dart';
import '../data/artwork_url.dart';
import '../platform/pcm.dart';
import 'actions.dart';
import 'artwork_image.dart';
import 'choice_dialog.dart';
import 'dialog_focus.dart';
import 'desktop_player_layout.dart';
import 'lyrics_pane.dart';
import 'lyrics_settings_dialog.dart' show lyricsScriptLabels;
import 'desktop_menu.dart';
import 'playback_dialogs.dart'
    show
        audioTrackDescription,
        compactQualityBadge,
        showMobileTrackDetailsSheet;
import 'theme.dart';
import 'widgets.dart';
import 'queue_pane.dart';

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

const _playerIconSize = 36.0;

ButtonStyle _playerIconStyle(
  BuildContext context, {
  double size = _playerIconSize,
  bool selected = false,
}) =>
    desktopControlFeedback(context, _playerIconBase(size), selected: selected);

ButtonStyle _playerIconBase(double size) =>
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

ValueKey<(String?, String?)> _playingArtworkKey(AppState app) => ValueKey((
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
        style: _playerIconStyle(context, size: 48),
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
          : _playerIconBase(_playerIconSize),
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
        buttonSize ?? (isCompactScreen(context) ? 48.0 : _playerIconSize);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: '上一首',
          style: _playerIconStyle(context, size: btnSize),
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
          style: _playerIconStyle(context, size: btnSize),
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

class MusicSeekbar extends StatefulWidget {
  const MusicSeekbar({
    super.key,
    required this.app,
    this.labels = false,
    this.inline = false,
    this.wideLabels = false,
    this.previewBottom,
  });
  final AppState app;
  final bool labels;
  final bool inline;
  final bool wideLabels;
  final double? previewBottom;
  @override
  State<MusicSeekbar> createState() => _SeekbarState();
}

class _SeekbarState extends State<MusicSeekbar> {
  double? draft;
  int? draftMedia;
  int seekRevision = 0;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.app.playback.progress,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final player = widget.app.playback;
    final maximum = player.duration.inMilliseconds.toDouble();
    final media = player.mediaRevision;
    final canSeek = maximum > 0 && !player.preparing;
    if (draft != null && (!canSeek || draftMedia != media)) {
      draft = null;
      draftMedia = null;
      seekRevision++;
    }
    final value = (draft ?? player.position.inMilliseconds.toDouble()).clamp(
      0.0,
      maximum > 0 ? maximum : 1.0,
    );
    final current = _time(context, Duration(milliseconds: value.round()));
    final end = _time(context, player.duration);
    final slider = _DesktopPlaybackSlider(
      label: '播放进度',
      value: value,
      max: math.max(1, maximum),
      buffered: player.bufferedPosition.inMilliseconds.toDouble(),
      previewTrack: true,
      previewBottom: widget.previewBottom,
      interactionMedia: media,
      format: (value) => timeLabel(Duration(milliseconds: value.round())),
      onChanged: canSeek
          ? (value) => setState(() {
              seekRevision++;
              draft = value;
              draftMedia = media;
            })
          : null,
      onChangeEnd: (value) async {
        final revision = seekRevision;
        try {
          await player.seek(Duration(milliseconds: value.round()));
        } finally {
          if (mounted && revision == seekRevision) {
            setState(() {
              draft = null;
              draftMedia = null;
            });
          }
        }
      },
    );
    return widget.inline
        ? Row(
            children: [
              if (widget.wideLabels)
                SizedBox(width: 46, child: current)
              else
                current,
              Expanded(child: slider),
              if (widget.wideLabels)
                SizedBox(
                  width: 46,
                  child: Align(alignment: Alignment.centerRight, child: end),
                )
              else
                end,
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              slider,
              if (widget.labels)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [current, end],
                ),
            ],
          );
  }

  Widget _time(BuildContext context, Duration value) => Text(
    timeLabel(value),
    style: Theme.of(context).textTheme.bodySmall?.copyWith(
      fontSize: widget.inline ? 11 : 12,
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    ),
  );
}

class _DesktopPlaybackSlider extends StatefulWidget {
  const _DesktopPlaybackSlider({
    required this.label,
    required this.value,
    required this.format,
    required this.onChanged,
    this.onChangeEnd,
    this.max = 1,
    this.buffered,
    this.previewTrack = false,
    this.previewBottom,
    this.interactionMedia,
  });

  final String label;
  final double value;
  final double max;
  final double? buffered;
  final String Function(double) format;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final bool previewTrack;
  final double? previewBottom;
  final int? interactionMedia;
  static const height = 28.0;

  @override
  State<_DesktopPlaybackSlider> createState() => _DesktopPlaybackSliderState();
}

class _DesktopPlaybackSliderState extends State<_DesktopPlaybackSlider> {
  static const inset = 6.0;
  final focus = FocusNode();
  double? hoverX;
  double? dragValue;

  @override
  void didUpdateWidget(_DesktopPlaybackSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onChanged == null) hoverX = null;
    if (widget.onChanged == null ||
        widget.interactionMedia != oldWidget.interactionMedia) {
      dragValue = null;
    }
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  void updateHover(PointerEvent event) {
    final x = event.localPosition.dx;
    if (hoverX != x) setState(() => hoverX = x);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final compact = isCompactScreen(context);
    final inset = compact ? 10.0 : _DesktopPlaybackSliderState.inset;
    final enabled = widget.onChanged != null;
    final dragging = dragValue != null;
    final focused = enabled && focus.hasFocus;
    final active = enabled && (hoverX != null || focused || dragging);
    final showThumb = active || (compact && enabled);
    final value = dragValue ?? widget.value;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 120);
    return SizedBox(
      height: compact ? 48.0 : _DesktopPlaybackSlider.height,
      child: LayoutBuilder(
        builder: (context, box) {
          final width = math.max(1.0, box.maxWidth - 2 * inset);
          final fill = width * (value / widget.max).clamp(0.0, 1.0);
          final pointer = hoverX;
          final fraction = pointer == null
              ? null
              : ((pointer - inset) / width).clamp(0.0, 1.0);
          final hover = fraction == null
              ? null
              : rtl
              ? 1 - fraction
              : fraction;
          final preview = width * (hover ?? 0);
          final previewWidth = math.min(64.0, box.maxWidth);
          final tip = ((dragging ? fill : preview) + inset).clamp(
            previewWidth / 2,
            box.maxWidth - previewWidth / 2,
          );
          final cursor = !enabled
              ? SystemMouseCursors.basic
              : dragging
              ? SystemMouseCursors.grabbing
              : hover != null && (preview - fill).abs() <= 8
              ? SystemMouseCursors.grab
              : SystemMouseCursors.click;
          return MouseRegion(
            onEnter: enabled ? updateHover : null,
            onHover: enabled ? updateHover : null,
            onExit: (_) {
              if (hoverX != null) setState(() => hoverX = null);
            },
            child: Stack(
              clipBehavior: Clip.none,
              alignment: AlignmentDirectional.centerStart,
              children: [
                Positioned(
                  left: inset,
                  right: inset,
                  child: IgnorePointer(
                    child: AnimatedContainer(
                      duration: duration,
                      height: active ? 6 : 4,
                      decoration: BoxDecoration(
                        color: Color.lerp(
                          colors.surface,
                          colors.onSurfaceVariant,
                          .28,
                        )!.withValues(alpha: enabled ? 1 : .4),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        children: [
                          if (enabled && widget.buffered != null)
                            PositionedDirectional(
                              start: 0,
                              top: 0,
                              bottom: 0,
                              width:
                                  width *
                                  (widget.buffered! / widget.max).clamp(0, 1),
                              child: ColoredBox(
                                key: const ValueKey('actual-buffer-progress'),
                                color: colors.onSurface.withValues(alpha: .16),
                              ),
                            ),
                          if (enabled &&
                              hover != null &&
                              !dragging &&
                              widget.previewTrack)
                            PositionedDirectional(
                              start: 0,
                              top: 0,
                              bottom: 0,
                              width: preview,
                              child: ColoredBox(
                                color: colors.onSurface.withValues(alpha: .14),
                              ),
                            ),
                          if (enabled)
                            PositionedDirectional(
                              start: 0,
                              top: 0,
                              bottom: 0,
                              width: fill,
                              child: ColoredBox(color: colors.secondary),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                PositionedDirectional(
                  start: fill + inset - 6,
                  child: IgnorePointer(
                    child: AnimatedScale(
                      scale: showThumb ? 1 : 0,
                      duration: duration,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.secondary,
                          shape: BoxShape.circle,
                          border: dragging
                              ? Border.all(color: colors.surface, width: 2)
                              : null,
                        ),
                        child: const SizedBox.square(dimension: 12),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: Focus(
                    canRequestFocus: false,
                    onFocusChange: (_) => setState(() {}),
                    child: Semantics(
                      label: widget.label,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackShape: const RectangularSliderTrackShape(),
                          activeTrackColor: Colors.transparent,
                          inactiveTrackColor: Colors.transparent,
                          disabledActiveTrackColor: Colors.transparent,
                          disabledInactiveTrackColor: Colors.transparent,
                          thumbShape: SliderComponentShape.noThumb,
                          overlayShape: SliderComponentShape.noOverlay,
                          showValueIndicator: ShowValueIndicator.never,
                        ),
                        child: Slider(
                          focusNode: focus,
                          mouseCursor: cursor,
                          padding: EdgeInsets.symmetric(horizontal: inset),
                          value: widget.value,
                          max: widget.max,
                          semanticFormatterCallback: widget.format,
                          onChangeStart: (value) {
                            mobileHapticSelection();
                            setState(() => dragValue = value);
                          },
                          onChanged: widget.onChanged == null
                              ? null
                              : (value) {
                                  if (dragValue == null) return;
                                  setState(() => dragValue = value);
                                  widget.onChanged?.call(value);
                                },
                          onChangeEnd: (value) {
                            if (dragValue == null) return;
                            mobileHapticLight();
                            setState(() => dragValue = null);
                            widget.onChangeEnd?.call(value);
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                if (focused)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        key: const ValueKey('playback-slider-focus'),
                        decoration: BoxDecoration(
                          border: Border.all(color: colors.secondary),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                  ),
                if (enabled && (hover != null || dragging))
                  PositionedDirectional(
                    bottom: widget.previewBottom ?? 26,
                    start: tip - previewWidth / 2,
                    width: previewWidth,
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.onSurface,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              widget.format(
                                dragging ? value : (hover ?? 0) * widget.max,
                              ),
                              key: widget.previewTrack
                                  ? const ValueKey('seek-preview')
                                  : const ValueKey('volume-preview'),
                              style: TextStyle(
                                color: colors.surface,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  ui.FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class BottomPlayer extends StatelessWidget {
  const BottomPlayer({
    super.key,
    required this.app,
    required this.actions,
    required this.onQueue,
    this.queueOpen = false,
    this.mobile = false,
    this.onSearch,
    this.onLyrics,
    this.onPlaying,
  });
  final AppState app;
  final MusicActions actions;
  final VoidCallback onQueue;
  final bool queueOpen;
  final bool mobile;
  final VoidCallback? onSearch;
  final VoidCallback? onLyrics;
  final VoidCallback? onPlaying;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app.playback,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    if (!mobile) {
      return _DesktopPlayerBar(
        app: app,
        actions: actions,
        onQueue: onQueue,
        queueOpen: queueOpen,
        onLyrics: onLyrics,
        onSearch: onSearch,
        onPlaying: onPlaying,
      );
    }
    final player = app.playback;
    final colors = Theme.of(context).colorScheme;
    final openPlayer = onPlaying ?? () => app.navigate(AppPage.player);
    if (player.queue.items.isEmpty && player.committed == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
        child: Material(
          color: colors.surface,
          elevation: 1,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: colors.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onSearch ?? () => app.navigate(AppPage.search),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
              child: Row(
                children: [
                  Icon(
                    PhosphorIconsRegular.headphones,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '选择一首音乐，开始聆听',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: '搜索音乐',
                    style: desktopIconStyle(size: 48),
                    onPressed: onSearch ?? () => app.navigate(AppPage.search),
                    icon: const Icon(
                      PhosphorIconsRegular.magnifyingGlass,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return _MobileMiniPlayer(
      app: app,
      onQueue: onQueue,
      onOpenPlayer: openPlayer,
    );
  }
}

class _MobileMiniPlayer extends StatefulWidget {
  const _MobileMiniPlayer({
    required this.app,
    required this.onQueue,
    required this.onOpenPlayer,
  });

  final AppState app;
  final VoidCallback onQueue;
  final VoidCallback onOpenPlayer;

  @override
  State<_MobileMiniPlayer> createState() => _MobileMiniPlayerState();
}

class _MobileMiniPlayerState extends State<_MobileMiniPlayer>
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

class _DesktopPlayerBar extends StatelessWidget {
  const _DesktopPlayerBar({
    required this.app,
    required this.actions,
    required this.onQueue,
    this.queueOpen = false,
    this.onSearch,
    this.onLyrics,
    this.onPlaying,
    this.immersive = false,
  });
  final AppState app;
  final MusicActions actions;
  final VoidCallback onQueue;
  final bool queueOpen;
  final VoidCallback? onSearch;
  final VoidCallback? onLyrics;
  final VoidCallback? onPlaying;
  final bool immersive;

  @override
  Widget build(BuildContext context) {
    final player = app.playback;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final empty =
        player.committed == null &&
        player.queue.items.isEmpty &&
        !player.preparing;
    final flat = !immersive && app.bottomStyle == 'bar';
    final narrowScreen = isCompactScreen(context);
    final radius = BorderRadius.circular(flat ? 0 : 16);
    final height = flat || (immersive && narrowScreen) ? 104.0 : 88.0;
    final transportSize = immersive && !narrowScreen ? 48.0 : 44.0;
    final seekPreviewBottom =
        (height + transportSize + _DesktopPlaybackSlider.height) / 2 + 6;
    final artwork = player.artwork;
    return DecoratedBox(
      key: const ValueKey('desktop-playback-controls'),
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: flat
            ? const []
            : [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: theme.brightness == Brightness.dark ? .24 : .08,
                  ),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
      ),
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: colors.outline),
        ),
        clipBehavior: immersive ? Clip.antiAlias : Clip.none,
        child: SizedBox(
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.expand,
            children: [
              if (!immersive && artwork != null)
                IgnorePointer(
                  child: ClipRRect(
                    borderRadius: radius,
                    child: Stack(
                      children: [
                        Positioned(
                          top: -74,
                          bottom: -74,
                          left: 0,
                          width: 260,
                          child: AnimatedOpacity(
                            opacity: theme.brightness == Brightness.dark
                                ? player.playing
                                      ? .50
                                      : .24
                                : player.playing
                                ? .34
                                : .16,
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 800),
                            // Blur paints beyond its layout bounds. Cache the
                            // masked result in a small RepaintBoundary so bar
                            // rebuilds never re-run the blur filter.
                            child: RepaintBoundary(
                              child: ClipRect(
                                child: ShaderMask(
                                  blendMode: BlendMode.dstIn,
                                  shaderCallback: (rect) =>
                                      const LinearGradient(
                                        colors: [
                                          Colors.white,
                                          Color(0x40FFFFFF),
                                          Colors.transparent,
                                        ],
                                        stops: [0, .24, 1],
                                      ).createShader(rect),
                                  child: FittedBox(
                                    fit: BoxFit.cover,
                                    child: ImageFiltered(
                                      imageFilter: ui.ImageFilter.blur(
                                        sigmaX: 9,
                                        sigmaY: 9,
                                        tileMode: ui.TileMode.clamp,
                                      ),
                                      child: Artwork(
                                        artwork,
                                        key: ValueKey(artwork),
                                        size: 80,
                                        radius: 0,
                                        gaplessPlayback: true,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: immersive
                      ? (narrowScreen ? 12 : 20)
                      : MediaQuery.sizeOf(context).width <= 1050
                      ? 16
                      : 24,
                  vertical: 0,
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final layout = DesktopPlayerLayout(
                      width: constraints.maxWidth,
                      immersive: immersive,
                      touch: narrowScreen,
                      hasComments: player.committed?.entry != null,
                      playSize: transportSize,
                    );
                    final toolSize = layout.iconSize;
                    final transport = PlaybackTransport(
                      app: app,
                      size: transportSize,
                      buttonSize: layout.transportButtonSize,
                      gap: layout.transportGap,
                    );
                    final volume = _volume(
                      context,
                      slide: layout.volumeSlider,
                      width: layout.volumeWidth,
                      iconSize: toolSize,
                    );
                    final queueLabel = queueOpen ? '关闭播放队列' : '打开播放队列';
                    final queue = IconButton(
                      tooltip: queueLabel,
                      style: _playerIconStyle(
                        context,
                        size: toolSize,
                        selected: queueOpen,
                      ),
                      onPressed: onQueue,
                      isSelected: queueOpen,
                      icon: Icon(
                        PhosphorIconsRegular.queue,
                        semanticLabel: queueLabel,
                        size: 20,
                        color: queueOpen ? colors.secondary : null,
                      ),
                    );
                    final lyrics = IconButton(
                      tooltip: immersive ? '退出沉浸歌词' : '沉浸歌词',
                      style: _playerIconStyle(context, size: toolSize),
                      onPressed: empty ? null : onLyrics,
                      icon: Text(
                        '词',
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: immersive
                              ? colors.secondary
                              : empty
                              ? colors.onSurface.withValues(alpha: .38)
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    );
                    final favorite = _favorite(context, size: toolSize);
                    final options = _options(
                      context,
                      extras: layout.extras,
                      volumeSlider: layout.volumeSlider,
                      size: toolSize,
                      showVolume: layout.volume,
                      showQueue: layout.queue,
                      showFavorite: layout.favorite,
                      showComments: layout.comments,
                    );
                    final extraControls = [
                      _rate(size: toolSize),
                      IconButton(
                        tooltip: player.sleep.active
                            ? '睡眠定时 · ${_sleepStatusShort(app)}'
                            : '睡眠定时',
                        style: _playerIconStyle(context, size: toolSize),
                        onPressed: actions.sleep,
                        icon: Icon(
                          player.sleep.active
                              ? PhosphorIconsFill.moon
                              : PhosphorIconsRegular.moon,
                          size: 19,
                          color: player.sleep.active ? colors.secondary : null,
                        ),
                      ),
                    ];
                    if (immersive) {
                      return Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          MusicSeekbar(
                            app: app,
                            inline: true,
                            wideLabels: true,
                          ),
                          Transform.translate(
                            offset: const Offset(0, -3),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      PlaybackModeButton(app: app),
                                      if (layout.volume) volume,
                                      if (layout.extras) ...extraControls,
                                    ],
                                  ),
                                ),
                                transport,
                                Expanded(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      if (layout.queue) queue,
                                      if (layout.favorite) favorite,
                                      if (layout.comments)
                                        _comments(context, size: toolSize),
                                      lyrics,
                                      options,
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(
                          child: empty
                              ? _playerEntry(
                                  context,
                                  tooltip: '搜索音乐',
                                  onPressed: onSearch,
                                  child: const Row(
                                    children: [
                                      SizedBox.square(
                                        dimension: 44,
                                        child: Icon(
                                          PhosphorIconsRegular.headphones,
                                          size: 22,
                                        ),
                                      ),
                                      SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          '选择一首音乐，开始聆听',
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : Row(
                                  children: [
                                    Expanded(child: _nowPlaying(context)),
                                    if (layout.favorite) favorite,
                                  ],
                                ),
                        ),
                        SizedBox(width: layout.gap),
                        SizedBox(
                          width: layout.centerWidth,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    PlaybackModeButton(app: app),
                                    SizedBox(width: layout.transportGap),
                                    transport,
                                    SizedBox(
                                      width:
                                          layout.transportButtonSize +
                                          layout.transportGap,
                                    ),
                                  ],
                                ),
                              ),
                              MusicSeekbar(
                                app: app,
                                inline: true,
                                previewBottom: seekPreviewBottom,
                              ),
                            ],
                          ),
                        ),
                        SizedBox(width: layout.gap),
                        Expanded(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              if (layout.volume) volume,
                              if (layout.extras) ...extraControls,
                              if (layout.comments)
                                _comments(context, size: toolSize),
                              if (layout.queue) queue,
                              options,
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _nowPlaying(BuildContext context) {
    final player = app.playback;
    final theme = Theme.of(context);
    return _playerEntry(
      context,
      tooltip: '打开正在播放',
      onPressed: onPlaying ?? () => app.navigate(AppPage.player),
      child: Row(
        children: [
          Artwork(
            player.artwork,
            key: _playingArtworkKey(app),
            size: MediaQuery.sizeOf(context).width <= 1050 ? 40 : 48,
            gaplessPlayback: true,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Builder(
                  builder: (context) => Text(
                    player.title,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: DefaultTextStyle.of(context).style.color,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  player.artists.isNotEmpty
                      ? player.artists.join(' / ')
                      : player.committed?.entry?.uploader ?? '—',
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Color.lerp(
                      theme.colorScheme.onSurfaceVariant,
                      theme.colorScheme.onSurface,
                      .2,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _playerEntry(
    BuildContext context, {
    required String tooltip,
    required VoidCallback? onPressed,
    required Widget child,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: TextButton(
        onPressed: onPressed,
        style:
            desktopControlFeedback(
              context,
              desktopButtonStyle(context),
              fillOnInteraction: false,
            ).copyWith(
              alignment: AlignmentDirectional.centerStart,
              padding: const WidgetStatePropertyAll(EdgeInsets.zero),
              mouseCursor: WidgetStateMouseCursor.clickable,
              foregroundColor: WidgetStateProperty.fromMap({
                WidgetState.disabled: null,
                WidgetState.pressed: Color.lerp(
                  colors.secondary,
                  colors.onSurface,
                  .25,
                ),
                WidgetState.hovered: colors.secondary,
                WidgetState.any: colors.onSurface,
              }),
            ),
        child: child,
      ),
    );
  }

  Widget _volume(
    BuildContext context, {
    required bool slide,
    required double width,
    required double iconSize,
  }) {
    final player = app.playback;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: player.volume == 0 ? '取消静音' : '静音',
          style: _playerIconStyle(context, size: iconSize),
          isSelected: player.volume == 0,
          onPressed: player.toggleMute,
          icon: Icon(
            player.volume == 0
                ? PhosphorIconsRegular.speakerSlash
                : PhosphorIconsRegular.speakerHigh,
            size: 20,
          ),
        ),
        if (slide)
          SizedBox(
            width: width - iconSize,
            child: _DesktopPlaybackSlider(
              label: '音量',
              value: player.volume,
              onChanged: player.setVolume,
              format: (value) => '${(value * 100).round()}%',
            ),
          ),
      ],
    );
  }

  Widget _favorite(BuildContext context, {double size = _playerIconSize}) {
    final entry = app.playback.committed?.entry;
    final favorite = entry != null && app.library.isSourceFavorite(entry.ref);
    return IconButton(
      style: _playerIconStyle(context, size: size),
      tooltip: favorite ? '取消收藏' : '收藏歌曲',
      isSelected: favorite,
      onPressed: entry == null
          ? null
          : () => actions.perform(() => app.toggleFavorite(entry)),
      icon: Icon(
        favorite ? PhosphorIconsFill.heart : PhosphorIconsRegular.heart,
        color: favorite ? Theme.of(context).colorScheme.secondary : null,
        size: 21,
      ),
    );
  }

  Widget _comments(BuildContext context, {double size = _playerIconSize}) =>
      IconButton(
        tooltip: '查看评论',
        style: _playerIconStyle(context, size: size),
        onPressed: actions.playingComments,
        icon: const Icon(PhosphorIconsRegular.chatCircleText, size: 20),
      );

  Widget _rate({double size = _playerIconSize}) => Builder(
    builder: (context) {
      final active = (app.playback.rate - 1.0).abs() > 0.001;
      return DesktopPopupMenuButton<double>(
        tooltip: active
            ? '播放倍速 · ${_formatRateLabel(app.playback.rate)}'
            : '播放倍速',
        icon: Icon(
          PhosphorIconsRegular.speedometer,
          size: 19,
          color: active ? Theme.of(context).colorScheme.secondary : null,
        ),
        style: _playerIconBase(size),
        onSelected: app.playback.setRate,
        itemBuilder: (_) => [
          for (final rate in [.5, .75, 1.0, 1.25, 1.5, 2.0])
            CheckedPopupMenuItem(
              value: rate,
              checked: app.playback.rate == rate,
              child: Text('$rate ×'),
            ),
        ],
      );
    },
  );

  Widget _options(
    BuildContext context, {
    required bool extras,
    required bool volumeSlider,
    required double size,
    required bool showVolume,
    required bool showQueue,
    required bool showFavorite,
    bool showComments = true,
    VoidCallback? onNavigateAway,
  }) {
    final entry = app.playback.committed?.entry;
    final playingSongId =
        app.playback.committed?.item.songId ??
        (entry == null ? null : app.library.versionForRef(entry.ref)?.songId);
    final favorite = entry != null && app.library.isSourceFavorite(entry.ref);
    if (isCompactScreen(context)) {
      return IconButton(
        tooltip: '更多播放选项',
        style: _playerIconBase(math.max(48, size)),
        icon: const Icon(PhosphorIconsRegular.dotsThree, size: 22),
        onPressed: () => _openMobileOptions(
          context,
          entry: entry,
          playingSongId: playingSongId,
          favorite: favorite,
          showQueue: showQueue,
          showFavorite: showFavorite,
          showComments: showComments,
          onNavigateAway: onNavigateAway,
        ),
      );
    }
    return DesktopPopupMenuButton<VoidCallback>(
      tooltip: '更多播放选项',
      icon: const Icon(PhosphorIconsRegular.dotsThree, size: 21),
      style: _playerIconBase(size),
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        if (!showQueue)
          PopupMenuItem(value: onQueue, child: const Text('打开播放队列')),
        if (!showComments && entry != null)
          PopupMenuItem(
            value: actions.playingComments,
            child: const Text('查看评论'),
          ),
        if (!showFavorite && entry != null)
          PopupMenuItem(
            value: () => actions.perform(() => app.toggleFavorite(entry)),
            child: Text(favorite ? '取消收藏' : '收藏歌曲'),
          ),
        if (entry != null)
          PopupMenuItem(
            value: () => actions.addSourceToPlaylist(entry),
            child: const Text('加入歌单'),
          ),
        if (entry != null)
          PopupMenuItem(
            value: () => actions.actSource('parts', entry),
            child: const Text('分 P 与来源详情'),
          ),
        PopupMenuItem(
          value: () => actions.versions(),
          child: const Text('播放版本'),
        ),
        if (playingSongId != null)
          PopupMenuItem(
            value: actions.playingCatalogue,
            child: const Text('匹配 / 更换标准封面…'),
          ),
        PopupMenuItem(value: actions.quality, child: const Text('音质与音轨')),
        if (!immersive && onLyrics != null && app.playback.committed != null)
          PopupMenuItem(value: onLyrics, child: const Text('沉浸歌词')),
        PopupMenuItem(value: actions.lyrics, child: const Text('选择 / 导入歌词')),
        PopupMenuItem(value: actions.calibration, child: const Text('校准歌词时间')),
        PopupMenuItem(
          value: () {
            const order = ['original', 'simplified', 'traditional'];
            final next =
                order[(order.indexOf(app.lyricsScript) + 1) % order.length];
            app.setPreference('lyricsScript', next);
          },
          child: Text('简繁转换（${lyricsScriptLabels[app.lyricsScript] ?? '原样'}）'),
        ),
        PopupMenuItem(value: actions.lyricsSettings, child: const Text('歌词设置')),
        if (actions.onFloating != null)
          PopupMenuItem(
            value: actions.floatingSettings,
            child: const Text('桌面歌词显示'),
          ),
        if (!volumeSlider || !showVolume)
          PopupMenuItem(
            value: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('音量'),
                content: ListenableBuilder(
                  listenable: app.playback,
                  builder: (context, _) =>
                      _volume(context, slide: true, width: 224, iconSize: 36),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ),
            child: const Text('音量'),
          ),
        if (!extras) ...[
          PopupMenuItem(value: actions.sleep, child: const Text('睡眠定时')),
          for (final rate in [.5, .75, 1.0, 1.25, 1.5, 2.0])
            PopupMenuItem(
              value: () => app.playback.setRate(rate),
              child: Text('倍速 $rate ×'),
            ),
        ],
        PopupMenuItem(value: app.playback.stop, child: const Text('停止播放')),
        if (!immersive)
          PopupMenuItem(
            value: () => app.setPreference(
              'bottomStyle',
              app.bottomStyle == 'bar' ? 'island' : 'bar',
            ),
            child: Text(app.bottomStyle == 'bar' ? '切换到悬浮播放岛' : '切换到底部长条'),
          ),
      ],
    );
  }

  static const _mobileArtworkLabels = {
    'record': '唱片',
    'square': '方形封面',
    'circle': '圆形封面',
    'wave': '音波',
    'halo': '音环',
  };

  static String _effectiveMobileArtworkStyle(String style) =>
      _mobileArtworkLabels.containsKey(style) ? style : 'record';

  static String _formatRateLabel(double rate) =>
      rate == rate.roundToDouble() ? '${rate.toStringAsFixed(1)}×' : '$rate×';

  static String _sleepStatusShort(AppState app) {
    final player = app.playback;
    if (!player.sleep.active) return '未开启';
    if (player.sleep.currentTrack) return '播完本曲';
    if (player.sleepRemaining != null) {
      return timeLabel(
        Duration(
          seconds: (player.sleepRemaining!.inMilliseconds / 1000).ceil(),
        ),
      );
    }
    return '剩 ${player.sleep.remainingTracks} 首';
  }

  Future<void> _pickMobileRate(BuildContext context) async {
    final chosen = await showMusicSheetOrDialog<double>(
      context,
      (_) => DesktopChoiceDialog(
        title: '播放倍速',
        emptyLabel: '',
        options: [
          for (final rate in [.5, .75, 1.0, 1.25, 1.5, 2.0])
            DesktopChoiceOption(
              value: rate,
              label: _formatRateLabel(rate),
              selected: (app.playback.rate - rate).abs() < 0.001,
            ),
        ],
      ),
    );
    if (chosen != null) {
      mobileHapticSelection();
      await app.playback.setRate(chosen);
    }
  }

  Future<void> _openMobileOptions(
    BuildContext context, {
    required MediaEntry? entry,
    required String? playingSongId,
    required bool favorite,
    required bool showQueue,
    required bool showFavorite,
    required bool showComments,
    VoidCallback? onNavigateAway,
  }) async {
    final effectiveArtwork = _effectiveMobileArtworkStyle(app.artworkStyle);
    final player = app.playback;
    final rateActive = (player.rate - 1.0).abs() > 0.001;
    final sleepActive = player.sleep.active;
    final volumePercent = player.volume == 0
        ? '静音'
        : '${(player.volume * 100).round()}%';
    final qualityBadge = player.committed == null
        ? '默认'
        : compactQualityBadge(player.committed?.track);

    final selected = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      enableDrag: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      constraints: const BoxConstraints(maxWidth: double.infinity),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final colors = theme.colorScheme;
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.84;
        final textScale = MediaQuery.textScalerOf(sheetContext).scale(14) / 14;

        Widget quickTile({
          required String id,
          required IconData icon,
          required String label,
          required String value,
          bool active = false,
        }) => Material(
          color: active
              ? colors.secondaryContainer
              : sheetContext.musicSoftSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: active
                  ? colors.secondary.withValues(alpha: .45)
                  : colors.outlineVariant,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('mobile-option-quick-$id'),
            onTap: () => Navigator.pop(sheetContext, id),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 72),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 10,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      icon,
                      size: 20,
                      color: active ? colors.secondary : colors.onSurface,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: active ? colors.secondary : colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                        color: active
                            ? colors.secondary
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        Widget sectionTitle(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            title,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: colors.onSurfaceVariant,
            ),
          ),
        );

        Widget actionTile({
          required String id,
          required IconData icon,
          required String label,
          String? trailing,
          bool danger = false,
        }) => ListTile(
          minTileHeight: 48,
          leading: Icon(icon, size: 20, color: danger ? colors.error : null),
          title: Text(
            label,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: danger ? colors.error : null,
            ),
          ),
          trailing: trailing == null
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      trailing,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      PhosphorIconsRegular.caretRight,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
          onTap: () => Navigator.pop(sheetContext, id),
        );

        final quickItems = [
          quickTile(
            id: 'rate',
            icon: PhosphorIconsRegular.speedometer,
            label: '倍速',
            value: _formatRateLabel(player.rate),
            active: rateActive,
          ),
          quickTile(
            id: 'sleep',
            icon: sleepActive
                ? PhosphorIconsFill.moon
                : PhosphorIconsRegular.moon,
            label: '睡眠定时',
            value: _sleepStatusShort(app),
            active: sleepActive,
          ),
          quickTile(
            id: 'volume',
            icon: player.volume == 0
                ? PhosphorIconsRegular.speakerSlash
                : PhosphorIconsRegular.speakerHigh,
            label: '播放器音量',
            value: volumePercent,
            active: player.volume == 0,
          ),
          quickTile(
            id: 'quality',
            icon: PhosphorIconsRegular.sliders,
            label: '音质与音轨',
            value: qualityBadge,
          ),
        ];

        return ConstrainedBox(
          key: const ValueKey('mobile-playing-options-sheet'),
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 8),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.onSurfaceVariant.withValues(alpha: .35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Row(
                    children: [
                      if (player.artwork != null) ...[
                        Artwork(
                          player.artwork,
                          size: 44,
                          gaplessPlayback: true,
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              player.committed == null ? '播放选项' : player.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                            if (player.artists.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                player.artists.join(' / '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final fourCol =
                                  constraints.maxWidth >= 340 &&
                                  textScale <= 1.15;
                              if (fourCol) {
                                return Row(
                                  children: [
                                    for (
                                      var i = 0;
                                      i < quickItems.length;
                                      i++
                                    ) ...[
                                      if (i > 0) const SizedBox(width: 8),
                                      Expanded(child: quickItems[i]),
                                    ],
                                  ],
                                );
                              }
                              return Column(
                                children: [
                                  Row(
                                    children: [
                                      Expanded(child: quickItems[0]),
                                      const SizedBox(width: 8),
                                      Expanded(child: quickItems[1]),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(child: quickItems[2]),
                                      const SizedBox(width: 8),
                                      Expanded(child: quickItems[3]),
                                    ],
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                        if (app.immersive) ...[
                          sectionTitle('歌词与互动'),
                          actionTile(
                            id: 'lyrics',
                            icon: PhosphorIconsRegular.textAlignLeft,
                            label: '选择 / 导入歌词',
                          ),
                          actionTile(
                            id: 'calibration',
                            icon: PhosphorIconsRegular.clockCounterClockwise,
                            label: '校准歌词时间',
                            trailing: app.lyricsOffset == 0
                                ? null
                                : '${app.lyricsOffset > 0 ? '+' : ''}${(app.lyricsOffset / 1000).toStringAsFixed(1)}s',
                          ),
                          actionTile(
                            id: 'toggleTranslation',
                            icon: PhosphorIconsRegular.translate,
                            label: '歌词翻译',
                            trailing: app.showTranslation ? '已开启' : '已隐藏',
                          ),
                          actionTile(
                            id: 'lyricsScript',
                            icon: PhosphorIconsRegular.textAa,
                            label: '简繁转换',
                            trailing:
                                lyricsScriptLabels[app.lyricsScript] ?? '原样',
                          ),
                          actionTile(
                            id: 'lyricsSettings',
                            icon: PhosphorIconsRegular.gear,
                            label: '歌词设置',
                          ),
                          if (!showComments && entry != null)
                            actionTile(
                              id: 'comments',
                              icon: PhosphorIconsRegular.chatCircleText,
                              label: '查看评论',
                            ),
                          const Divider(height: 12),
                        ],
                        sectionTitle('版本与来源'),
                        actionTile(
                          id: 'versions',
                          icon: PhosphorIconsRegular.musicNotes,
                          label: '播放版本',
                        ),
                        if (entry != null)
                          actionTile(
                            id: 'parts',
                            icon: PhosphorIconsRegular.listNumbers,
                            label: '分 P 与来源详情',
                          ),
                        if (player.committed != null)
                          actionTile(
                            id: 'details',
                            icon: PhosphorIconsRegular.info,
                            label: '曲目详情',
                          ),
                        if (playingSongId != null)
                          actionTile(
                            id: 'catalogue',
                            icon: PhosphorIconsRegular.disc,
                            label: '匹配 / 更换标准封面…',
                          ),
                        actionTile(
                          id: 'artworkStyle',
                          icon: PhosphorIconsRegular.record,
                          label: '默认封面样式',
                          trailing:
                              _mobileArtworkLabels[effectiveArtwork] ?? '唱片',
                        ),
                        if (!app.immersive) ...[
                          const Divider(height: 12),
                          sectionTitle('歌词与互动'),
                          actionTile(
                            id: 'lyrics',
                            icon: PhosphorIconsRegular.textAlignLeft,
                            label: '选择 / 导入歌词',
                          ),
                          actionTile(
                            id: 'calibration',
                            icon: PhosphorIconsRegular.clockCounterClockwise,
                            label: '校准歌词时间',
                            trailing: app.lyricsOffset == 0
                                ? null
                                : '${app.lyricsOffset > 0 ? '+' : ''}${(app.lyricsOffset / 1000).toStringAsFixed(1)}s',
                          ),
                          actionTile(
                            id: 'toggleTranslation',
                            icon: PhosphorIconsRegular.translate,
                            label: '歌词翻译',
                            trailing: app.showTranslation ? '已开启' : '已隐藏',
                          ),
                          actionTile(
                            id: 'lyricsScript',
                            icon: PhosphorIconsRegular.textAa,
                            label: '简繁转换',
                            trailing:
                                lyricsScriptLabels[app.lyricsScript] ?? '原样',
                          ),
                          actionTile(
                            id: 'lyricsSettings',
                            icon: PhosphorIconsRegular.gear,
                            label: '歌词设置',
                          ),
                          if (!showComments && entry != null)
                            actionTile(
                              id: 'comments',
                              icon: PhosphorIconsRegular.chatCircleText,
                              label: '查看评论',
                            ),
                        ],
                        const Divider(height: 12),
                        sectionTitle('播放与曲目'),
                        if (entry != null)
                          actionTile(
                            id: 'playlist',
                            icon: PhosphorIconsRegular.playlist,
                            label: '加入歌单',
                          ),
                        if (!showFavorite && entry != null)
                          actionTile(
                            id: 'favorite',
                            icon: favorite
                                ? PhosphorIconsFill.heart
                                : PhosphorIconsRegular.heart,
                            label: favorite ? '取消收藏' : '收藏歌曲',
                          ),
                        if (!showQueue)
                          actionTile(
                            id: 'queue',
                            icon: PhosphorIconsRegular.queue,
                            label: '打开播放队列',
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  style: mobilePillButtonStyle(
                                    sheetContext,
                                    height: 48,
                                  ),
                                  onPressed: () =>
                                      Navigator.pop(sheetContext, 'rewind'),
                                  icon: const Icon(
                                    PhosphorIconsRegular.rewind,
                                    size: 18,
                                  ),
                                  label: const Text('后退 10 秒'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  style: mobilePillButtonStyle(
                                    sheetContext,
                                    height: 48,
                                  ),
                                  onPressed: () =>
                                      Navigator.pop(sheetContext, 'forward'),
                                  icon: const Icon(
                                    PhosphorIconsRegular.fastForward,
                                    size: 18,
                                  ),
                                  label: const Text('前进 10 秒'),
                                ),
                              ),
                            ],
                          ),
                        ),
                        actionTile(
                          id: 'stop',
                          icon: PhosphorIconsRegular.stop,
                          label: '停止播放',
                          danger: true,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!context.mounted || selected == null) return;
    switch (selected) {
      case 'queue':
        onQueue();
      case 'comments':
        await actions.playingComments();
      case 'favorite':
        if (entry != null) {
          mobileHapticLight();
          await actions.perform(() => app.toggleFavorite(entry));
        }
      case 'playlist':
        if (entry != null) {
          await actions.addSourceToPlaylist(entry);
        }
      case 'versions':
        await actions.versions();
      case 'parts':
        if (entry != null) {
          await actions.actSource('parts', entry);
        }
      case 'details':
        await showMobileTrackDetailsSheet(
          context,
          app,
          actions,
          onNavigateAway: onNavigateAway,
        );
      case 'catalogue':
        await actions.playingCatalogue();
      case 'quality':
        await actions.quality();
      case 'lyrics':
        await actions.lyrics();
      case 'calibration':
        await actions.calibration();
      case 'toggleTranslation':
        mobileHapticSelection();
        app.setPreference('showTranslation', !app.showTranslation);
      case 'lyricsScript':
        final chosenScript = await showMusicSheetOrDialog<String>(
          context,
          (_) => DesktopChoiceDialog(
            title: '简繁转换',
            emptyLabel: '',
            options: [
              for (final item in lyricsScriptLabels.entries)
                DesktopChoiceOption(
                  value: item.key,
                  label: item.value,
                  selected: app.lyricsScript == item.key,
                ),
            ],
          ),
        );
        if (chosenScript != null) {
          mobileHapticSelection();
          app.setPreference('lyricsScript', chosenScript);
        }
      case 'lyricsSettings':
        await actions.lyricsSettings();
      case 'artworkStyle':
        final currentStyle = _effectiveMobileArtworkStyle(app.artworkStyle);
        final chosen = await showMusicSheetOrDialog<String>(
          context,
          (_) => DesktopChoiceDialog(
            title: '默认封面样式',
            emptyLabel: '',
            options: [
              for (final item in _mobileArtworkLabels.entries)
                DesktopChoiceOption(
                  value: item.key,
                  label: item.value,
                  selected: currentStyle == item.key,
                ),
            ],
          ),
        );
        if (chosen != null) {
          mobileHapticSelection();
          app.setPreference('artworkStyle', chosen);
        }
      case 'rate':
        await _pickMobileRate(context);
      case 'sleep':
        await actions.sleep();
      case 'rewind':
        await app.playback.seek(
          app.playback.position - const Duration(seconds: 10),
        );
      case 'forward':
        await app.playback.seek(
          app.playback.position + const Duration(seconds: 10),
        );
      case 'volume':
        await showModalBottomSheet<void>(
          context: context,
          useRootNavigator: true,
          useSafeArea: true,
          backgroundColor: Theme.of(context).colorScheme.surface,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
          ),
          builder: (sheetContext) => SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Theme.of(sheetContext)
                            .colorScheme
                            .onSurfaceVariant
                            .withValues(alpha: .35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '播放器音量',
                          style: Theme.of(sheetContext).textTheme.titleMedium
                              ?.copyWith(fontSize: 16),
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        style: desktopIconStyle(size: 48),
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: const Icon(PhosphorIconsRegular.x, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  LayoutBuilder(
                    builder: (context, constraints) => ListenableBuilder(
                      listenable: app.playback,
                      builder: (context, _) => _volume(
                        context,
                        slide: true,
                        width: constraints.maxWidth,
                        iconSize: 48,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        );
      case 'stop':
        await app.playback.stop();
    }
  }
}

Future<void> showImmersiveLyrics(
  BuildContext context,
  AppState app, {
  Widget? windowControls,
}) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    settings: const RouteSettings(name: '/lyrics'),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : desktopOverlayMotion,
    reverseTransitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : desktopMotion,
    pageBuilder: (_, _, _) => RepaintBoundary(
      child: _ImmersiveLyrics(app: app, windowControls: windowControls),
    ),
    transitionsBuilder: (_, animation, _, child) => FadeTransition(
      opacity: animation.drive(CurveTween(curve: desktopEnter)),
      child: child,
    ),
  ),
);

class _ImmersiveLyrics extends StatefulWidget {
  const _ImmersiveLyrics({required this.app, this.windowControls});
  final AppState app;
  final Widget? windowControls;

  @override
  State<_ImmersiveLyrics> createState() => _ImmersiveLyricsState();
}

class _ImmersiveLyricsState extends State<_ImmersiveLyrics> {
  AppState get app => widget.app;
  Timer? idle;
  bool hidden = false;
  bool reading = false;
  final focusedTools = <int>{};

  @override
  void initState() {
    super.initState();
    app.playback.addListener(_activity);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _activity();
    });
  }

  @override
  void dispose() {
    idle?.cancel();
    app.playback.removeListener(_activity);
    super.dispose();
  }

  void _activity() {
    idle?.cancel();
    if (hidden) setState(() => hidden = false);
    if (!app.playback.playing || reading || focusedTools.isNotEmpty) return;
    idle = Timer(const Duration(seconds: 3), () {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        setState(() => hidden = true);
      }
    });
  }

  Widget _chrome(int group, Widget child) => Focus(
    canRequestFocus: false,
    onFocusChange: (focus) {
      if (focus) {
        focusedTools.add(group);
      } else {
        focusedTools.remove(group);
      }
      _activity();
    },
    child: IgnorePointer(
      ignoring: hidden,
      child: AnimatedOpacity(
        opacity: hidden ? 0 : 1,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : desktopMotion,
        child: child,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          Navigator.of(context).maybePop(),
    },
    child: Scaffold(
      body: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerHover: (_) => _activity(),
        onPointerDown: (_) => _activity(),
        onPointerSignal: (_) => _activity(),
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          child: ListenableBuilder(
            listenable: Listenable.merge([app, app.playback]),
            builder: (context, _) => _build(context),
          ),
        ),
      ),
    ),
  );

  Widget _build(BuildContext context) {
    final player = app.playback;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final actions = MusicActions(context, app);
    final close = Navigator.of(context).pop;
    return Stack(
      fit: StackFit.expand,
      children: [
        _FluidAmbientBackground(
          app: app,
          artwork: player.artwork,
          immersive: true,
        ),
        SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth > 760;
              final compact = constraints.maxWidth <= 1050;
              final short = constraints.maxHeight <= 620;
              return Column(
                children: [
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        wide ? (compact ? 68 : 72) : 24,
                        short ? 52 : 64,
                        wide ? (compact ? 68 : 72) : 58,
                        short ? 16 : 32,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1280),
                          child: Row(
                            children: [
                              if (wide) ...[
                                Expanded(
                                  flex: 85,
                                  child: Center(
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 460,
                                        maxHeight: 580,
                                      ),
                                      child: Column(
                                        children: [
                                          Expanded(
                                            child: Center(
                                              child: _PlaybackArtwork(
                                                app: app,
                                                maximum: 336,
                                              ),
                                            ),
                                          ),
                                          SizedBox(
                                            height: short
                                                ? 12
                                                : compact
                                                ? 16
                                                : 24,
                                          ),
                                          _chrome(
                                            0,
                                            Column(
                                              children: [
                                                Text(
                                                  player.title,
                                                  textAlign: TextAlign.center,
                                                  maxLines: short ? 1 : 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: theme
                                                      .textTheme
                                                      .titleLarge
                                                      ?.copyWith(
                                                        fontSize: short
                                                            ? 20
                                                            : (constraints.maxWidth *
                                                                      .017)
                                                                  .clamp(
                                                                    20,
                                                                    28,
                                                                  ),
                                                      ),
                                                ),
                                                SizedBox(
                                                  height: short ? 6 : 10,
                                                ),
                                                Text(
                                                  player.artists.isNotEmpty
                                                      ? player.artists.join(
                                                          ' / ',
                                                        )
                                                      : player
                                                                .committed
                                                                ?.entry
                                                                ?.uploader ??
                                                            '歌手未提供',
                                                  style: theme
                                                      .textTheme
                                                      .bodyLarge
                                                      ?.copyWith(
                                                        color: colors
                                                            .onSurfaceVariant,
                                                      ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                if (player.committed?.entry
                                                    case final entry?) ...[
                                                  const SizedBox(height: 6),
                                                  TextButton.icon(
                                                    onPressed: () =>
                                                        actions.actSource(
                                                          'parts',
                                                          entry,
                                                        ),
                                                    style: desktopButtonStyle(
                                                      context,
                                                    ),
                                                    icon: const Icon(
                                                      PhosphorIconsRegular
                                                          .television,
                                                      size: 15,
                                                    ),
                                                    label: const Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Text('来源 · B站'),
                                                        SizedBox(width: 4),
                                                        Icon(
                                                          PhosphorIconsRegular
                                                              .arrowSquareOut,
                                                          size: 12,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: compact
                                      ? 32
                                      : (constraints.maxWidth * .06).clamp(
                                          48,
                                          112,
                                        ),
                                ),
                              ],
                              Expanded(
                                flex: compact ? 115 : 120,
                                child: LyricsPane(
                                  app: app,
                                  onChoose: actions.lyrics,
                                  onReadingChanged: (value) {
                                    reading = value;
                                    _activity();
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      isCompactScreen(context) ? 12 : (compact ? 24 : 32),
                      12,
                      isCompactScreen(context) ? 12 : (compact ? 24 : 32),
                      16,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 880),
                      child: _chrome(
                        1,
                        _DesktopPlayerBar(
                          app: app,
                          actions: actions,
                          immersive: true,
                          onLyrics: close,
                          onQueue: () => showDialog<void>(
                            context: context,
                            builder: (context) => Dialog(
                              alignment: Alignment.centerRight,
                              insetPadding: const EdgeInsets.all(16),
                              child: SizedBox(
                                width: 360,
                                child: QueuePane(
                                  app: app,
                                  onClose: Navigator.of(context).pop,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        if (widget.windowControls != null)
          Positioned(top: 0, left: 72, right: 0, child: widget.windowControls!),
        Positioned(
          top: 12 + MediaQuery.paddingOf(context).top,
          left: 24 + MediaQuery.paddingOf(context).left,
          child: _chrome(
            2,
            _roundTool(
              context,
              '退出沉浸歌词',
              PhosphorIconsRegular.caretDown,
              close,
              size: 40,
            ),
          ),
        ),
      ],
    );
  }

  Widget _roundTool(
    BuildContext context,
    String label,
    IconData icon,
    VoidCallback action, {
    double size = 44,
  }) => IconButton.outlined(
    style: desktopIconStyle(size: size).copyWith(
      backgroundColor: WidgetStatePropertyAll(
        context.musicSoftSurface.withValues(alpha: .65),
      ),
      side: WidgetStatePropertyAll(
        BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
    tooltip: label,
    onPressed: action,
    icon: Icon(icon, size: 20),
  );
}

class PlayingPage extends StatelessWidget {
  const PlayingPage({
    super.key,
    required this.app,
    required this.actions,
    required this.onQueue,
    this.onClose,
    this.onLyrics,
    this.windowControls,
  });
  final AppState app;
  final MusicActions actions;
  final VoidCallback onQueue;
  final VoidCallback? onClose;
  final VoidCallback? onLyrics;
  final Widget? windowControls;
  Widget _controls(BuildContext context) {
    final player = app.playback;
    final entry = player.committed?.entry;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MusicSeekbar(app: app, labels: true),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            PlaybackModeButton(app: app),
            IconButton(
              tooltip: '上一首',
              onPressed: player.previous,
              icon: const Icon(PhosphorIconsFill.skipBack, size: 28),
            ),
            const SizedBox(width: 12),
            PlayButton(app: app, size: 64),
            const SizedBox(width: 12),
            IconButton(
              tooltip: '下一首',
              onPressed: player.next,
              icon: const Icon(PhosphorIconsFill.skipForward, size: 28),
            ),
            IconButton(
              tooltip: entry != null && app.library.isSourceFavorite(entry.ref)
                  ? '取消收藏'
                  : '收藏歌曲',
              onPressed: entry == null
                  ? null
                  : () => actions.perform(() => app.toggleFavorite(entry)),
              icon: Icon(
                entry != null && app.library.isSourceFavorite(entry.ref)
                    ? PhosphorIconsFill.heart
                    : PhosphorIconsRegular.heart,
                color: entry != null && app.library.isSourceFavorite(entry.ref)
                    ? Theme.of(context).colorScheme.secondary
                    : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            IconButton(
              tooltip: '后退 10 秒',
              onPressed: () =>
                  player.seek(player.position - const Duration(seconds: 10)),
              icon: const Icon(PhosphorIconsRegular.rewind, size: 20),
            ),
            IconButton(
              tooltip: '前进 10 秒',
              onPressed: () =>
                  player.seek(player.position + const Duration(seconds: 10)),
              icon: const Icon(PhosphorIconsRegular.fastForward, size: 20),
            ),
            TextButton(
              onPressed: actions.quality,
              child: Text(player.committed?.track?.label ?? '音质'),
            ),
            IconButton(
              tooltip: '睡眠定时',
              onPressed: actions.sleep,
              icon: Icon(
                PhosphorIconsRegular.moon,
                color: player.sleep.active
                    ? Theme.of(context).colorScheme.secondary
                    : null,
              ),
            ),
            IconButton(
              tooltip: '播放队列',
              onPressed: onQueue,
              icon: const Icon(PhosphorIconsRegular.queue),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!app.immersive || isCompactScreen(context)) {
      return _NormalPlayingStage(
        app: app,
        actions: actions,
        onQueue: onQueue,
        onClose: onClose,
        onLyrics: onLyrics,
        windowControls: windowControls,
      );
    }
    final player = app.playback;
    final entry = player.committed?.entry;
    final width = MediaQuery.sizeOf(context).width;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(
            children: [
              IconButton(
                tooltip: app.immersive ? '退出沉浸歌词' : '返回浏览',
                autofocus: onClose != null,
                onPressed:
                    onClose ??
                    () {
                      if (app.immersive) {
                        app.immersive = false;
                        app.changed();
                      } else {
                        app.back();
                      }
                    },
                icon: const Icon(PhosphorIconsRegular.caretDown),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  app.immersive ? player.title : '正在播放',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: '选择歌词',
                onPressed: actions.lyrics,
                icon: const Icon(PhosphorIconsRegular.textAlignLeft),
              ),
              IconButton(
                tooltip: app.immersive ? '回到封面' : '沉浸歌词',
                onPressed:
                    onLyrics ??
                    () {
                      app.immersive = !app.immersive;
                      app.changed();
                    },
                icon: Icon(
                  app.immersive
                      ? PhosphorIconsRegular.disc
                      : PhosphorIconsRegular.textAlignLeft,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: width < 760 ? 24 : 48),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final twoColumns = constraints.maxWidth >= 750;
                final artwork = Center(
                  child: _PlaybackArtwork(
                    app: app,
                    maximum: math.min(360, constraints.maxHeight * 0.75),
                  ),
                );
                final details = Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      player.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(fontSize: 32),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      player.artists.isNotEmpty
                          ? player.artists.join(' / ')
                          : entry?.uploader ?? '从搜索、发现或歌库选择歌曲',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 12),
                    if (entry != null)
                      TextButton.icon(
                        onPressed: () => actions.actSource('parts', entry),
                        icon: const Icon(
                          PhosphorIconsRegular.playCircle,
                          size: 18,
                        ),
                        label: const Text('B站来源与分 P'),
                      ),
                    const SizedBox(height: 24),
                    if (app.lyricLines.isNotEmpty)
                      ListenableBuilder(
                        listenable: Listenable.merge([
                          player.progress,
                          app.lyricsView,
                        ]),
                        builder: (context, _) {
                          final index = activeLyricLine(
                            app.lyricLines,
                            player.position,
                            app.lyricsOffset,
                          );
                          return index < 0
                              ? const SizedBox.shrink()
                              : Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: Text(
                                    app.lyricLines[index].text,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyLarge,
                                  ),
                                );
                        },
                      ),
                    _controls(context),
                  ],
                );
                if (app.immersive) {
                  final pane = LyricsPane(app: app, onChoose: actions.lyrics);
                  if (twoColumns) {
                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1280),
                        child: Row(
                          children: [
                            Expanded(flex: 4, child: artwork),
                            const SizedBox(width: 64),
                            Expanded(flex: 6, child: pane),
                          ],
                        ),
                      ),
                    );
                  }
                  return pane;
                }
                if (twoColumns) {
                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: Row(
                        children: [
                          Expanded(child: artwork),
                          const SizedBox(width: 64),
                          Expanded(
                            child: SingleChildScrollView(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 24,
                                ),
                                child: details,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return SingleChildScrollView(
                  child: Column(
                    children: [
                      SizedBox(
                        height: math.min(320, constraints.maxHeight * 0.5),
                        child: artwork,
                      ),
                      const SizedBox(height: 24),
                      details,
                      const SizedBox(height: 24),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
        if (app.immersive)
          Padding(
            padding: EdgeInsets.fromLTRB(
              width < 760 ? 0 : 32,
              0,
              width < 760 ? 0 : 32,
              width < 760 ? 0 : 16,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: BottomPlayer(
                app: app,
                actions: actions,
                onQueue: onQueue,
                mobile: width < 760,
              ),
            ),
          ),
      ],
    );
  }
}

class _NormalPlayingStage extends StatelessWidget {
  const _NormalPlayingStage({
    required this.app,
    required this.actions,
    required this.onQueue,
    this.onClose,
    this.onLyrics,
    this.windowControls,
  });
  final AppState app;
  final MusicActions actions;
  final VoidCallback onQueue;
  final VoidCallback? onClose;
  final VoidCallback? onLyrics;
  final Widget? windowControls;

  @override
  Widget build(BuildContext context) {
    final player = app.playback;
    final theme = Theme.of(context);
    final controls = _DesktopPlayerBar(
      app: app,
      actions: actions,
      onQueue: onQueue,
      onLyrics: onLyrics,
    );
    final lyrics =
        onLyrics ??
        () {
          app.immersive = true;
          app.changed();
        };
    return LayoutBuilder(
      builder: (context, viewport) {
        final compact = isCompactScreen(context);
        final useMobileStage =
            compact || (!isDesktopPlatform && viewport.maxHeight <= 520);
        final short = viewport.maxHeight <= 660;
        final spacing = short ? 8.0 : 24.0;
        final entry = player.committed?.entry;
        final status = player.preparing
            ? '正在准备'
            : player.buffering
            ? '正在缓冲'
            : player.playing
            ? '正在播放'
            : player.hasActiveAudio
            ? '已暂停'
            : '已停止';
        if (useMobileStage) {
          return _buildMobileStage(
            context,
            viewport: viewport,
            controls: controls,
            entry: entry,
            status: status,
          );
        }
        final details = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        PhosphorIconsFill.circle,
                        size: 6,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Text(status, style: theme.textTheme.bodyMedium),
                    ],
                  ),
                ),
                if (player.committed != null && !player.preparing)
                  TextButton(
                    key: const ValueKey('playing-current-quality'),
                    style: desktopButtonStyle(context),
                    onPressed: actions.quality,
                    child: Text(
                      player.committed!.track == null
                          ? 'PCM'
                          : audioTrackDescription(player.committed!.track!),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              player.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: short ? 20 : 28,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              player.artists.isEmpty ? '歌手未提供' : player.artists.join(' / '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const SizedBox(width: 88),
                Expanded(
                  child: Center(
                    child: entry == null
                        ? const SizedBox(height: 36)
                        : TextButton.icon(
                            key: const ValueKey('playing-source'),
                            style: desktopButtonStyle(context),
                            onPressed: () => actions.actSource('parts', entry),
                            icon: const Icon(
                              PhosphorIconsRegular.television,
                              size: 15,
                            ),
                            label: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('来源 · B站'),
                                SizedBox(width: 5),
                                Icon(
                                  PhosphorIconsRegular.arrowSquareOut,
                                  size: 12,
                                ),
                              ],
                            ),
                          ),
                  ),
                ),
                SizedBox(
                  width: 88,
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '沉浸歌词',
                        style: desktopIconStyle(size: 44),
                        onPressed: lyrics,
                        icon: const Text(
                          '词',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      controls._options(
                        context,
                        extras: true,
                        volumeSlider: true,
                        size: 44,
                        showVolume: !short,
                        showQueue: true,
                        showFavorite: true,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            SizedBox(height: spacing),
            MusicSeekbar(app: app, labels: true),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                PlaybackModeButton(app: app),
                const SizedBox(width: 16),
                PlaybackTransport(
                  app: app,
                  size: short && viewport.maxHeight <= 500 ? 52 : 72,
                  gap: 8,
                ),
                const SizedBox(width: 16),
                controls._favorite(context),
              ],
            ),
            SizedBox(height: spacing),
            if (!short) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  controls._volume(
                    context,
                    slide: true,
                    width: 220,
                    iconSize: 36,
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 42,
                    child: Text(
                      player.volume == 0
                          ? '静音'
                          : '${(player.volume * 100).round()}%',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
              SizedBox(height: spacing),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: '后退 10 秒',
                  style: desktopIconStyle(),
                  onPressed: () => player.seek(
                    player.position - const Duration(seconds: 10),
                  ),
                  icon: const Icon(PhosphorIconsRegular.rewind, size: 20),
                ),
                IconButton(
                  tooltip: '前进 10 秒',
                  style: desktopIconStyle(),
                  onPressed: () => player.seek(
                    player.position + const Duration(seconds: 10),
                  ),
                  icon: const Icon(PhosphorIconsRegular.fastForward, size: 20),
                ),
                controls._rate(),
                IconButton(
                  tooltip: player.sleep.active
                      ? '睡眠定时 · ${_DesktopPlayerBar._sleepStatusShort(app)}'
                      : '睡眠定时',
                  style: desktopIconStyle(),
                  onPressed: actions.sleep,
                  icon: Icon(
                    player.sleep.active
                        ? PhosphorIconsFill.moon
                        : PhosphorIconsRegular.moon,
                    size: 20,
                    color: player.sleep.active
                        ? theme.colorScheme.secondary
                        : null,
                  ),
                ),
                IconButton(
                  tooltip: '播放队列',
                  style: desktopIconStyle(),
                  onPressed: onQueue,
                  icon: const Icon(PhosphorIconsRegular.queue, size: 20),
                ),
                if (entry != null) controls._comments(context),
              ],
            ),
          ],
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            _FluidAmbientBackground(
              app: app,
              artwork: player.artwork,
              immersive: false,
              mobile: false,
            ),
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 140, 16),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '返回浏览',
                        style: desktopIconStyle(size: 40),
                        onPressed: onClose ?? app.back,
                        icon: const Icon(
                          PhosphorIconsRegular.arrowLeft,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Text('正在播放', style: theme.textTheme.titleLarge),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text(
                          '${player.queue.items.length} 首音乐 · 慢听',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                    child: LayoutBuilder(
                      builder: (context, area) {
                        final sideBySide = area.maxWidth > 750;
                        final art = Center(
                          child: _PlaybackArtwork(
                            app: app,
                            maximum: sideBySide ? (short ? 304 : 360) : 240,
                            showStyleChip: sideBySide && !short,
                          ),
                        );
                        if (!sideBySide) {
                          return SingleChildScrollView(
                            child: Column(
                              children: [
                                SizedBox(
                                  height: math.min(240, area.maxHeight * .38),
                                  child: art,
                                ),
                                const SizedBox(height: 12),
                                details,
                              ],
                            ),
                          );
                        }
                        final gap = area.maxWidth < 1099 ? 48.0 : 96.0;
                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1120),
                            child: Row(
                              children: [
                                Expanded(child: art),
                                SizedBox(width: gap),
                                SizedBox(
                                  width: math.min(
                                    520,
                                    (area.maxWidth - gap) * .56,
                                  ),
                                  child: SingleChildScrollView(child: details),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
            if (windowControls != null)
              Positioned(top: 0, left: 360, right: 0, child: windowControls!),
          ],
        );
      },
    );
  }

  static String _mobileSourceContext(AppState app) {
    final player = app.playback;
    final current = player.queue.current;
    final item = current?.value ?? player.committed?.item;
    final entry = player.committed?.entry ?? item?.entry;
    final groupTitle = current?.groupTitle?.trim();
    if (groupTitle != null && groupTitle.isNotEmpty) {
      if (current?.groupId != null) return '来自视频 · $groupTitle';
      if (groupTitle.contains('榜')) return '来自榜单 · $groupTitle';
      if (groupTitle.contains('关注')) return '来自关注 · $groupTitle';
      return '来自列表 · $groupTitle';
    }
    final memberId = item?.playlistMemberId;
    if (memberId != null && memberId.isNotEmpty) {
      final playlistName = app.library.playlistNameForMember(memberId);
      if (playlistName != null && playlistName.isNotEmpty) {
        return '来自歌单 · $playlistName';
      }
    }
    final catalogue = item?.catalogue;
    if (catalogue != null) {
      final providerName = switch (catalogue.provider) {
        'netease' => '网易云',
        'qq' => 'QQ音乐',
        'kugou' => '酷狗',
        'kuwo' => '酷我',
        'apple' => 'Apple Music',
        'bilibili' => 'B站',
        _ => catalogue.provider,
      };
      return '来自榜单 · $providerName';
    }
    final uploader = entry?.uploader?.trim();
    if (uploader != null && uploader.isNotEmpty) {
      return 'UP 主 · $uploader';
    }
    if (entry != null) {
      return entry.ref.provider == 'youtube' ? '来自 YouTube' : '来自 B站';
    }
    return '当前队列';
  }

  Widget _buildMobileStage(
    BuildContext context, {
    required BoxConstraints viewport,
    required _DesktopPlayerBar controls,
    required MediaEntry? entry,
    required String status,
  }) {
    final player = app.playback;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lyricsMode = app.immersive;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final minLandscapeWidth = textScale > 1.25 ? 620.0 : 560.0;
    final landscape =
        viewport.maxHeight <= 520 &&
        viewport.maxWidth >= minLandscapeWidth &&
        viewport.maxWidth > viewport.maxHeight * 1.15;
    final shortPortrait = !landscape && viewport.maxHeight <= 560;
    final favorite = entry != null && app.library.isSourceFavorite(entry.ref);
    final sourceContext = _mobileSourceContext(app);
    final playingSongId =
        player.committed?.item.songId ??
        (entry == null ? null : app.library.versionForRef(entry.ref)?.songId);
    final versionCount = playingSongId == null
        ? 0
        : app.library.versions(playingSongId).length;
    final rateActive = (player.rate - 1.0).abs() > 0.001;
    final closePlaying = onClose ?? app.back;

    void handleDismiss() {
      if (lyricsMode) {
        app.immersive = false;
        app.changed();
      } else {
        closePlaying();
      }
    }

    void openTrackDetails() {
      if (player.committed == null && player.title.isEmpty) return;
      unawaited(
        showMobileTrackDetailsSheet(
          context,
          app,
          actions,
          onNavigateAway: onClose,
        ),
      );
    }

    Widget mobileTool({
      required String label,
      required IconData icon,
      required VoidCallback? onTap,
      bool active = false,
    }) => Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: active ? colors.secondary : colors.onSurfaceVariant,
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    color: active ? colors.secondary : colors.onSurfaceVariant,
                    fontWeight: active ? FontWeight.w600 : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final partOrVersionLabel = entry == null
        ? null
        : entry.parts.length > 1
        ? '分 P · ${entry.parts.length}'
        : versionCount > 1
        ? '版本 · $versionCount'
        : entry.ref.provider == 'youtube'
        ? 'YouTube'
        : 'B站来源';

    final statusPills = ListenableBuilder(
      listenable: Listenable.merge([player, player.sleepProgress]),
      builder: (context, _) {
        final sleepActive = player.sleep.active;
        final currentRateActive = (player.rate - 1.0).abs() > 0.001;
        return Wrap(
          alignment: WrapAlignment.start,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 6,
          children: [
            if (player.committed != null && !player.preparing)
              _MobileMetaPill(
                key: const ValueKey('playing-current-quality'),
                label: compactQualityBadge(player.committed!.track),
                onTap: actions.quality,
              ),
            if (entry != null && partOrVersionLabel != null)
              _MobileMetaPill(
                key: const ValueKey('playing-source'),
                icon: entry.parts.length > 1
                    ? PhosphorIconsRegular.listNumbers
                    : PhosphorIconsRegular.television,
                label: partOrVersionLabel,
                onTap: () => actions.actSource('parts', entry),
              ),
            if (currentRateActive)
              _MobileMetaPill(
                key: const ValueKey('playing-rate-pill'),
                icon: PhosphorIconsRegular.speedometer,
                label: _DesktopPlayerBar._formatRateLabel(player.rate),
                highlighted: true,
                onTap: () => controls._pickMobileRate(context),
              ),
            if (sleepActive)
              _MobileMetaPill(
                key: const ValueKey('playing-sleep-pill'),
                icon: PhosphorIconsFill.moon,
                label: _DesktopPlayerBar._sleepStatusShort(app),
                highlighted: true,
                onTap: actions.sleep,
              ),
          ],
        );
      },
    );

    final songMetadata = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: InkWell(
                key: const ValueKey('playing-title'),
                borderRadius: BorderRadius.circular(10),
                onTap: player.title.isEmpty ? null : openTrackDetails,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        player.title,
                        maxLines: landscape ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontSize: landscape ? 18 : 22,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        player.artists.isNotEmpty
                            ? player.artists.join(' / ')
                            : entry?.uploader ?? '歌手未提供',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              key: const ValueKey('playing-favorite'),
              style: _playerIconStyle(context, size: 48),
              tooltip: favorite ? '取消收藏' : '收藏歌曲',
              isSelected: favorite,
              onPressed: entry == null
                  ? null
                  : () {
                      mobileHapticLight();
                      actions.perform(() => app.toggleFavorite(entry));
                    },
              icon: Icon(
                favorite ? PhosphorIconsFill.heart : PhosphorIconsRegular.heart,
                color: favorite ? colors.secondary : null,
                size: 24,
              ),
            ),
          ],
        ),
        if (!landscape || rateActive || player.sleep.active) ...[
          const SizedBox(height: 8),
          statusPills,
        ],
      ],
    );

    final controlPanel = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MusicSeekbar(app: app, labels: true),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            final transportRow = Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                PlaybackModeButton(app: app),
                PlaybackTransport(
                  app: app,
                  size: landscape || shortPortrait ? 52 : 62,
                  gap: landscape
                      ? 8
                      : shortPortrait
                      ? 10
                      : 14,
                ),
                IconButton(
                  style: _playerIconStyle(context, size: 48),
                  tooltip: '加入歌单',
                  onPressed: entry == null
                      ? null
                      : () {
                          mobileHapticSelection();
                          actions.addSourceToPlaylist(entry);
                        },
                  icon: const Icon(PhosphorIconsRegular.playlist, size: 22),
                ),
              ],
            );
            final minWidth = landscape || shortPortrait ? 260.0 : 282.0;
            if (constraints.maxWidth < minWidth) {
              return SizedBox(
                width: constraints.maxWidth,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(width: minWidth, child: transportRow),
                ),
              );
            }
            return transportRow;
          },
        ),
        SizedBox(height: landscape || shortPortrait ? 4 : 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            mobileTool(
              label: lyricsMode ? '封面' : '歌词',
              icon: lyricsMode
                  ? PhosphorIconsRegular.disc
                  : PhosphorIconsRegular.textAlignLeft,
              active: lyricsMode,
              onTap: () {
                mobileHapticSelection();
                app.immersive = !app.immersive;
                app.changed();
              },
            ),
            mobileTool(
              label: '定时',
              icon: player.sleep.active
                  ? PhosphorIconsFill.moon
                  : PhosphorIconsRegular.moon,
              active: player.sleep.active,
              onTap: actions.sleep,
            ),
            if (entry != null)
              mobileTool(
                label: '评论',
                icon: PhosphorIconsRegular.chatCircleText,
                onTap: actions.playingComments,
              ),
            mobileTool(
              label: '队列 (${player.queue.items.length})',
              icon: PhosphorIconsRegular.queue,
              onTap: onQueue,
            ),
          ],
        ),
      ],
    );

    final lyricsArea = LyricsPane(app: app, onChoose: actions.lyrics);

    final headerBar = Column(
      children: [
        if (!landscape) ...[
          const SizedBox(height: 6),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: colors.onSurfaceVariant.withValues(alpha: .35),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
          child: Row(
            children: [
              IconButton(
                tooltip: lyricsMode ? '回到封面' : '返回浏览',
                style: desktopIconStyle(size: 48),
                onPressed: handleDismiss,
                icon: const Icon(PhosphorIconsRegular.caretDown, size: 22),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: lyricsMode
                    ? InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: player.title.isEmpty ? null : openTrackDetails,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 4,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                player.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium,
                              ),
                              Text(
                                player.artists.isEmpty
                                    ? status
                                    : player.artists.join(' / '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      )
                    : Center(
                        child: InkWell(
                          key: const ValueKey('playing-source-context'),
                          borderRadius: BorderRadius.circular(16),
                          onTap:
                              player.committed == null && player.title.isEmpty
                              ? null
                              : openTrackDetails,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    sourceContext,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: .2,
                                    ),
                                  ),
                                ),
                                if (player.committed != null) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    PhosphorIconsRegular.caretRight,
                                    size: 12,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 4),
              controls._options(
                context,
                extras: true,
                volumeSlider: false,
                size: 48,
                showVolume: false,
                showQueue: true,
                showFavorite: true,
                showComments: entry != null,
                onNavigateAway: onClose,
              ),
            ],
          ),
        ),
      ],
    );

    final background = _FluidAmbientBackground(
      app: app,
      artwork: player.artwork,
      immersive: lyricsMode,
      mobile: true,
    );

    return _MobileDismissibleStage(
      key: const ValueKey('mobile-playing-dismissible'),
      allowBodyDrag: !lyricsMode,
      resetOnDismiss: lyricsMode,
      onDismiss: handleDismiss,
      background: background,
      header: Column(
        mainAxisSize: MainAxisSize.min,
        children: [?windowControls, headerBar],
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
        child: landscape
            ? Row(
                children: [
                  Expanded(
                    child: lyricsMode
                        ? lyricsArea
                        : LayoutBuilder(
                            builder: (context, area) {
                              final artMax = math.max(
                                96.0,
                                math.min(
                                  240.0,
                                  math.min(area.maxWidth, area.maxHeight),
                                ),
                              );
                              return Center(
                                child: _PlaybackArtwork(
                                  app: app,
                                  maximum: artMax,
                                  allowTapSwitch: true,
                                  allowSpectrum: true,
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          songMetadata,
                          const SizedBox(height: 8),
                          controlPanel,
                        ],
                      ),
                    ),
                  ),
                ],
              )
            : Column(
                children: [
                  Expanded(
                    child: _MobilePlayingPager(
                      immersive: lyricsMode,
                      onPageChanged: (isLyrics) {
                        if (app.immersive != isLyrics) {
                          app.immersive = isLyrics;
                          app.changed();
                        }
                      },
                      coverPage: LayoutBuilder(
                        builder: (context, area) {
                          final textScale =
                              MediaQuery.textScalerOf(context).scale(14) / 14;
                          final needsScroll =
                              area.maxHeight < 340 || textScale > 1.25;
                          final maxArt = math.min(
                            276.0,
                            math.min(
                              area.maxWidth * 0.78,
                              math.max(128.0, area.maxHeight * 0.50),
                            ),
                          );
                          final lyricPreview = _MobileLyricPreview(
                            app: app,
                            onTap: () {
                              mobileHapticSelection();
                              app.immersive = true;
                              app.changed();
                            },
                          );
                          if (needsScroll) {
                            return SingleChildScrollView(
                              physics: const ClampingScrollPhysics(),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  SizedBox(
                                    height: maxArt,
                                    child: Center(
                                      child: _PlaybackArtwork(
                                        app: app,
                                        maximum: maxArt,
                                        allowTapSwitch: true,
                                        allowSpectrum: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  songMetadata,
                                  const SizedBox(height: 10),
                                  lyricPreview,
                                ],
                              ),
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: Center(
                                  child: _PlaybackArtwork(
                                    app: app,
                                    maximum: maxArt,
                                    allowTapSwitch: true,
                                    allowSpectrum: true,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              songMetadata,
                              const SizedBox(height: 8),
                              lyricPreview,
                            ],
                          );
                        },
                      ),
                      lyricsPage: lyricsArea,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final active in [!lyricsMode, lyricsMode])
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          width: active ? 16 : 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: active
                                ? colors.secondary
                                : colors.outlineVariant,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  controlPanel,
                ],
              ),
      ),
    );
  }
}

class _MobileMetaPill extends StatelessWidget {
  const _MobileMetaPill({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.highlighted = false,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = highlighted ? colors.secondary : colors.onSurfaceVariant;
    return Material(
      color: highlighted
          ? colors.secondaryContainer
          : context.musicSoftSurface.withValues(alpha: .85),
      shape: StadiumBorder(
        side: BorderSide(
          color: highlighted
              ? colors.secondary.withValues(alpha: .42)
              : colors.outlineVariant.withValues(alpha: .8),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 13, color: foreground),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    color: foreground,
                    fontWeight: highlighted ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileLyricPreview extends StatelessWidget {
  const _MobileLyricPreview({required this.app, required this.onTap});

  final AppState app;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([app.playback.progress, app.lyricsView]),
    builder: (context, _) {
      final lines = app.lyricLines;
      if (lines.isEmpty) return const SizedBox.shrink();
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final active = activeLyricLine(
        lines,
        app.playback.position,
        app.lyricsOffset,
      );
      final index = active < 0 ? 0 : active;
      final current = lines[index];
      final primary = current.text.trim().isEmpty ? '♪' : current.text.trim();
      String? secondary;
      if (app.showTranslation &&
          current.translation != null &&
          current.translation!.trim().isNotEmpty) {
        secondary = current.translation!.trim();
      } else if (index + 1 < lines.length) {
        final next = lines[index + 1].text.trim();
        if (next.isNotEmpty) secondary = next;
      }
      final disableMotion = MediaQuery.disableAnimationsOf(context);
      return Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('playing-lyric-preview'),
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: AnimatedSwitcher(
                duration: disableMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: Alignment.centerLeft,
                  children: [...previousChildren, ?currentChild],
                ),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.22),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: Column(
                  key: ValueKey((index, primary, secondary)),
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      primary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w600,
                        height: 1.35,
                      ),
                    ),
                    if (secondary != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        secondary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _MobileDismissibleStage extends StatefulWidget {
  const _MobileDismissibleStage({
    super.key,
    required this.allowBodyDrag,
    this.resetOnDismiss = false,
    required this.onDismiss,
    required this.background,
    required this.header,
    required this.body,
  });

  final bool allowBodyDrag;
  final bool resetOnDismiss;
  final VoidCallback onDismiss;
  final Widget background;
  final Widget header;
  final Widget body;

  @override
  State<_MobileDismissibleStage> createState() =>
      _MobileDismissibleStageState();
}

class _MobileDismissibleStageState extends State<_MobileDismissibleStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _snapController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  final ValueNotifier<({double offset, bool dismissing})> _dragState =
      ValueNotifier((offset: 0.0, dismissing: false));
  double _snapFrom = 0;
  bool _dragging = false;

  double get _dragOffset => _dragState.value.offset;

  void _setDragState({required double offset, required bool dismissing}) {
    _dragState.value = (offset: offset, dismissing: dismissing);
  }

  @override
  void initState() {
    super.initState();
    _snapController.addListener(() {
      if (!mounted) return;
      final t = Curves.easeOutCubic.transform(_snapController.value);
      _setDragState(offset: _snapFrom * (1 - t), dismissing: false);
    });
  }

  @override
  void didUpdateWidget(covariant _MobileDismissibleStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resetOnDismiss != widget.resetOnDismiss &&
        !_dragging &&
        _dragOffset != 0) {
      _snapController.stop();
      _setDragState(offset: 0, dismissing: false);
    }
  }

  @override
  void dispose() {
    _snapController.dispose();
    _dragState.dispose();
    super.dispose();
  }

  void _onDragStart(DragStartDetails _) {
    _snapController.stop();
    _dragging = true;
    if (_dragState.value.dismissing) {
      _setDragState(offset: _dragOffset, dismissing: false);
    }
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    final current = _dragOffset;
    final next = current + details.delta.dy;
    if (next <= 0 && current == 0) return;
    _setDragState(
      offset: next.clamp(0.0, MediaQuery.sizeOf(context).height),
      dismissing: false,
    );
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    final velocity = details.primaryVelocity ?? 0;
    // An upward reversal cancels even after passing the distance threshold.
    final shouldDismiss =
        (_dragOffset >= 108 && velocity >= 0) || velocity >= 420;
    if (shouldDismiss) {
      mobileHapticLight();
      if (widget.resetOnDismiss) {
        _setDragState(offset: 0, dismissing: false);
      } else {
        _setDragState(offset: _dragOffset, dismissing: true);
      }
      widget.onDismiss();
      if (!widget.resetOnDismiss) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _dragging || _dragOffset <= 0) return;
          final route = ModalRoute.of(context);
          final popping = route?.animation?.status == AnimationStatus.reverse;
          if (route == null || (route.isCurrent && !popping)) {
            _snapBack();
          }
        });
      }
      return;
    }
    _snapBack();
  }

  void _onDragCancel() {
    if (!_dragging) return;
    _dragging = false;
    _snapBack();
  }

  void _snapBack() {
    if (_dragOffset <= 0) {
      if (_dragState.value.dismissing) {
        _setDragState(offset: 0, dismissing: false);
      }
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _setDragState(offset: 0, dismissing: false);
      return;
    }
    _snapFrom = _dragOffset;
    _setDragState(offset: _dragOffset, dismissing: false);
    _snapController.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = math.max(1.0, MediaQuery.sizeOf(context).height);
    final stage = RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.background,
          SafeArea(
            child: Column(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onVerticalDragStart: _onDragStart,
                  onVerticalDragUpdate: _onDragUpdate,
                  onVerticalDragEnd: _onDragEnd,
                  onVerticalDragCancel: _onDragCancel,
                  child: widget.header,
                ),
                Expanded(
                  child: widget.allowBodyDrag
                      ? GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onVerticalDragStart: _onDragStart,
                          onVerticalDragUpdate: _onDragUpdate,
                          onVerticalDragEnd: _onDragEnd,
                          onVerticalDragCancel: _onDragCancel,
                          child: widget.body,
                        )
                      : widget.body,
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return ValueListenableBuilder<({double offset, bool dismissing})>(
      valueListenable: _dragState,
      child: stage,
      builder: (context, drag, child) {
        final offset = drag.offset;
        final shifted = offset > 0;
        final activeDrag = shifted && !drag.dismissing;
        final progress = activeDrag
            ? (offset / (screenHeight * 0.45)).clamp(0.0, 1.0)
            : 0.0;
        final radius = 20.0 * progress;
        return ColoredBox(
          color: activeDrag
              ? Colors.black.withValues(
                  alpha: (1 - progress * 0.45).clamp(0.2, 1),
                )
              : Colors.transparent,
          child: Transform.translate(
            offset: shifted ? Offset(0, offset) : Offset.zero,
            child: ClipRRect(
              clipBehavior: activeDrag && radius >= 0.5
                  ? Clip.hardEdge
                  : Clip.none,
              borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
              child: child,
            ),
          ),
        );
      },
    );
  }
}

class _MobilePlayingPager extends StatefulWidget {
  const _MobilePlayingPager({
    required this.immersive,
    required this.onPageChanged,
    required this.coverPage,
    required this.lyricsPage,
  });

  final bool immersive;
  final ValueChanged<bool> onPageChanged;
  final Widget coverPage;
  final Widget lyricsPage;

  @override
  State<_MobilePlayingPager> createState() => _MobilePlayingPagerState();
}

class _MobilePlayingPagerState extends State<_MobilePlayingPager> {
  late final PageController _controller = PageController(
    initialPage: widget.immersive ? 1 : 0,
  );
  bool _animatingToProp = false;

  @override
  void didUpdateWidget(covariant _MobilePlayingPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.immersive != widget.immersive && _controller.hasClients) {
      final target = widget.immersive ? 1 : 0;
      if (_controller.page?.round() != target) {
        _animatingToProp = true;
        _controller
            .animateToPage(
              target,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              if (mounted) _animatingToProp = false;
            });
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageView(
    controller: _controller,
    onPageChanged: (page) {
      if (!_animatingToProp) {
        widget.onPageChanged(page == 1);
      }
    },
    children: [widget.coverPage, widget.lyricsPage],
  );
}

/// Pre-bakes a blurred cover backdrop into a tiny GPU-resident [ui.Image]
/// (64x64) so the playback page renders a soft static backdrop with zero
/// per-frame offscreen blur passes.
class _AmbientBackdropCache {
  static const int _basePx = 64;
  static const int _maxEntries = 6;
  static final Map<String, ui.Image> _cache = {};

  static ImageProvider? providerFor(String? url) {
    if (url == null || url.isEmpty) return null;
    try {
      final targetPixels = artworkTargetPixels(80, devicePixelRatio: 2.5);
      if (url.startsWith('data:image/')) {
        return ResizeImage.resizeIfNeeded(
          targetPixels,
          null,
          MemoryImage(dataArtworkBytes(url)),
        );
      }
      final displayUrl = sizedArtworkUrl(url, pixelSize: targetPixels) ?? url;
      return ResizeImage.resizeIfNeeded(
        targetPixels,
        null,
        ArtworkNetworkImage(
          displayUrl,
          headers: artworkRequestHeaders(displayUrl),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  static ui.Image? getCached(String url) {
    final existing = _cache.remove(url);
    if (existing == null) return null;
    _cache[url] = existing;
    return existing.clone();
  }

  static ui.Image bakeSync(String url, ui.Image source) {
    final cached = getCached(url);
    if (cached != null) return cached;

    final base = _bakeBase(source);
    _cache[url] = base;
    while (_cache.length > _maxEntries) {
      final oldestKey = _cache.keys.first;
      _cache.remove(oldestKey)?.dispose();
    }
    return base.clone();
  }

  static ui.Image _bakeBase(ui.Image source) {
    const dim = _basePx;
    const size = Size(dim * 1.0, dim * 1.0);
    const rect = Rect.fromLTWH(0, 0, dim * 1.0, dim * 1.0);
    final sourceSize = Size(source.width.toDouble(), source.height.toDouble());
    final fitted = applyBoxFit(BoxFit.cover, sourceSize, size);
    final src = Alignment.center.inscribe(
      fitted.source,
      Offset.zero & sourceSize,
    );
    final dst = Alignment.center.inscribe(fitted.destination, rect);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, rect);
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..imageFilter = ui.ImageFilter.blur(
        sigmaX: 6.5,
        sigmaY: 6.5,
        tileMode: ui.TileMode.clamp,
      );
    canvas.drawImageRect(source, src, dst, paint);
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(dim, dim);
    } finally {
      picture.dispose();
    }
  }
}

class _BakedBackdropImage extends StatefulWidget {
  const _BakedBackdropImage({
    super.key,
    required this.image,
    required this.opacity,
  });

  final ui.Image image;
  final double opacity;

  @override
  State<_BakedBackdropImage> createState() => _BakedBackdropImageState();
}

class _BakedBackdropImageState extends State<_BakedBackdropImage> {
  late ui.Image _image;

  @override
  void initState() {
    super.initState();
    _image = widget.image.clone();
  }

  @override
  void didUpdateWidget(covariant _BakedBackdropImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.image, widget.image)) {
      _image.dispose();
      _image = widget.image.clone();
    }
  }

  @override
  void dispose() {
    _image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: Transform.scale(
      scale: 1.24,
      child: RawImage(
        image: _image,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.low,
        opacity: AlwaysStoppedAnimation<double>(widget.opacity),
      ),
    ),
  );
}

class _FluidAmbientBackground extends StatefulWidget {
  const _FluidAmbientBackground({
    required this.app,
    required this.artwork,
    this.immersive = false,
    this.mobile = false,
  });

  final AppState app;
  final String? artwork;
  final bool immersive;
  final bool mobile;

  @override
  State<_FluidAmbientBackground> createState() =>
      _FluidAmbientBackgroundState();
}

class _FluidAmbientBackgroundState extends State<_FluidAmbientBackground> {
  ImageStream? _imageStream;
  ImageStreamListener? _imageListener;
  String? _requestedUrl;
  String? _backdropUrl;
  ui.Image? _backdrop;

  void _clearStream() {
    if (_imageStream != null && _imageListener != null) {
      _imageStream!.removeListener(_imageListener!);
    }
    _imageStream = null;
    _imageListener = null;
  }

  void _replaceBackdrop(String? url, ui.Image? next) {
    final prev = _backdrop;
    _backdrop = next;
    _backdropUrl = url;
    prev?.dispose();
  }

  void _resolveArtwork(String? url, {required bool allowSetState}) {
    final normalized = (url == null || url.isEmpty) ? null : url;
    if (normalized == _requestedUrl) return;
    _requestedUrl = normalized;
    _clearStream();

    if (normalized == null) {
      _replaceBackdrop(null, null);
      if (allowSetState && mounted) setState(() {});
      return;
    }

    final cached = _AmbientBackdropCache.getCached(normalized);
    if (cached != null) {
      _replaceBackdrop(normalized, cached);
      if (allowSetState && mounted) setState(() {});
      return;
    }

    final provider = _AmbientBackdropCache.providerFor(normalized);
    if (provider == null) {
      _replaceBackdrop(null, null);
      if (allowSetState && mounted) setState(() {});
      return;
    }

    var resolvingSync = true;
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (ImageInfo info, bool syncCall) {
        try {
          if (!mounted || _requestedUrl != normalized) return;
          final baked = _AmbientBackdropCache.bakeSync(normalized, info.image);
          _replaceBackdrop(normalized, baked);
          if ((!syncCall || allowSetState) && mounted) {
            setState(() {});
          }
        } finally {
          info.dispose();
        }
      },
      onError: (Object _, StackTrace? _) {
        if (!mounted || _requestedUrl != normalized) return;
        _replaceBackdrop(null, null);
        if ((!resolvingSync || allowSetState) && mounted) setState(() {});
      },
    );
    _imageStream = stream;
    _imageListener = listener;
    try {
      stream.addListener(listener);
    } finally {
      resolvingSync = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _resolveArtwork(widget.artwork, allowSetState: false);
  }

  @override
  void didUpdateWidget(covariant _FluidAmbientBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.artwork != widget.artwork) {
      _resolveArtwork(widget.artwork, allowSetState: false);
    }
  }

  @override
  void dispose() {
    _clearStream();
    _replaceBackdrop(null, null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final baseOpacity = isDark ? 0.30 : 0.20;
    final backdrop = _backdrop;

    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: context.musicBackground),
        if (widget.artwork != null)
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRect(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 500),
                  layoutBuilder: (currentChild, previousChildren) => Stack(
                    fit: StackFit.expand,
                    children: [...previousChildren, ?currentChild],
                  ),
                  child: backdrop == null
                      ? const SizedBox.expand(key: ValueKey('empty'))
                      : _BakedBackdropImage(
                          key: ValueKey(_backdropUrl),
                          image: backdrop,
                          opacity: baseOpacity,
                        ),
                ),
              ),
            ),
          ),
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: widget.immersive
                    ? const Alignment(-0.25, -0.35)
                    : const Alignment(0, -0.35),
                radius: 1.18,
                colors: [
                  colors.secondary.withValues(
                    alpha: isDark
                        ? (widget.immersive ? 0.20 : 0.15)
                        : (widget.immersive ? 0.12 : 0.09),
                  ),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: widget.mobile
                    ? [
                        context.musicBackground.withValues(
                          alpha: isDark
                              ? (widget.immersive ? 0.32 : 0.36)
                              : (widget.immersive ? 0.48 : 0.54),
                        ),
                        context.musicBackground.withValues(
                          alpha: isDark
                              ? (widget.immersive ? 0.20 : 0.18)
                              : (widget.immersive ? 0.34 : 0.32),
                        ),
                        context.musicBackground.withValues(
                          alpha: isDark ? 0.72 : 0.78,
                        ),
                        context.musicBackground.withValues(
                          alpha: isDark ? 0.94 : 0.96,
                        ),
                      ]
                    : [
                        context.musicBackground.withValues(
                          alpha: isDark ? 0.34 : 0.42,
                        ),
                        context.musicBackground.withValues(
                          alpha: isDark ? 0.24 : 0.34,
                        ),
                        context.musicBackground.withValues(
                          alpha: isDark ? 0.50 : 0.58,
                        ),
                        context.musicBackground.withValues(
                          alpha: isDark ? 0.86 : 0.88,
                        ),
                      ],
                stops: const [0, 0.35, 0.74, 1],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PlaybackArtwork extends StatefulWidget {
  const _PlaybackArtwork({
    required this.app,
    this.maximum = 360,
    this.allowTapSwitch = true,
    this.allowSpectrum = true,
    this.showStyleChip = false,
  });
  final AppState app;
  final double maximum;
  final bool allowTapSwitch;
  final bool allowSpectrum;
  final bool showStyleChip;
  @override
  State<_PlaybackArtwork> createState() => _ArtworkState();
}

class _ArtworkState extends State<_PlaybackArtwork>
    with TickerProviderStateMixin {
  static const _styleNames = {
    'record': '唱片',
    'square': '方形封面',
    'circle': '圆形封面',
    'wave': '音波',
    'halo': '音环',
  };
  static const _modes = ['record', 'square', 'circle', 'wave', 'halo'];

  late final AnimationController rotation = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 24),
  );
  late final AnimationController _visualizer = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  )..addListener(_checkSpectrumDecay);
  late final AnimationController _styleToast = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1350),
  );
  late Listenable _spectrumRepaint = Listenable.merge([
    widget.app.pcm,
    _visualizer,
  ]);
  final List<double> _smoothedLevels = List<double>.filled(48, 0.04);
  Animation<double>? _routeAnimation;
  bool _wantsRotation = false;
  bool _wantsVisualizer = false;
  bool _lastPlaying = false;
  String _lastStyle = 'record';
  String? _toastLabel;

  bool get _nativePcmAllowed => widget.allowSpectrum && Platform.isWindows;
  bool get _routeSettled =>
      _routeAnimation == null ||
      _routeAnimation!.status == AnimationStatus.completed;

  void _syncAnimations() {
    if (_wantsRotation && _routeSettled) {
      if (!rotation.isAnimating) rotation.repeat();
    } else {
      rotation.stop(canceled: false);
    }
    if (_wantsVisualizer && _routeSettled) {
      if (!_visualizer.isAnimating) _visualizer.repeat();
    } else {
      _visualizer.stop(canceled: false);
    }
  }

  void _onRouteStatusChanged(AnimationStatus _) => _syncAnimations();

  void _checkSpectrumDecay() {
    if (_lastPlaying || !['wave', 'halo'].contains(_lastStyle)) return;
    if (_smoothedLevels.every((v) => v <= 0.045)) {
      _smoothedLevels.fillRange(0, _smoothedLevels.length, 0.04);
      _wantsVisualizer = false;
      _visualizer.stop(canceled: false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextRoute = ModalRoute.of(context)?.animation;
    if (_routeAnimation != nextRoute) {
      _routeAnimation?.removeStatusListener(_onRouteStatusChanged);
      _routeAnimation = nextRoute;
      _routeAnimation?.addStatusListener(_onRouteStatusChanged);
      _syncAnimations();
    }
    widget.app.setPcmView(
      this,
      _nativePcmAllowed && TickerMode.valuesOf(context).enabled,
    );
  }

  @override
  void didUpdateWidget(covariant _PlaybackArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app != widget.app) {
      oldWidget.app.setPcmView(this, false);
      _spectrumRepaint = Listenable.merge([widget.app.pcm, _visualizer]);
    }
    widget.app.setPcmView(
      this,
      _nativePcmAllowed && TickerMode.valuesOf(context).enabled,
    );
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatusChanged);
    widget.app.setPcmView(this, false);
    _visualizer.removeListener(_checkSpectrumDecay);
    rotation.dispose();
    _visualizer.dispose();
    _styleToast.dispose();
    super.dispose();
  }

  void _cycleStyle(String current) {
    final next = _modes[(_modes.indexOf(current) + 1) % _modes.length];
    mobileHapticSelection();
    widget.app.switchArtworkStyle(next);
    final label = _styleNames[next] ?? next;
    setState(
      () => _toastLabel = widget.app.hasTemporaryArtworkStyle
          ? '$label · 临时'
          : label,
    );
    _styleToast.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final rawStyle = app.currentArtworkStyle;
    final style = _modes.contains(rawStyle) ? rawStyle : 'record';
    final defaultStyle = AppState.normalizeArtworkStyle(app.artworkStyle);
    final temporary = app.hasTemporaryArtworkStyle;
    final playing = app.playback.playing;
    final tickerOn = TickerMode.valuesOf(context).enabled;
    final dpr = MediaQuery.devicePixelRatioOf(context);

    _lastPlaying = playing;
    _lastStyle = style;
    final spectrumStyle = ['wave', 'halo'].contains(style);
    final needsDecay =
        !playing && spectrumStyle && _smoothedLevels.any((v) => v > 0.045);
    _wantsRotation =
        playing && ['record', 'circle', 'halo'].contains(style) && tickerOn;
    _wantsVisualizer =
        (playing && ['wave', 'halo', 'circle'].contains(style) || needsDecay) &&
        tickerOn &&
        widget.allowSpectrum;
    if (!_wantsVisualizer && !playing && spectrumStyle) {
      _smoothedLevels.fillRange(0, _smoothedLevels.length, 0.04);
    }
    _syncAnimations();

    final next = _modes[(_modes.indexOf(style) + 1) % _modes.length];
    final artworkUrl = app.playback.artwork;

    return LayoutBuilder(
      builder: (context, constraints) {
        final chipReserve = widget.showStyleChip && widget.allowTapSwitch
            ? 44.0
            : 0.0;
        final availableHeight = math.max(
          0.0,
          constraints.maxHeight - chipReserve,
        );
        final size = math
            .min(
              widget.maximum,
              math.min(
                constraints.maxWidth * (widget.allowTapSwitch ? 0.86 : 0.94),
                availableHeight,
              ),
            )
            .clamp(0.0, 460.0)
            .toDouble();

        Widget visual;
        if (style == 'record') {
          final discSize = size * 0.94;
          final labelSize = discSize * 0.48;
          final vinylCacheWidth = (discSize * 1.06 * dpr).round().clamp(
            256,
            768,
          );
          final disc = RepaintBoundary(
            child: SizedBox(
              width: discSize,
              height: discSize,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: ClipOval(
                      child: Transform.scale(
                        scale: 1.06,
                        child: Image.asset(
                          'assets/vinyl-black-red.webp',
                          fit: BoxFit.contain,
                          cacheWidth: vinylCacheWidth,
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: ExcludeSemantics(
                      child: CustomPaint(
                        painter: _VinylGroovesPainter(isDark: isDark),
                      ),
                    ),
                  ),
                  if (labelSize > 6) _VinylLabel(size: labelSize),
                ],
              ),
            ),
          );
          final shadowSpread = playing ? 36.0 : 22.0;
          final shadowDim = discSize + shadowSpread * 2;
          visual = SizedBox.square(
            dimension: size,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Positioned(
                  top: (size - shadowDim) / 2 + (playing ? 16 : 10),
                  left: (size - shadowDim) / 2,
                  width: shadowDim,
                  height: shadowDim,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            Colors.black.withValues(
                              alpha: playing ? 0.36 : 0.22,
                            ),
                            Colors.black.withValues(
                              alpha: playing ? 0.20 : 0.11,
                            ),
                            Colors.transparent,
                          ],
                          stops: const [0.58, 0.78, 1.0],
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox.square(
                  dimension: discSize,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      RepaintBoundary(
                        child: AnimatedBuilder(
                          animation: rotation,
                          child: disc,
                          builder: (_, child) => Transform.rotate(
                            angle: rotation.value * math.pi * 2,
                            child: child,
                          ),
                        ),
                      ),
                      // Stationary vinyl sheen + rim highlight keep the black
                      // disc crisp on dark themes and make spin unmistakable.
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ExcludeSemantics(
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: _VinylSheenPainter(isDark: isDark),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (size >= 110)
                  Positioned(
                    top: -size * 0.03,
                    right: size * 0.01,
                    child: IgnorePointer(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: playing ? 1.0 : 0.0),
                        duration: const Duration(milliseconds: 420),
                        curve: Curves.easeOutBack,
                        builder: (_, engaged, _) => CustomPaint(
                          size: Size(size * 0.34, size * 0.48),
                          painter: _VinylTonearmPainter(
                            engaged: engaged,
                            metallic: isDark
                                ? const Color(0xFFE3DDD4)
                                : const Color(0xFF524D48),
                            accent: colors.secondary,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        } else if (['wave', 'halo'].contains(style)) {
          final isHalo = style == 'halo';
          final centerSize = size * 0.48;
          visual = RepaintBoundary(
            child: SizedBox.square(
              dimension: size,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: ExcludeSemantics(
                      child: CustomPaint(
                        painter: _SpectrumPainter(
                          repaint: _spectrumRepaint,
                          pcm: app.pcm,
                          pulse: _visualizer,
                          smoothed: _smoothedLevels,
                          halo: isHalo,
                          playing: playing,
                          useNativePcm: _nativePcmAllowed,
                          rate: app.playback.rate,
                          volume: app.playback.volume,
                          positionMs: () =>
                              app.playback.position.inMilliseconds,
                          primaryColor: colors.secondary,
                          secondaryColor: colors.onSurface.withValues(
                            alpha: isDark ? 0.85 : 0.72,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (isHalo && size > 0) ...[
                    IgnorePointer(
                      child: SizedBox.square(
                        dimension: centerSize + (playing ? 44 : 24),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: [
                                colors.secondary.withValues(
                                  alpha: playing ? 0.26 : 0.10,
                                ),
                                Colors.transparent,
                              ],
                              stops: const [0.55, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),
                    RepaintBoundary(
                      child: AnimatedBuilder(
                        animation: rotation,
                        builder: (_, child) => Transform.rotate(
                          angle: rotation.value * math.pi * 2,
                          child: child,
                        ),
                        child: RepaintBoundary(
                          child: artworkUrl != null && artworkUrl.isNotEmpty
                              ? Artwork(
                                  artworkUrl,
                                  key: _playingArtworkKey(app),
                                  size: centerSize,
                                  radius: centerSize / 2,
                                  label: '正在播放的歌曲封面',
                                  gaplessPlayback: true,
                                )
                              : _VinylLabel(size: centerSize),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        } else if (style == 'circle') {
          final artDim = size * 0.90;
          final shadowDim = artDim + (playing ? 56.0 : 34.0);
          visual = SizedBox.square(
            dimension: size,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: _visualizer,
                    child: Container(
                      width: artDim + 18,
                      height: artDim + 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: colors.secondary.withValues(
                            alpha: playing ? 0.28 : 0.08,
                          ),
                          width: 1.5,
                        ),
                        gradient: RadialGradient(
                          colors: [
                            colors.secondary.withValues(
                              alpha: playing ? 0.14 : 0.03,
                            ),
                            Colors.transparent,
                          ],
                          stops: const [0.72, 1.0],
                        ),
                      ),
                    ),
                    builder: (_, child) {
                      final wave = playing
                          ? (0.5 +
                                0.5 * math.sin(_visualizer.value * math.pi * 6))
                          : 0.0;
                      return Transform.scale(
                        scale: 0.97 + wave * 0.05,
                        child: child,
                      );
                    },
                  ),
                ),
                Positioned(
                  top: (size - shadowDim) / 2 + (playing ? 14 : 8),
                  left: (size - shadowDim) / 2,
                  width: shadowDim,
                  height: shadowDim,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            Colors.black.withValues(
                              alpha: playing ? 0.26 : 0.16,
                            ),
                            Colors.transparent,
                          ],
                          stops: const [0.58, 1.0],
                        ),
                      ),
                    ),
                  ),
                ),
                RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: rotation,
                    builder: (_, child) => Transform.rotate(
                      angle: rotation.value * math.pi * 2,
                      child: child,
                    ),
                    child: RepaintBoundary(
                      child: Artwork(
                        artworkUrl,
                        size: artDim,
                        radius: artDim / 2,
                        label: '正在播放的歌曲封面',
                        gaplessPlayback: true,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        } else {
          visual = AnimatedScale(
            scale: playing ? 1.0 : 0.88,
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutBack,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 360),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: playing ? 0.32 : 0.16,
                    ),
                    blurRadius: playing ? 38 : 18,
                    offset: Offset(0, playing ? 18 : 8),
                  ),
                  BoxShadow(
                    color: colors.secondary.withValues(
                      alpha: playing ? 0.18 : 0.04,
                    ),
                    blurRadius: playing ? 44 : 16,
                    spreadRadius: playing ? 2 : 0,
                  ),
                ],
              ),
              child: Artwork(
                artworkUrl,
                size: size,
                radius: 18,
                label: '正在播放的歌曲封面',
                gaplessPlayback: true,
              ),
            ),
          );
        }

        final visualKey = ['record', 'wave'].contains(style)
            ? ValueKey<Object?>(style)
            : ValueKey<Object?>((style, artworkUrl));

        final animatedVisual = AnimatedSwitcher(
          duration: const Duration(milliseconds: 360),
          switchInCurve: Curves.linear,
          switchOutCurve: Curves.linear,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: const Interval(0.0, 0.78, curve: Curves.easeOut),
            ),
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.86, end: 1.0).animate(
                CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
              ),
              child: child,
            ),
          ),
          child: KeyedSubtree(key: visualKey, child: visual),
        );

        final switchable = widget.allowTapSwitch
            ? Semantics(
                button: true,
                label: temporary
                    ? '封面样式：${_styleNames[style]}（临时，默认：${_styleNames[defaultStyle]}），点击切换为${_styleNames[next]}'
                    : '封面样式：${_styleNames[style]}，点击切换为${_styleNames[next]}',
                child: InkWell(
                  key: const ValueKey('playing-artwork-switch'),
                  borderRadius: BorderRadius.circular(
                    style == 'square' ? 18 : size / 2,
                  ),
                  splashColor: colors.secondary.withValues(alpha: 0.12),
                  highlightColor: Colors.transparent,
                  onTap: () => _cycleStyle(style),
                  child: animatedVisual,
                ),
              )
            : Semantics(image: true, label: '正在播放的歌曲封面', child: animatedVisual);

        final stage = Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            switchable,
            if (_nativePcmAllowed && ['wave', 'halo'].contains(style))
              Positioned(
                bottom: 6,
                left: 8,
                right: 8,
                child: ListenableBuilder(
                  listenable: app.pcm,
                  builder: (context, _) {
                    final error = app.pcm.error;
                    if (error == null) return const SizedBox.shrink();
                    return Center(
                      child: Material(
                        color: colors.surfaceContainerHigh.withValues(
                          alpha: 0.90,
                        ),
                        shape: StadiumBorder(
                          side: BorderSide(color: colors.outlineVariant),
                        ),
                        child: TextButton(
                          key: const ValueKey('pcm-error-retry'),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                          ),
                          onPressed: app.retryPcm,
                          child: Text(
                            '$error · 重试',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (_toastLabel != null)
              Positioned(
                bottom: 8,
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _styleToast,
                    builder: (context, child) {
                      final t = _styleToast.value;
                      final double opacity;
                      if (t <= 0 || t >= 1) {
                        opacity = 0;
                      } else if (t < 0.14) {
                        opacity = t / 0.14;
                      } else if (t > 0.76) {
                        opacity = (1 - t) / 0.24;
                      } else {
                        opacity = 1;
                      }
                      if (opacity <= 0.01) return const SizedBox.shrink();
                      return Opacity(
                        opacity: opacity.clamp(0.0, 1.0),
                        child: child,
                      );
                    },
                    child: Container(
                      key: const ValueKey('artwork-style-toast'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: colors.inverseSurface.withValues(alpha: 0.86),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        _toastLabel!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onInverseSurface,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );

        if (!widget.showStyleChip || !widget.allowTapSwitch) {
          return stage;
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            stage,
            const SizedBox(height: 12),
            Tooltip(
              message: temporary
                  ? '临时样式，默认：${_styleNames[defaultStyle]}；点击切换为${_styleNames[next]}'
                  : '点击切换为${_styleNames[next]}',
              child: Material(
                color: context.musicSoftSurface.withValues(alpha: 0.72),
                shape: StadiumBorder(
                  side: BorderSide(
                    color: colors.outlineVariant.withValues(alpha: 0.75),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('playing-artwork-style-chip'),
                  onTap: () => _cycleStyle(style),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          switch (style) {
                            'record' => PhosphorIconsRegular.vinylRecord,
                            'wave' => PhosphorIconsRegular.waveform,
                            'halo' => PhosphorIconsRegular.disc,
                            'circle' => PhosphorIconsRegular.circle,
                            _ => PhosphorIconsRegular.square,
                          },
                          size: 14,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          temporary
                              ? '${_styleNames[style] ?? '唱片'} · 临时'
                              : _styleNames[style] ?? '唱片',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: temporary
                                ? colors.secondary
                                : colors.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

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
