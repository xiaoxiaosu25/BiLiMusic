import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

class MobileDismissibleStage extends StatefulWidget {
  const MobileDismissibleStage({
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
  State<MobileDismissibleStage> createState() => _MobileDismissibleStageState();
}

class _MobileDismissibleStageState extends State<MobileDismissibleStage>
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
  void didUpdateWidget(covariant MobileDismissibleStage oldWidget) {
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

class MobilePlayingPager extends StatefulWidget {
  const MobilePlayingPager({
    super.key,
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
  State<MobilePlayingPager> createState() => _MobilePlayingPagerState();
}

class _MobilePlayingPagerState extends State<MobilePlayingPager> {
  late final PageController _controller = PageController(
    initialPage: widget.immersive ? 1 : 0,
  );
  bool _animatingToProp = false;

  @override
  void didUpdateWidget(covariant MobilePlayingPager oldWidget) {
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
