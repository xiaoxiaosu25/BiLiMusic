import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../app_state.dart';
import '../actions.dart';
import '../theme.dart';
import 'desktop_player_bar.dart';
import 'mobile_mini_player.dart';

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
      return DesktopPlayerBar(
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
    return MobileMiniPlayer(
      app: app,
      onQueue: onQueue,
      onOpenPlayer: openPlayer,
    );
  }
}
