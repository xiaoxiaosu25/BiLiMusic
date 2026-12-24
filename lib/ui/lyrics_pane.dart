import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, ScrollDirection;
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:studio_lyrics/studio_lyrics.dart';

import '../app_state.dart';
import 'theme.dart';
import 'widgets.dart';

class _LyricSpringCurve extends Curve {
  _LyricSpringCurve({
    double stiffness = 148,
    double damping = 22.0,
    this.endTime = 0.94,
    this.maxOvershoot = 1.028,
  }) : _simulation = SpringSimulation(
         SpringDescription(mass: 1.0, stiffness: stiffness, damping: damping),
         0,
         1,
         0,
       );

  final SpringSimulation _simulation;
  final double endTime;
  final double maxOvershoot;

  @override
  double transformInternal(double t) {
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    final end = _simulation.x(endTime);
    if (end.abs() < 1e-6) return t;
    return (_simulation.x(t * endTime) / end).clamp(0.0, maxOvershoot);
  }
}

final _lyricScrollSpringFluid = _LyricSpringCurve(
  stiffness: 148,
  damping: 22.0,
  endTime: 0.94,
  maxOvershoot: 1.022,
);
final _lyricScrollSpringCalm = _LyricSpringCurve(
  stiffness: 132,
  damping: 24.5,
  endTime: 0.96,
  maxOvershoot: 1.005,
);
final _lyricFocusSpring = _LyricSpringCurve(
  stiffness: 192,
  damping: 21.5,
  endTime: 0.90,
  maxOvershoot: 1.018,
);
final _lyricWaveSpring = _LyricSpringCurve(
  stiffness: 158,
  damping: 20.8,
  endTime: 0.94,
  maxOvershoot: 1.025,
);

/// Frame-synchronized local clock that extrapolates between the playback
/// controller's throttled (~120ms) progress updates so word-by-word karaoke
/// sweeps and interlude dots render at native VSync (60/120fps).
///
/// Extrapolation automatically pauses after [_maxExtrapolateMs] without a fresh
/// engine sample so buffering stalls never drift ahead and widget tests using
/// `pumpAndSettle` settle promptly.
class _SmoothLyricClock extends ChangeNotifier {
  _SmoothLyricClock(TickerProvider vsync) {
    _ticker = vsync.createTicker(_onTick);
  }

  static const _maxExtrapolateMs = 260;

  late final Ticker _ticker;
  Duration? _anchorTick;
  Duration _elapsed = Duration.zero;
  int _anchorPosMs = 0;
  int _lastPositionMs = -1;
  double _rate = 1.0;
  bool _playing = false;
  bool _enabled = false;
  bool _disposed = false;

  void configure({
    required bool playing,
    required bool enabled,
    required double rate,
  }) {
    final changed = _playing != playing || _enabled != enabled;
    _playing = playing;
    _enabled = enabled;
    _rate = rate;
    if (!_playing || !_enabled) {
      _stopTicker();
    } else if (changed && _lastPositionMs >= 0) {
      _anchorTick = null;
      _elapsed = Duration.zero;
      _ensureRunning();
    }
  }

  void syncSample(int positionMs, {required bool playing}) {
    final wasPlaying = _playing;
    _playing = playing;
    final moved = positionMs != _lastPositionMs;
    _lastPositionMs = positionMs;
    _anchorPosMs = positionMs;
    if (_playing && _enabled) {
      if (moved || !wasPlaying) {
        _anchorTick = null;
        _elapsed = Duration.zero;
        _ensureRunning();
      }
    } else {
      _stopTicker();
    }
    if (!_disposed) notifyListeners();
  }

  void notifyOffsetChanged() {
    if (!_disposed) notifyListeners();
  }

  int currentTimeMs(AppState app) {
    final baseMs = app.playback.position.inMilliseconds;
    if (_playing &&
        _enabled &&
        _lastPositionMs == baseMs &&
        (_ticker.isActive || _elapsed > Duration.zero)) {
      final extra = (_elapsed.inMilliseconds * app.playback.rate).round().clamp(
        0,
        _maxExtrapolateMs,
      );
      return _anchorPosMs + extra - app.lyricsOffset;
    }
    return baseMs - app.lyricsOffset;
  }

  void _ensureRunning() {
    if (_disposed || _ticker.isActive) return;
    _ticker.start();
  }

  void _stopTicker() {
    _anchorTick = null;
    _elapsed = Duration.zero;
    if (_ticker.isActive) _ticker.stop();
  }

  void _pauseAtCap() {
    _anchorTick = null;
    if (_elapsed.inMilliseconds > _maxExtrapolateMs) {
      _elapsed = const Duration(milliseconds: _maxExtrapolateMs);
    }
    if (_ticker.isActive) _ticker.stop();
  }

  void _onTick(Duration elapsed) {
    if (_disposed) return;
    if (!_playing || !_enabled) {
      _stopTicker();
      notifyListeners();
      return;
    }
    _anchorTick ??= elapsed;
    _elapsed = elapsed - _anchorTick!;
    final scaledMs = (_elapsed.inMilliseconds * _rate).round();
    if (_elapsed.inMilliseconds >= _maxExtrapolateMs ||
        scaledMs >= _maxExtrapolateMs) {
      _pauseAtCap();
      notifyListeners();
      return;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker.dispose();
    super.dispose();
  }
}

class LyricsPane extends StatefulWidget {
  const LyricsPane({
    super.key,
    required this.app,
    required this.onChoose,
    this.onReadingChanged,
    this.onBackgroundTap,
  });
  final AppState app;
  final VoidCallback onChoose;
  final ValueChanged<bool>? onReadingChanged;
  final VoidCallback? onBackgroundTap;
  @override
  State<LyricsPane> createState() => _LyricsPaneState();
}

typedef _LyricsLayout = ({
  Size size,
  TextStyle style,
  TextScaler scaler,
  TextDirection direction,
  bool translated,
  String alignment,
  String script,
  String motionStyle,
});

class _LyricsPaneState extends State<LyricsPane> with TickerProviderStateMixin {
  static const _inset = 10.0;
  static const _focusFraction = 0.5;
  final _scroll = ItemScrollController();
  final _itemPositions = ItemPositionsListener.create();
  late final _SmoothLyricClock _smoothClock = _SmoothLyricClock(this);
  Timer? _manualTimer;
  bool _manual = false;
  int _active = -1;
  int _browsingIndex = 0;
  int _transitionEpoch = 0;
  int _transitionDirection = 1;
  Object? _listIdentity;
  String? _ref;
  (int, _LyricsLayout, Duration)? _followTarget;
  int _followRevision = 0;
  final Map<int, GlobalKey> _rowBodyKeys = <int, GlobalKey>{};

  void _registerRowBodyKey(int index, GlobalKey key) {
    _rowBodyKeys[index] = key;
  }

  void _unregisterRowBodyKey(int index, GlobalKey key) {
    if (_rowBodyKeys[index] == key) _rowBodyKeys.remove(index);
  }

  @override
  void initState() {
    super.initState();
    widget.app.playback.progress.addListener(_progress);
    widget.app.lyricsView.addListener(_onLyricsViewChanged);
    _itemPositions.itemPositions.addListener(_onVisiblePositionsChanged);
    _smoothClock.syncSample(
      widget.app.playback.position.inMilliseconds,
      playing: widget.app.playback.playing,
    );
  }

  @override
  void didUpdateWidget(covariant LyricsPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app.playback != widget.app.playback) {
      oldWidget.app.playback.progress.removeListener(_progress);
      widget.app.playback.progress.addListener(_progress);
    }
    if (oldWidget.app.lyricsView != widget.app.lyricsView) {
      oldWidget.app.lyricsView.removeListener(_onLyricsViewChanged);
      widget.app.lyricsView.addListener(_onLyricsViewChanged);
    }
  }

  void _onLyricsViewChanged() {
    _smoothClock.notifyOffsetChanged();
  }

  void _onVisiblePositionsChanged() {
    if (!_manual || !mounted) return;
    final lines = widget.app.lyricLines;
    if (lines.isEmpty) return;
    final positions = _itemPositions.itemPositions.value;
    if (positions.isEmpty) return;
    var bestIndex = _browsingIndex;
    var bestDist = double.infinity;
    for (final pos in positions) {
      final lineIndex = pos.index - 1;
      if (lineIndex < 0 || lineIndex >= lines.length) continue;
      final center = (pos.itemLeadingEdge + pos.itemTrailingEdge) / 2;
      final dist = (center - _focusFraction).abs();
      if (dist < bestDist) {
        bestDist = dist;
        bestIndex = lineIndex;
      }
    }
    if (bestIndex != _browsingIndex) {
      setState(() => _browsingIndex = bestIndex);
    }
  }

  int _activeLine() {
    final app = widget.app;
    return activeLyricLine(
      app.lyricLines,
      app.playback.position,
      app.lyricsOffset,
    );
  }

  void _progress() {
    _smoothClock.syncSample(
      widget.app.playback.position.inMilliseconds,
      playing: widget.app.playback.playing,
    );
    if (_activeLine() != _active) setState(() {});
  }

  void _resumeFollowing() {
    _manualTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _manual = false;
      _followTarget = null;
    });
    widget.onReadingChanged?.call(false);
  }

  void _scheduleCenter(
    int active,
    _LyricsLayout layout,
    Duration motion,
    LyricLine line,
  ) {
    final request = (active, layout, motion);
    final previous = _followTarget;
    if (_manual || previous == request || layout.size.isEmpty) return;
    _followTarget = request;
    final revision = ++_followRevision;
    final animate = previous?.$2 == layout && previous?.$1 != active;
    final scrollCurve = layout.motionStyle == 'fluid'
        ? _lyricScrollSpringFluid
        : _lyricScrollSpringCalm;

    bool stillFollowing() =>
        mounted &&
        !_manual &&
        _followTarget != null &&
        _followRevision == revision;

    final target = math.max(0, active);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!stillFollowing() || !_scroll.isAttached) return;
      if (_centerLaidOutText(
        animate ? motion : Duration.zero,
        target,
        scrollCurve,
      )) {
        return;
      }

      // Long seeks can land outside the lazy viewport. Jump straight to the
      // destination without starting a second list animation.
      final painter = TextPainter(
        text: TextSpan(
          text: _displayText(line),
          style: layout.style.copyWith(fontWeight: FontWeight.w800),
        ),
        textDirection: layout.direction,
        textScaler: layout.scaler,
      )..layout(maxWidth: math.max(0, layout.size.width - 2 * _inset));
      final alignment =
          (_focusFraction - (_inset + painter.height / 2) / layout.size.height)
              .clamp(0.0, 0.75);
      painter.dispose();
      _scroll.jumpTo(index: target + 1, alignment: alignment);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (stillFollowing()) {
          _centerLaidOutText(Duration.zero, target, scrollCurve);
        }
      });
    });
  }

  bool _centerLaidOutText(Duration motion, int target, Curve curve) {
    final context = _rowBodyKeys[target]?.currentContext;
    final box = context?.findRenderObject();
    if (context == null || box is! RenderBox || !box.hasSize) return false;
    final position = Scrollable.of(context).position;
    final viewport = RenderAbstractViewport.of(box) as RenderBox;
    final center = box.localToGlobal(
      box.size.center(Offset.zero),
      ancestor: viewport,
    );
    final targetY = viewport.size.height * _focusFraction;
    final offset = (position.pixels + center.dy - targetY).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final distance = (offset - position.pixels).abs();
    if (distance < .5) {
      if (position.isScrollingNotifier.value) position.jumpTo(position.pixels);
      return true;
    }
    if (motion == Duration.zero || distance > position.viewportDimension * .7) {
      position.jumpTo(offset);
    } else {
      unawaited(position.animateTo(offset, duration: motion, curve: curve));
    }
    return true;
  }

  int _seekTargetMs(LyricLine line) {
    final raw = line.startMs! + widget.app.lyricsOffset;
    final durationMs = widget.app.playback.duration.inMilliseconds;
    if (durationMs > 0) return raw.clamp(0, durationMs);
    return math.max(0, raw);
  }

  Future<void> _seekToLine(LyricLine line) async {
    if (line.startMs == null) return;
    mobileHapticSelection();
    await widget.app.playback.seek(Duration(milliseconds: _seekTargetMs(line)));
    _resumeFollowing();
  }

  int _estimateMidDotStartMs(LyricLine line) {
    final start = line.startMs!;
    if (line.text.trim().isEmpty) return start;
    if (line.words.isNotEmpty) {
      final last = line.words.last;
      final lastEnd = last.durationMs != null && last.durationMs! > 0
          ? last.startMs + last.durationMs! + 250
          : last.startMs + 650;
      return math.max(start + 1200, lastEnd);
    }
    if (line.durationMs != null && line.durationMs! > 0) {
      return start + line.durationMs! + 250;
    }
    final charCount = line.text.trim().runes.length;
    final estimatedDuration = (charCount * 220).clamp(2800, 5200);
    return start + estimatedDuration;
  }

  bool _needsClockForActiveLine(
    List<LyricLine> lines,
    int active,
    bool timed,
    String karaokeMode,
  ) {
    if (!timed || lines.isEmpty) return false;
    if (active < 0) {
      return (lines.first.startMs ?? 0) >= 4000;
    }
    if (active >= lines.length) return false;
    final line = lines[active];
    if (karaokeMode == 'smart' && line.text.trim().isNotEmpty) return true;
    if (karaokeMode == 'exact' && line.words.isNotEmpty) return true;
    final nextStartMs = active + 1 < lines.length
        ? lines[active + 1].startMs
        : null;
    if (nextStartMs != null && line.startMs != null) {
      final midDotStartMs = _estimateMidDotStartMs(line);
      if ((line.text.trim().isEmpty && nextStartMs - line.startMs! >= 2500) ||
          (nextStartMs - midDotStartMs >= 3200)) {
        return true;
      }
    }
    return false;
  }

  @override
  void dispose() {
    widget.app.playback.progress.removeListener(_progress);
    widget.app.lyricsView.removeListener(_onLyricsViewChanged);
    _itemPositions.itemPositions.removeListener(_onVisiblePositionsChanged);
    _manualTimer?.cancel();
    _smoothClock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.app,
      widget.app.playback,
      widget.app.lyricsView,
    ]),
    builder: (context, _) {
      final app = widget.app;
      final lines = app.lyricLines;
      final listIdentity = app.lyricListIdentity;
      final active = _activeLine();
      final ref = app.playback.committed?.entry?.ref.key;
      var trackReset = false;
      if (ref != _ref || !identical(listIdentity, _listIdentity)) {
        trackReset = true;
        _ref = ref;
        _listIdentity = listIdentity;
        _followTarget = null;
        _browsingIndex = 0;
        _transitionEpoch = 0;
        _transitionDirection = 1;
        if (_manual) {
          _manual = false;
          _manualTimer?.cancel();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_manual) widget.onReadingChanged?.call(false);
          });
        }
      }
      if (!trackReset && active != _active && _active >= 0 && active >= 0) {
        final delta = active - _active;
        if (delta.abs() <= 3) {
          _transitionEpoch++;
          _transitionDirection = delta > 0 ? 1 : -1;
        }
      }
      _active = active;

      final theme = Theme.of(context);
      final isDark = theme.brightness == Brightness.dark;
      final compact = isCompactScreen(context);
      final disableMotion = MediaQuery.disableAnimationsOf(context);
      final tickerEnabled = TickerMode.valuesOf(context).enabled;
      final timed = lines.isNotEmpty && lines.first.startMs != null;
      final karaokeMode = app.lyricsKaraokeMode;
      final highlightStyle = app.lyricsHighlightStyle;
      final motionStyle = app.lyricsMotionStyle;
      final isFluid = motionStyle == 'fluid';

      final needsClock = _needsClockForActiveLine(
        lines,
        active,
        timed,
        karaokeMode,
      );
      _smoothClock.configure(
        playing: app.playback.playing && lines.isNotEmpty && needsClock,
        enabled: !disableMotion && tickerEnabled,
        rate: app.playback.rate,
      );

      if (lines.isEmpty) {
        final lease = app.playback.committed;
        final entry = lease?.entry;
        final choices = app.lyricCandidates.isNotEmpty;
        return EmptyMessage(
          app.lyricsBusy
              ? '正在查找歌词'
              : app.playback.committed == null
              ? '还没有正在播放的歌曲'
              : app.lyricsError != null
              ? '歌词暂时无法读取'
              : choices
              ? '请选择匹配的歌词'
              : '还没有这首歌的歌词',
          detail:
              app.lyricsError ??
              (app.playback.committed == null
                  ? '选择歌曲后，歌词会显示在这里。'
                  : '可以选择候选，或导入 LRC 和文本。'),
          icon: PhosphorIconsRegular.textAlignLeft,
          action: lease == null
              ? null
              : Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: widget.onChoose,
                      child: Text(choices ? '选择歌词候选' : '查找 / 导入歌词'),
                    ),
                    if (entry != null &&
                        app.lyricsError != null &&
                        !app.lyricsBusy)
                      TextButton(
                        onPressed: () {
                          if (app.playback.committed?.entry?.ref == entry.ref) {
                            app.findAutomaticLyrics(entry);
                          }
                        },
                        child: const Text('重试查找'),
                      ),
                  ],
                ),
        );
      }

      final alignCenter = app.lyricsAlignment == 'center';
      final motion = disableMotion
          ? Duration.zero
          : Duration(milliseconds: isFluid ? 460 : 420);
      final baseFontSize = app.lyricsFontSize;
      final mainStyle = TextStyle(
        fontSize: baseFontSize,
        height: compact ? 1.36 : 1.33,
        letterSpacing: -0.3,
      );
      final translationStyle = TextStyle(
        fontSize: (baseFontSize * 0.52).clamp(13.0, 18.0),
        height: 1.44,
        letterSpacing: 0.0,
      );
      final rowVerticalPadding = isFluid
          ? (baseFontSize * 0.28).clamp(6.0, 12.0)
          : (baseFontSize * 0.34).clamp(8.0, 14.0);
      final target = math.max(0, active);
      final showTranslation = app.showTranslation;

      return LayoutBuilder(
        builder: (context, size) {
          final fadeEdge = math.min(
            compact ? 72.0 : 68.0,
            size.maxHeight * (size.maxHeight >= 380 ? 0.16 : 0.10),
          );
          if (timed) {
            _scheduleCenter(
              active,
              (
                size: size.biggest,
                style: DefaultTextStyle.of(context).style.merge(mainStyle),
                scaler: MediaQuery.textScalerOf(context),
                direction: Directionality.of(context),
                translated: showTranslation,
                alignment: app.lyricsAlignment,
                script: app.lyricsScript,
                motionStyle: motionStyle,
              ),
              motion,
              lines[target],
            );
          }

          final browsingLine =
              _browsingIndex >= 0 && _browsingIndex < lines.length
              ? lines[_browsingIndex]
              : null;
          final showCrosshair =
              _manual && timed && browsingLine?.startMs != null;
          final showResumeButton = _manual && active >= 0;

          return Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: widget.onBackgroundTap,
                child: NotificationListener<UserScrollNotification>(
                  onNotification: (event) {
                    if (timed && event.direction != ScrollDirection.idle) {
                      if (!_manual) {
                        setState(() {
                          _manual = true;
                          _browsingIndex = target;
                        });
                        widget.onReadingChanged?.call(true);
                      }
                      _manualTimer?.cancel();
                      _manualTimer = Timer(
                        const Duration(seconds: 5),
                        _resumeFollowing,
                      );
                    }
                    return false;
                  },
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (rect) {
                      final h = rect.height;
                      final edgeFrac = h > 0
                          ? (fadeEdge / h).clamp(0.0, 0.34)
                          : 0.16;
                      return LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: const [
                          Color(0x00FFFFFF),
                          Color(0x3DFFFFFF),
                          Color(0xB8FFFFFF),
                          Color(0xFFFFFFFF),
                          Color(0xFFFFFFFF),
                          Color(0xB8FFFFFF),
                          Color(0x3DFFFFFF),
                          Color(0x00FFFFFF),
                        ],
                        stops: [
                          0.0,
                          edgeFrac * 0.34,
                          edgeFrac * 0.72,
                          edgeFrac,
                          1.0 - edgeFrac,
                          1.0 - edgeFrac * 0.72,
                          1.0 - edgeFrac * 0.34,
                          1.0,
                        ],
                      ).createShader(rect);
                    },
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context)
                          .copyWith(scrollbars: false),
                      child: ScrollablePositionedList.builder(
                        key: ObjectKey(listIdentity),
                        itemScrollController: _scroll,
                        itemPositionsListener: _itemPositions,
                        initialScrollIndex: timed ? target + 1 : 0,
                        initialAlignment: timed ? _focusFraction : 0,
                        itemCount: lines.length + 2,
                        itemBuilder: (context, item) {
                          if (item == 0) {
                            return SizedBox(
                              height: size.maxHeight * _focusFraction,
                            );
                          }
                          if (item == lines.length + 1) {
                            return SizedBox(
                              height: size.maxHeight * (1 - _focusFraction),
                            );
                          }
                          final index = item - 1;
                          final line = lines[index];
                          final nextStartMs = index + 1 < lines.length
                              ? lines[index + 1].startMs
                              : null;
                          final current = index == active;
                          final signedDistance = active >= 0
                              ? index - active
                              : index + 1;
                          final showIntroDots =
                              timed &&
                              index == 0 &&
                              active < 0 &&
                              (line.startMs ?? 0) >= 4000;
                          final midDotStartMs =
                              timed &&
                                  current &&
                                  nextStartMs != null &&
                                  line.startMs != null
                              ? _estimateMidDotStartMs(line)
                              : null;
                          final showMidDots =
                              midDotStartMs != null &&
                              nextStartMs != null &&
                              ((line.text.trim().isEmpty &&
                                      nextStartMs - line.startMs! >= 2500) ||
                                  (nextStartMs - midDotStartMs >= 3200));

                          return _LyricRowItem(
                            app: app,
                            clock: _smoothClock,
                            index: index,
                            line: line,
                            nextStartMs: nextStartMs,
                            midDotStartMs: midDotStartMs,
                            timed: timed,
                            current: current,
                            signedDistance: signedDistance,
                            transitionEpoch: _transitionEpoch,
                            transitionDirection: _transitionDirection,
                            manual: _manual,
                            disableMotion: disableMotion,
                            compact: compact,
                            isDark: isDark,
                            alignCenter: alignCenter,
                            showTranslation: showTranslation,
                            karaokeMode: karaokeMode,
                            highlightStyle: highlightStyle,
                            motionStyle: motionStyle,
                            mainStyle: mainStyle,
                            translationStyle: translationStyle,
                            verticalPadding: rowVerticalPadding,
                            onRegisterBodyKey: _registerRowBodyKey,
                            onUnregisterBodyKey: _unregisterRowBodyKey,
                            showIntroDots: showIntroDots,
                            showMidDots: showMidDots,
                            seekLabel: line.startMs == null
                                ? null
                                : timeLabel(
                                    Duration(milliseconds: _seekTargetMs(line)),
                                  ),
                            onTap: line.startMs == null
                                ? null
                                : () => _seekToLine(line),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: (size.maxHeight * _focusFraction - 18).clamp(
                  8.0,
                  math.max(8.0, size.maxHeight - 44),
                ),
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: !showCrosshair,
                  child: AnimatedSwitcher(
                    duration: disableMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(
                        scale: Tween<double>(
                          begin: 0.96,
                          end: 1.0,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: showCrosshair
                        ? _SeekCrosshair(
                            key: const ValueKey('lyrics-seek-crosshair'),
                            timeMs: _seekTargetMs(browsingLine!),
                            onSeek: () => _seekToLine(browsingLine),
                          )
                        : const SizedBox.shrink(
                            key: ValueKey('lyrics-seek-crosshair-empty'),
                          ),
                  ),
                ),
              ),
              Align(
                alignment: const Alignment(0, .95),
                child: IgnorePointer(
                  ignoring: !showResumeButton,
                  child: AnimatedSwitcher(
                    duration: disableMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.25),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: showResumeButton
                        ? _ResumeFollowPill(
                            key: const ValueKey('lyrics-resume-pill'),
                            onPressed: _resumeFollowing,
                          )
                        : const SizedBox.shrink(
                            key: ValueKey('lyrics-resume-pill-empty'),
                          ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    },
  );

  String _displayText(LyricLine line) => line.text.isEmpty ? '♪' : line.text;
}

class _LyricRowItem extends StatefulWidget {
  const _LyricRowItem({
    required this.app,
    required this.clock,
    required this.index,
    required this.line,
    required this.nextStartMs,
    required this.midDotStartMs,
    required this.timed,
    required this.current,
    required this.signedDistance,
    required this.transitionEpoch,
    required this.transitionDirection,
    required this.manual,
    required this.disableMotion,
    required this.compact,
    required this.isDark,
    required this.alignCenter,
    required this.showTranslation,
    required this.karaokeMode,
    required this.highlightStyle,
    required this.motionStyle,
    required this.mainStyle,
    required this.translationStyle,
    required this.verticalPadding,
    required this.onRegisterBodyKey,
    required this.onUnregisterBodyKey,
    required this.showIntroDots,
    required this.showMidDots,
    required this.seekLabel,
    required this.onTap,
  });

  final AppState app;
  final _SmoothLyricClock clock;
  final int index;
  final LyricLine line;
  final int? nextStartMs;
  final int? midDotStartMs;
  final bool timed;
  final bool current;
  final int signedDistance;
  final int transitionEpoch;
  final int transitionDirection;
  final bool manual;
  final bool disableMotion;
  final bool compact;
  final bool isDark;
  final bool alignCenter;
  final bool showTranslation;
  final String karaokeMode;
  final String highlightStyle;
  final String motionStyle;
  final TextStyle mainStyle;
  final TextStyle translationStyle;
  final double verticalPadding;
  final void Function(int index, GlobalKey key) onRegisterBodyKey;
  final void Function(int index, GlobalKey key) onUnregisterBodyKey;
  final bool showIntroDots;
  final bool showMidDots;
  final String? seekLabel;
  final VoidCallback? onTap;

  @override
  State<_LyricRowItem> createState() => _LyricRowItemState();
}

class _LyricRowItemState extends State<_LyricRowItem>
    with TickerProviderStateMixin {
  final GlobalKey _bodyKey = GlobalKey();
  bool _hovered = false;
  late final AnimationController _focusCtrl;
  late final AnimationController _waveCtrl;
  double _waveAmplitude = 0.0;
  double _waveDelayFrac = 0.0;
  int? _frozenTimeMs;

  bool get _isFluid => widget.motionStyle == 'fluid';

  @override
  void initState() {
    super.initState();
    widget.onRegisterBodyKey(widget.index, _bodyKey);
    _focusCtrl = AnimationController(
      vsync: this,
      value: widget.current ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 380),
      reverseDuration: const Duration(milliseconds: 340),
    );
    _waveCtrl = AnimationController(
      vsync: this,
      value: 1.0,
      duration: const Duration(milliseconds: 520),
    );
  }

  @override
  void didUpdateWidget(covariant _LyricRowItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index ||
        oldWidget.onRegisterBodyKey != widget.onRegisterBodyKey) {
      oldWidget.onUnregisterBodyKey(oldWidget.index, _bodyKey);
      widget.onRegisterBodyKey(widget.index, _bodyKey);
    }
    if (widget.onTap == null && _hovered) {
      _hovered = false;
    }

    if (oldWidget.current != widget.current) {
      if (widget.current) {
        _frozenTimeMs = null;
        if (widget.disableMotion) {
          _focusCtrl.value = 1.0;
        } else {
          _focusCtrl.forward();
        }
      } else {
        // Freeze karaoke sweep at exit instant so the fade-out never jumps.
        _frozenTimeMs = widget.clock.currentTimeMs(widget.app);
        if (widget.disableMotion) {
          _focusCtrl.value = 0.0;
        } else {
          _focusCtrl.reverse();
        }
      }
    }

    if (oldWidget.transitionEpoch != widget.transitionEpoch &&
        widget.transitionEpoch > 0 &&
        !widget.disableMotion &&
        !widget.manual &&
        _isFluid) {
      final dist = widget.signedDistance.abs();
      if (dist <= 5) {
        final dir = widget.transitionDirection.toDouble();
        _waveDelayFrac = (dist * 0.068).clamp(0.0, 0.32);
        _waveAmplitude = dist == 0
            ? dir * 4.5
            : (dir * (6.5 + dist * 2.8)).clamp(-18.0, 18.0);
        _waveCtrl.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    widget.onUnregisterBodyKey(widget.index, _bodyKey);
    _focusCtrl.dispose();
    _waveCtrl.dispose();
    super.dispose();
  }

  double _inactiveScale() {
    if (!widget.timed) return 1.0;
    if (_hovered) return _isFluid ? 0.85 : 0.90;
    final sd = widget.signedDistance;
    if (!_isFluid) {
      if (sd.abs() <= 1) return widget.compact ? 0.86 : 0.85;
      return widget.compact ? 0.83 : 0.82;
    }
    if (sd == 1) return widget.compact ? 0.79 : 0.78;
    if (sd == -1) return widget.compact ? 0.77 : 0.75;
    if (sd.abs() == 2) return widget.compact ? 0.74 : 0.72;
    return widget.compact ? 0.71 : 0.69;
  }

  double _inactiveAlpha() {
    if (!widget.timed) return 0.88;
    if (_hovered) return 0.86;
    final sd = widget.signedDistance;
    if (widget.manual) {
      return sd.abs() <= 1 ? 0.82 : 0.56;
    }
    if (sd == 1) return 0.52;
    if (sd == -1) return 0.34;
    if (sd == 2) return 0.30;
    if (sd == -2) return 0.22;
    return 0.14;
  }

  double _inactiveTranslationScale() {
    if (!widget.timed) return 1.0;
    if (_hovered) return 0.90;
    return _isFluid ? 0.78 : 0.88;
  }

  double _inactiveTranslationAlpha() {
    if (!widget.timed) return 0.72;
    if (_hovered) return 0.68;
    final sd = widget.signedDistance;
    if (widget.manual) return sd.abs() <= 1 ? 0.62 : 0.44;
    if (sd == 1) return 0.38;
    if (sd == -1) return 0.26;
    return 0.18;
  }

  double _currentWaveOffsetY() {
    final t = _waveCtrl.value;
    if (t >= 1.0 || _waveAmplitude.abs() < 0.01) return 0.0;
    if (t <= _waveDelayFrac) return _waveAmplitude;
    final localT = ((t - _waveDelayFrac) / (1.0 - _waveDelayFrac)).clamp(
      0.0,
      1.0,
    );
    final eased = _lyricWaveSpring.transform(localT);
    return _waveAmplitude * (1.0 - eased);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final align = widget.alignCenter ? TextAlign.center : TextAlign.left;
    final scaleAlignment = widget.alignCenter
        ? Alignment.center
        : Alignment.centerLeft;
    final rowAlignment = widget.alignCenter
        ? Alignment.center
        : Alignment.centerLeft;
    final crossAxis = widget.alignCenter
        ? CrossAxisAlignment.center
        : CrossAxisAlignment.start;

    final displayText = widget.line.text.isEmpty ? '♪' : widget.line.text;
    final hasTranslation =
        widget.showTranslation &&
        widget.line.translation != null &&
        widget.line.translation!.isNotEmpty;

    final inactiveScale = _inactiveScale();
    final inactiveAlpha = _inactiveAlpha();
    final inactiveTransScale = _inactiveTranslationScale();
    final inactiveTransAlpha = _inactiveTranslationAlpha();

    final useAccent = widget.highlightStyle == 'accent';
    final litColor = useAccent ? scheme.primary : scheme.onSurface;
    final dimBaseAlpha = widget.isDark ? 0.34 : 0.32;
    final glowShadows = useAccent
        ? [
            Shadow(
              color: scheme.primary.withValues(
                alpha: widget.isDark ? 0.40 : 0.22,
              ),
              blurRadius: 14,
            ),
          ]
        : [
            if (widget.isDark)
              Shadow(
                color: scheme.onSurface.withValues(alpha: 0.28),
                blurRadius: 14,
              ),
          ];

    final hoverScaleMotion = widget.disableMotion
        ? Duration.zero
        : const Duration(milliseconds: 220);

    final lyricBody = KeyedSubtree(
      key: _bodyKey,
      child: AnimatedBuilder(
        animation: _waveCtrl,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, _currentWaveOffsetY()),
          child: child,
        ),
        child: AnimatedBuilder(
          animation: _focusCtrl,
          builder: (context, _) {
            final rawFocus = widget.timed ? _focusCtrl.value : 0.0;
            final focus = widget.current
                ? _lyricFocusSpring.transform(rawFocus)
                : Curves.easeOutCubic.transform(rawFocus);
            final clampedFocus = focus.clamp(0.0, 1.0);
            final showActiveVisual = widget.timed && rawFocus > 0.001;
            final targetScale = widget.timed
                ? (inactiveScale + (1.0 - inactiveScale) * focus)
                : 1.0;
            final alpha = widget.timed
                ? (inactiveAlpha + (1.0 - inactiveAlpha) * clampedFocus)
                : 0.88;
            final transScale = widget.timed
                ? (inactiveTransScale +
                      (1.0 - inactiveTransScale) * clampedFocus)
                : 1.0;
            final transAlpha = widget.timed
                ? (inactiveTransAlpha +
                      (0.82 - inactiveTransAlpha) * clampedFocus)
                : 0.72;

            final mainWeight = widget.current || showActiveVisual
                ? (widget.compact ? FontWeight.w700 : FontWeight.w800)
                : FontWeight.w500;
            final dimAlpha =
                inactiveAlpha + (dimBaseAlpha - inactiveAlpha) * clampedFocus;
            final plainColor = showActiveVisual
                ? Color.lerp(
                    scheme.onSurface.withValues(alpha: inactiveAlpha),
                    litColor,
                    clampedFocus,
                  )!
                : scheme.onSurface.withValues(alpha: alpha);

            final resolvedMainStyle = widget.mainStyle.copyWith(
              fontWeight: mainWeight,
              color: plainColor,
              shadows: showActiveVisual && clampedFocus > 0.05
                  ? [
                      for (final s in glowShadows)
                        Shadow(
                          color: s.color.withValues(
                            alpha: s.color.a * clampedFocus,
                          ),
                          blurRadius: s.blurRadius,
                          offset: s.offset,
                        ),
                    ]
                  : null,
            );

            final shouldSweep =
                showActiveVisual &&
                _shouldUseKaraokeSweep(widget.line, widget.karaokeMode);

            final mainWidget = shouldSweep
                ? _KaraokeLyricText(
                    app: widget.app,
                    clock: widget.clock,
                    line: widget.line,
                    nextStartMs: widget.nextStartMs,
                    displayText: displayText,
                    align: align,
                    baseStyle: widget.mainStyle.copyWith(
                      fontWeight: mainWeight,
                    ),
                    litColor: litColor,
                    dimColor: scheme.onSurface.withValues(alpha: dimAlpha),
                    glowShadows: glowShadows,
                    activeOpacity: clampedFocus,
                    frozenTimeMs: widget.current ? null : _frozenTimeMs,
                    karaokeMode: widget.karaokeMode,
                  )
                : Text(displayText, textAlign: align, style: resolvedMainStyle);

            return Column(
              crossAxisAlignment: crossAxis,
              children: [
                AnimatedScale(
                  alignment: scaleAlignment,
                  scale: targetScale,
                  duration: _focusCtrl.isAnimating
                      ? Duration.zero
                      : hoverScaleMotion,
                  curve: Curves.easeOutCubic,
                  child: mainWidget,
                ),
                if (hasTranslation)
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: AnimatedScale(
                      alignment: scaleAlignment,
                      scale: transScale,
                      duration: _focusCtrl.isAnimating
                          ? Duration.zero
                          : hoverScaleMotion,
                      curve: Curves.easeOutCubic,
                      child: Text(
                        widget.line.translation!,
                        textAlign: align,
                        style: widget.translationStyle.copyWith(
                          fontWeight: widget.current
                              ? FontWeight.w500
                              : FontWeight.w400,
                          color: scheme.onSurface.withValues(alpha: transAlpha),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );

    final content = Column(
      crossAxisAlignment: crossAxis,
      children: [
        if (widget.showIntroDots)
          _InterludeDots(
            app: widget.app,
            clock: widget.clock,
            startMs: 0,
            endMs: widget.line.startMs!,
            alignCenter: widget.alignCenter,
            disableMotion: widget.disableMotion,
            color: useAccent ? scheme.primary : scheme.onSurface,
            padding: const EdgeInsets.only(bottom: 12),
          ),
        lyricBody,
        if (widget.showMidDots &&
            widget.midDotStartMs != null &&
            widget.nextStartMs != null)
          _InterludeDots(
            app: widget.app,
            clock: widget.clock,
            startMs: widget.midDotStartMs!,
            endMs: widget.nextStartMs!,
            alignCenter: widget.alignCenter,
            disableMotion: widget.disableMotion,
            color: useAccent ? scheme.primary : scheme.onSurface,
            padding: const EdgeInsets.only(top: 12),
          ),
      ],
    );

    final showHoverTimestamp =
        !widget.compact &&
        !widget.current &&
        _hovered &&
        widget.seekLabel != null;

    final hoverFill = _hovered && !widget.current && widget.onTap != null
        ? scheme.onSurface.withValues(alpha: widget.isDark ? 0.075 : 0.05)
        : Colors.transparent;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? 6 : 10,
        vertical: widget.verticalPadding,
      ),
      child: MouseRegion(
        cursor: widget.onTap != null
            ? SystemMouseCursors.click
            : MouseCursor.defer,
        onEnter: widget.onTap == null
            ? null
            : (_) {
                if (!_hovered) setState(() => _hovered = true);
              },
        onExit: widget.onTap == null
            ? null
            : (_) {
                if (_hovered) setState(() => _hovered = false);
              },
        child: Stack(
          clipBehavior: Clip.none,
          alignment: rowAlignment,
          children: [
            Align(
              alignment: rowAlignment,
              child: AnimatedContainer(
                duration: widget.disableMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                decoration: BoxDecoration(
                  color: hoverFill,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    hoverColor: Colors.transparent,
                    splashColor: scheme.onSurface.withValues(alpha: 0.08),
                    highlightColor: scheme.onSurface.withValues(alpha: 0.04),
                    onTap: widget.onTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      child: content,
                    ),
                  ),
                ),
              ),
            ),
            if (!widget.compact && widget.seekLabel != null)
              Positioned(
                right: 10,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: showHoverTimestamp ? 1.0 : 0.0,
                      duration: widget.disableMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: context.musicSoftSurface.withValues(
                            alpha: 0.84,
                          ),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: scheme.outlineVariant.withValues(alpha: 0.5),
                          ),
                        ),
                        child: Text(
                          widget.seekLabel!,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurfaceVariant,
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
      ),
    );
  }
}

bool _hasValidWordSpans(LyricLine line) {
  final words = line.words;
  if (words.isEmpty) return false;
  final joined = words.map((w) => w.text).join();
  return joined.isNotEmpty && line.text.endsWith(joined);
}

bool _shouldUseKaraokeSweep(LyricLine line, String karaokeMode) {
  if (karaokeMode == 'off' || line.startMs == null) return false;
  if (line.text.trim().isEmpty) return false;
  if (_hasValidWordSpans(line)) return true;
  return karaokeMode == 'smart';
}

typedef _TimedSweepUnit = ({
  int startOffset,
  int endOffset,
  int startMs,
  int endMs,
});
typedef _LineSweepBox = ({
  double left,
  double right,
  TextDirection direction,
  int startMs,
  int endMs,
});

final RegExp _cjkSweepChar = RegExp(
  r'^[぀-ヿㇰ-ㇿ㐀-䶿一-鿿가-힯豈-﫿\u{20000}-\u{2FA1F}]',
  unicode: true,
);
final RegExp _pausePunctuation = RegExp(r'^[\s,，、.。;；:：!！?？…—–\-]+$');

double _sweepWeightForText(String text) {
  var total = 0.0;
  for (final cluster in text.characters) {
    if (_pausePunctuation.hasMatch(cluster)) {
      total += 0.45;
    } else if (_cjkSweepChar.hasMatch(cluster)) {
      total += 1.0;
    } else {
      total += 0.42;
    }
  }
  return math.max(0.25, total);
}

List<({int start, int end, double weight})> _tokenizeTextForSweep(
  String text,
  int baseOffset,
) {
  final result = <({int start, int end, double weight})>[];
  var cursor = 0;
  var tokenStart = -1;
  void flushLatin() {
    if (tokenStart >= 0 && cursor > tokenStart) {
      final chunk = text.substring(tokenStart, cursor);
      result.add((
        start: baseOffset + tokenStart,
        end: baseOffset + cursor,
        weight: _sweepWeightForText(chunk),
      ));
      tokenStart = -1;
    }
  }

  for (final grapheme in text.characters) {
    final nextCursor = cursor + grapheme.length;
    if (_cjkSweepChar.hasMatch(grapheme)) {
      flushLatin();
      result.add((
        start: baseOffset + cursor,
        end: baseOffset + nextCursor,
        weight: 1.0,
      ));
    } else if (grapheme.trim().isEmpty) {
      if (tokenStart >= 0) {
        final chunk = text.substring(tokenStart, nextCursor);
        result.add((
          start: baseOffset + tokenStart,
          end: baseOffset + nextCursor,
          weight: _sweepWeightForText(chunk),
        ));
        tokenStart = -1;
      } else if (result.isNotEmpty) {
        final prev = result.removeLast();
        result.add((
          start: prev.start,
          end: baseOffset + nextCursor,
          weight: prev.weight + 0.35,
        ));
      } else {
        result.add((
          start: baseOffset + cursor,
          end: baseOffset + nextCursor,
          weight: 0.35,
        ));
      }
    } else {
      tokenStart = tokenStart < 0 ? cursor : tokenStart;
    }
    cursor = nextCursor;
  }
  flushLatin();
  return result;
}

List<_TimedSweepUnit> _buildSweepUnits(
  LyricLine line,
  int? nextStartMs, {
  required bool exactWords,
}) {
  final text = line.text;
  if (text.isEmpty || line.startMs == null) return const [];
  final lineStart = line.startMs!;

  if (exactWords) {
    final words = line.words;
    final joined = words.map((w) => w.text).join();
    final prefixLen = text.length - joined.length;
    final units = <_TimedSweepUnit>[];
    if (prefixLen > 0) {
      units.add((
        startOffset: 0,
        endOffset: prefixLen,
        startMs: lineStart,
        endMs: math.max(lineStart + 1, words.first.startMs),
      ));
    }
    var offset = prefixLen;
    for (var i = 0; i < words.length; i++) {
      final word = words[i];
      final wordLen = word.text.length;
      final wordStart = word.startMs;
      final fallbackEnd = i + 1 < words.length
          ? words[i + 1].startMs
          : (line.durationMs != null && line.durationMs! > 0
                ? lineStart + line.durationMs!
                : (nextStartMs ?? wordStart + 480));
      final duration = word.durationMs != null && word.durationMs! > 0
          ? word.durationMs!
          : (fallbackEnd - wordStart).clamp(60, 3600);
      final wordEnd = wordStart + duration;
      final subTokens = _tokenizeTextForSweep(word.text, offset);
      if (subTokens.length <= 1) {
        units.add((
          startOffset: offset,
          endOffset: offset + wordLen,
          startMs: wordStart,
          endMs: wordEnd,
        ));
      } else {
        final totalWeight = subTokens.fold<double>(0, (s, t) => s + t.weight);
        var acc = 0.0;
        for (final token in subTokens) {
          final segStart = wordStart + (duration * (acc / totalWeight)).round();
          acc += token.weight;
          final segEnd = wordStart + (duration * (acc / totalWeight)).round();
          units.add((
            startOffset: token.start,
            endOffset: token.end,
            startMs: segStart,
            endMs: segEnd,
          ));
        }
      }
      offset += wordLen;
    }
    return units;
  }

  // Smart fallback for standard line-synced LRC without word timestamps.
  final tokens = _tokenizeTextForSweep(text, 0);
  if (tokens.isEmpty) return const [];
  final totalWeight = tokens.fold<double>(0, (s, t) => s + t.weight);
  final estimatedSpan = (totalWeight * 310).round().clamp(1500, 6800);
  final rawGap = line.durationMs != null && line.durationMs! > 0
      ? line.durationMs!
      : (nextStartMs != null && nextStartMs > lineStart
            ? nextStartMs - lineStart
            : estimatedSpan);
  final effectiveSpan = line.durationMs != null && line.durationMs! > 0
      ? math.max(300, rawGap)
      : (rawGap > estimatedSpan * 1.45 && rawGap > 4200
            ? estimatedSpan
            : math.max(450, (rawGap * 0.92).round()));
  final units = <_TimedSweepUnit>[];
  var acc = 0.0;
  for (final token in tokens) {
    final segStart = lineStart + (effectiveSpan * (acc / totalWeight)).round();
    acc += token.weight;
    final segEnd = math.max(
      segStart + 30,
      lineStart + (effectiveSpan * (acc / totalWeight)).round(),
    );
    units.add((
      startOffset: token.start,
      endOffset: token.end,
      startMs: segStart,
      endMs: segEnd,
    ));
  }
  return units;
}

/// Exposes segmented karaoke tokens for widget/unit test assertions without
/// leaking private layout structures.
List<String> debugKaraokeTokensForLine(
  LyricLine line,
  int? nextStartMs, {
  required String karaokeMode,
}) {
  if (!_shouldUseKaraokeSweep(line, karaokeMode)) return const [];
  final units = _buildSweepUnits(
    line,
    nextStartMs,
    exactWords: _hasValidWordSpans(line),
  );
  return [
    for (final u in units) line.text.substring(u.startOffset, u.endOffset),
  ];
}

/// Reads the live extrapolated sweep progress (0..1) of the first visual line
/// from an active karaoke [CustomPaint] widget in tests.
double? debugKaraokeSweepProgress(CustomPaint paintWidget) {
  final painter = paintWidget.painter;
  if (painter is _KaraokeSweepPainter) {
    return painter.currentProgressForLine(0);
  }
  return null;
}

class _KaraokeLayoutCache {
  _KaraokeLayoutCache({
    required this.painter,
    required this.lineMetrics,
    required this.lineBoxes,
  });

  final TextPainter painter;
  final List<ui.LineMetrics> lineMetrics;
  final List<List<_LineSweepBox>> lineBoxes;

  void dispose() {
    painter.dispose();
  }
}

class _KaraokeLyricText extends StatefulWidget {
  const _KaraokeLyricText({
    required this.app,
    required this.clock,
    required this.line,
    required this.nextStartMs,
    required this.displayText,
    required this.align,
    required this.baseStyle,
    required this.litColor,
    required this.dimColor,
    required this.glowShadows,
    required this.activeOpacity,
    required this.frozenTimeMs,
    required this.karaokeMode,
  });

  final AppState app;
  final _SmoothLyricClock clock;
  final LyricLine line;
  final int? nextStartMs;
  final String displayText;
  final TextAlign align;
  final TextStyle baseStyle;
  final Color litColor;
  final Color dimColor;
  final List<Shadow> glowShadows;
  final double activeOpacity;
  final int? frozenTimeMs;
  final String karaokeMode;

  @override
  State<_KaraokeLyricText> createState() => _KaraokeLyricTextState();
}

class _KaraokeLyricTextState extends State<_KaraokeLyricText> {
  _KaraokeLayoutCache? _cache;
  Object? _cacheKey;

  @override
  void dispose() {
    _cache?.dispose();
    _cache = null;
    super.dispose();
  }

  _KaraokeLayoutCache _ensureCache({
    required double minWidth,
    required double maxWidth,
    required TextStyle resolvedLitStyle,
    required TextScaler scaler,
    required TextDirection direction,
    required bool exactWords,
  }) {
    final key = (
      widget.displayText,
      minWidth.roundToDouble(),
      maxWidth.roundToDouble(),
      resolvedLitStyle,
      widget.align,
      scaler,
      direction,
      widget.line,
      widget.nextStartMs,
      exactWords,
    );
    if (_cache != null && _cacheKey == key) {
      return _cache!;
    }
    _cache?.dispose();
    final strut = StrutStyle.fromTextStyle(
      resolvedLitStyle,
      forceStrutHeight: true,
    );
    final painter = TextPainter(
      text: TextSpan(text: widget.displayText, style: resolvedLitStyle),
      textAlign: widget.align,
      textDirection: direction,
      textScaler: scaler,
      strutStyle: strut,
    )..layout(minWidth: minWidth, maxWidth: maxWidth);

    final metrics = painter.computeLineMetrics();
    final lineBoxes = List<List<_LineSweepBox>>.generate(
      metrics.length,
      (_) => <_LineSweepBox>[],
      growable: false,
    );

    final units = _buildSweepUnits(
      widget.line,
      widget.nextStartMs,
      exactWords: exactWords,
    );

    int findLineIndex(double top, double bottom) {
      final midY = (top + bottom) * 0.5;
      var best = 0;
      var bestDist = double.infinity;
      for (var i = 0; i < metrics.length; i++) {
        final lm = metrics[i];
        final lineTop = lm.baseline - lm.ascent;
        final lineBottom = lm.baseline + lm.descent;
        if (midY >= lineTop && midY <= lineBottom) return i;
        final center = (lineTop + lineBottom) * 0.5;
        final d = (midY - center).abs();
        if (d < bestDist) {
          bestDist = d;
          best = i;
        }
      }
      return best;
    }

    for (final unit in units) {
      final start = unit.startOffset.clamp(0, widget.displayText.length);
      final end = unit.endOffset.clamp(start, widget.displayText.length);
      if (end <= start) continue;
      final boxes = painter.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
      );
      if (boxes.isEmpty) continue;
      if (boxes.length == 1) {
        final box = boxes.first;
        final lineIdx = findLineIndex(box.top, box.bottom);
        if (lineIdx < lineBoxes.length) {
          lineBoxes[lineIdx].add((
            left: box.left,
            right: box.right,
            direction: box.direction,
            startMs: unit.startMs,
            endMs: unit.endMs,
          ));
        }
      } else {
        final totalWidth = boxes.fold<double>(
          0,
          (sum, b) => sum + math.max(1.0, b.right - b.left),
        );
        final spanMs = unit.endMs - unit.startMs;
        var accWidth = 0.0;
        for (final box in boxes) {
          final w = math.max(1.0, box.right - box.left);
          final segStart =
              unit.startMs + (spanMs * (accWidth / totalWidth)).round();
          accWidth += w;
          final segEnd =
              unit.startMs + (spanMs * (accWidth / totalWidth)).round();
          final lineIdx = findLineIndex(box.top, box.bottom);
          if (lineIdx < lineBoxes.length) {
            lineBoxes[lineIdx].add((
              left: box.left,
              right: box.right,
              direction: box.direction,
              startMs: segStart,
              endMs: segEnd,
            ));
          }
        }
      }
    }

    _cacheKey = key;
    _cache = _KaraokeLayoutCache(
      painter: painter,
      lineMetrics: metrics,
      lineBoxes: lineBoxes,
    );
    return _cache!;
  }

  @override
  Widget build(BuildContext context) {
    final exactWords = _hasValidWordSpans(widget.line);
    final inherited = DefaultTextStyle.of(context).style;
    final resolvedDimStyle = inherited.merge(
      widget.baseStyle.copyWith(color: widget.dimColor),
    );
    final resolvedLitStyle = inherited.merge(
      widget.baseStyle.copyWith(
        color: widget.litColor,
        shadows: widget.glowShadows.isEmpty ? null : widget.glowShadows,
      ),
    );
    final strut = StrutStyle.fromTextStyle(
      resolvedDimStyle,
      forceStrutHeight: true,
    );
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final minWidth = constraints.minWidth.isFinite
            ? constraints.minWidth
            : 0.0;
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 10000.0;
        final cache = _ensureCache(
          minWidth: minWidth,
          maxWidth: maxWidth,
          resolvedLitStyle: resolvedLitStyle,
          scaler: scaler,
          direction: direction,
          exactWords: exactWords,
        );

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Text(
              widget.displayText,
              textAlign: widget.align,
              strutStyle: strut,
              style: resolvedDimStyle,
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _KaraokeSweepPainter(
                      app: widget.app,
                      clock: widget.clock,
                      cache: cache,
                      fontSize: resolvedLitStyle.fontSize ?? 28.0,
                      exactWords: exactWords,
                      activeOpacity: widget.activeOpacity,
                      frozenTimeMs: widget.frozenTimeMs,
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

class _KaraokeSweepPainter extends CustomPainter {
  _KaraokeSweepPainter({
    required this.app,
    required this.clock,
    required this.cache,
    required this.fontSize,
    required this.exactWords,
    required this.activeOpacity,
    required this.frozenTimeMs,
  }) : super(repaint: frozenTimeMs == null ? clock : null);

  final AppState app;
  final _SmoothLyricClock clock;
  final _KaraokeLayoutCache cache;
  final double fontSize;
  final bool exactWords;
  final double activeOpacity;
  final int? frozenTimeMs;

  double _boxProgress(_LineSweepBox box, int timeMs) {
    if (timeMs < box.startMs) return 0;
    if (timeMs >= box.endMs) return 1;
    return (timeMs - box.startMs) / (box.endMs - box.startMs);
  }

  double currentProgressForLine(int lineIndex) {
    if (lineIndex < 0 || lineIndex >= cache.lineMetrics.length) return 0;
    final timeMs = frozenTimeMs ?? clock.currentTimeMs(app);
    var width = 0.0;
    var filled = 0.0;
    for (final box in cache.lineBoxes[lineIndex]) {
      final boxWidth = box.right - box.left;
      width += boxWidth;
      filled += boxWidth * _boxProgress(box, timeMs);
    }
    return width > 0 ? (filled / width).clamp(0.0, 1.0) : 0;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (activeOpacity <= 0.005 || cache.lineMetrics.isEmpty) return;
    final timeMs = frozenTimeMs ?? clock.currentTimeMs(app);
    final feather = (fontSize * (exactWords ? 0.34 : 0.56)).clamp(8.0, 28.0);
    final lineCount = cache.lineMetrics.length;
    const glowPad = 14.0;

    for (var i = 0; i < lineCount; i++) {
      final boxes = cache.lineBoxes[i];
      if (!boxes.any((box) => timeMs >= box.startMs)) continue;
      final lm = cache.lineMetrics[i];
      final lineLeft = lm.left;
      final lineRight = lm.left + lm.width;
      final rawTop = lm.baseline - lm.ascent;
      final rawBottom = lm.baseline + lm.descent;
      final clipTop = i == 0
          ? rawTop - glowPad
          : (cache.lineMetrics[i - 1].baseline +
                    cache.lineMetrics[i - 1].descent +
                    rawTop) *
                0.5;
      final clipBottom = i == lineCount - 1
          ? rawBottom + glowPad
          : (rawBottom +
                    cache.lineMetrics[i + 1].baseline -
                    cache.lineMetrics[i + 1].ascent) *
                0.5;
      final lineRect = Rect.fromLTRB(
        lineLeft - glowPad,
        clipTop,
        lineRight + glowPad,
        clipBottom,
      );

      if (boxes.every((box) => timeMs >= box.endMs)) {
        if (activeOpacity >= 0.995) {
          canvas.save();
          canvas.clipRect(lineRect);
          cache.painter.paint(canvas, Offset.zero);
          canvas.restore();
        } else {
          canvas.saveLayer(
            lineRect,
            Paint()..color = Color.fromRGBO(255, 255, 255, activeOpacity),
          );
          canvas.clipRect(lineRect);
          cache.painter.paint(canvas, Offset.zero);
          canvas.restore();
        }
        continue;
      }

      canvas.saveLayer(
        lineRect,
        Paint()..color = Color.fromRGBO(255, 255, 255, activeOpacity),
      );
      canvas.clipRect(lineRect);
      cache.painter.paint(canvas, Offset.zero);
      // Compose the mask from the timed text boxes. Visual and lyric order can
      // differ within a line that contains right-to-left text.
      canvas.saveLayer(lineRect, Paint()..blendMode = BlendMode.dstIn);
      final maskPaint = Paint();
      for (final box in boxes) {
        final progress = _boxProgress(box, timeMs);
        final width = box.right - box.left;
        if (progress <= 0 || width <= 0) continue;
        final rtl = box.direction == TextDirection.rtl;
        final sweepX = rtl
            ? box.right - width * progress
            : box.left + width * progress;
        final taper = math.min(feather, width) * (rtl ? -1 : 1);
        maskPaint.shader = progress >= 1
            ? null
            : ui.Gradient.linear(
                Offset(sweepX - taper * 0.35, 0),
                Offset(sweepX + taper * 0.65, 0),
                const [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
              );
        canvas.drawRect(
          Rect.fromLTRB(box.left, clipTop, box.right, clipBottom),
          maskPaint,
        );
      }
      canvas.restore();
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _KaraokeSweepPainter oldDelegate) =>
      oldDelegate.cache != cache ||
      oldDelegate.fontSize != fontSize ||
      oldDelegate.exactWords != exactWords ||
      oldDelegate.activeOpacity != activeOpacity ||
      oldDelegate.frozenTimeMs != frozenTimeMs;
}

class _InterludeDots extends StatelessWidget {
  const _InterludeDots({
    required this.app,
    required this.clock,
    required this.startMs,
    required this.endMs,
    required this.alignCenter,
    required this.disableMotion,
    required this.color,
    required this.padding,
  });

  final AppState app;
  final _SmoothLyricClock clock;
  final int startMs;
  final int endMs;
  final bool alignCenter;
  final bool disableMotion;
  final Color color;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final span = endMs - startMs;
    if (span < 1200) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: clock,
      builder: (context, _) {
        final time = clock.currentTimeMs(app);
        final remaining = endMs - time;
        final visible = time >= startMs - 200 && remaining > 220;
        final progress = ((time - startMs) / span).clamp(0.0, 1.0);
        final fadeIn = ((time - (startMs - 200)) / 420).clamp(0.0, 1.0);
        final fadeOut = remaining < 750
            ? ((remaining - 220) / 530).clamp(0.0, 1.0)
            : 1.0;
        final envelope = (fadeIn * fadeOut).clamp(0.0, 1.0);
        final wave = math.sin(time * 0.0042);

        return AnimatedSize(
          duration: disableMotion
              ? Duration.zero
              : const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          alignment: alignCenter ? Alignment.center : Alignment.centerLeft,
          child: visible
              ? Padding(
                  padding: padding,
                  child: Opacity(
                    key: const ValueKey('lyrics-interlude-dots'),
                    opacity: envelope,
                    child: Transform.scale(
                      scale: 0.86 + 0.14 * envelope,
                      alignment: alignCenter
                          ? Alignment.center
                          : Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: alignCenter
                            ? MainAxisAlignment.center
                            : MainAxisAlignment.start,
                        children: [
                          for (var i = 0; i < 3; i++) ...[
                            if (i > 0) const SizedBox(width: 9),
                            Builder(
                              builder: (context) {
                                final dotProgress = ((progress * 3) - i).clamp(
                                  0.0,
                                  1.0,
                                );
                                final phase = math.sin(
                                  time * 0.0042 - i * 0.85,
                                );
                                final scale =
                                    0.74 + 0.28 * dotProgress + 0.09 * phase;
                                final alpha =
                                    (0.26 + 0.66 * dotProgress + 0.06 * wave)
                                        .clamp(0.2, 0.96);
                                return Transform.scale(
                                  scale: scale,
                                  child: Container(
                                    width: 8,
                                    height: 8,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: color.withValues(alpha: alpha),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        );
      },
    );
  }
}

class _ResumeFollowPill extends StatelessWidget {
  const _ResumeFollowPill({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Material(
      color: context.musicSoftSurface.withValues(alpha: isDark ? 0.84 : 0.92),
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
      shape: StadiumBorder(
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.65)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                PhosphorIconsRegular.crosshair,
                size: 15,
                color: colors.onSurface,
              ),
              const SizedBox(width: 7),
              Text(
                '回到当前句',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SeekCrosshair extends StatelessWidget {
  const _SeekCrosshair({super.key, required this.timeMs, required this.onSeek});

  final int timeMs;
  final VoidCallback onSeek;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final surface = context.musicSoftSurface.withValues(
      alpha: isDark ? 0.86 : 0.94,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: colors.outlineVariant.withValues(alpha: 0.65),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.08),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Text(
              timeLabel(Duration(milliseconds: timeMs)),
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: colors.onSurface,
                fontFeatures: const [ui.FontFeature.tabularFigures()],
              ),
            ),
          ),
          Expanded(
            child: IgnorePointer(
              child: Container(
                height: 1.2,
                margin: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      colors.onSurface.withValues(alpha: 0.04),
                      colors.onSurface.withValues(alpha: 0.26),
                      colors.onSurface.withValues(alpha: 0.04),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Material(
            color: surface,
            elevation: 2,
            shadowColor: Colors.black.withValues(alpha: isDark ? 0.3 : 0.1),
            shape: CircleBorder(
              side: BorderSide(
                color: colors.outlineVariant.withValues(alpha: 0.65),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onSeek,
              child: Padding(
                padding: const EdgeInsets.all(7.5),
                child: Icon(
                  PhosphorIconsFill.play,
                  size: 13,
                  color: colors.onSurface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
