import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../app_state.dart';
import '../actions.dart';
import '../lyrics_pane.dart';
import '../player/desktop_player_bar.dart';
import '../player/playback_artwork.dart';
import '../player/playback_backdrop.dart';
import '../queue_pane.dart';
import '../theme.dart';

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
        FluidAmbientBackground(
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
                                              child: PlaybackArtwork(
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
                        DesktopPlayerBar(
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
