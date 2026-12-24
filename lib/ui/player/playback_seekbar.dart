import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../theme.dart';
import '../widgets.dart';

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
    final slider = DesktopPlaybackSlider(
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

class DesktopPlaybackSlider extends StatefulWidget {
  const DesktopPlaybackSlider({
    super.key,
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
  State<DesktopPlaybackSlider> createState() => _DesktopPlaybackSliderState();
}

class _DesktopPlaybackSliderState extends State<DesktopPlaybackSlider> {
  static const inset = 6.0;
  final focus = FocusNode();
  double? hoverX;
  double? dragValue;

  @override
  void didUpdateWidget(DesktopPlaybackSlider oldWidget) {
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
      height: compact ? 48.0 : DesktopPlaybackSlider.height,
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
