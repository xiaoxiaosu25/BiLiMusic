import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../app_state.dart';
import '../data/models.dart';
import 'actions.dart';
import 'theme.dart';
import 'widgets.dart';

class MobileLibraryHubPage extends StatelessWidget {
  const MobileLibraryHubPage({
    super.key,
    required this.app,
    required this.actions,
  });

  final AppState app;
  final MusicActions actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final insets = MusicPageInsets.of(context);
    final playlists = app.library.playlists();
    final favoriteCount = app.library.favoriteCount;
    final followCount = app.follows.length;
    final favoriteCover =
        app.library.preference<String?>('desktopFavoritesCover', null) ??
        app.library.firstFavoriteArtwork;
    final linkedPlaylistIds = app.library
        .syncLinks()
        .map((link) => link['targetId'])
        .whereType<String>()
        .toSet();

    return ListView(
      key: const PageStorageKey('mobile-library-hub'),
      padding: EdgeInsets.fromLTRB(0, insets.top, insets.scrollbarGutter, 28),
      children: [
        _favoritesCard(
          context,
          theme,
          colors,
          dark: dark,
          count: favoriteCount,
          cover: favoriteCover,
        ),
        const SizedBox(height: 12),
        _followsCard(
          context,
          theme,
          colors,
          dark: dark,
          followCount: followCount,
        ),
        const SizedBox(height: 24),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('我的歌单', style: theme.textTheme.titleLarge),
                const SizedBox(width: 8),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.secondaryContainer.withValues(
                      alpha: dark ? .55 : .75,
                    ),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 2,
                    ),
                    child: Text(
                      '${playlists.length}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.secondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (playlists.isNotEmpty)
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IconButton.outlined(
                    key: const ValueKey('library-import-external-playlist'),
                    tooltip: '导入外部歌单链接',
                    style: mobileCircleIconStyle(context, size: 38),
                    onPressed: actions.openExternalPlaylistLink,
                    icon: const Icon(PhosphorIconsRegular.link, size: 17),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('new-playlist'),
                    style: mobilePillButtonStyle(
                      context,
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    onPressed: actions.addPlaylist,
                    icon: const Icon(PhosphorIconsRegular.plus, size: 16),
                    label: const Text('新建歌单'),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (playlists.isEmpty)
          _emptyPlaylistsCard(context, theme, colors, dark: dark)
        else
          Column(
            children: [
              for (final (index, list) in playlists.indexed) ...[
                if (index > 0) const SizedBox(height: 10),
                _playlistCard(
                  context,
                  theme,
                  colors,
                  dark: dark,
                  list: list,
                  synced: linkedPlaylistIds.contains(list.id),
                ),
              ],
            ],
          ),
      ],
    );
  }

  Widget _emptyPlaylistsCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors, {
    required bool dark,
  }) {
    return DashedRoundedBorder(
      radius: 18,
      color: colors.outline.withValues(alpha: dark ? .60 : .70),
      backgroundColor: Color.lerp(
        colors.surface,
        context.musicSoftSurface,
        .45,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 26, 20, 22),
        child: Column(
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.secondaryContainer.withValues(
                  alpha: dark ? .45 : .60,
                ),
                border: Border.all(
                  color: colors.secondary.withValues(alpha: dark ? .22 : .16),
                ),
              ),
              child: Center(
                child: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.surface,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: dark ? .24 : .06),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Icon(
                    PhosphorIconsFill.playlist,
                    size: 22,
                    color: colors.secondary,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '还没有自建歌单',
              style: theme.textTheme.titleMedium?.copyWith(fontSize: 16),
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Text(
                '把常听的翻唱、Live 或主题曲收在一起，随时一键播放。',
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              key: const ValueKey('new-playlist'),
              style: mobilePillButtonStyle(
                context,
                filled: true,
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 22),
              ),
              onPressed: actions.addPlaylist,
              icon: const Icon(PhosphorIconsRegular.plus, size: 17),
              label: const Text('新建歌单'),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('library-empty-external-playlist'),
                  style: mobilePillButtonStyle(
                    context,
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                  ),
                  onPressed: actions.openExternalPlaylistLink,
                  icon: const Icon(PhosphorIconsRegular.link, size: 14),
                  label: const Text('导入外部歌单'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('library-empty-sync'),
                  style: mobilePillButtonStyle(
                    context,
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                  ),
                  onPressed: actions.remoteFavorites,
                  icon: const Icon(
                    PhosphorIconsRegular.arrowsClockwise,
                    size: 14,
                  ),
                  label: const Text('同步 B站收藏夹'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('library-empty-backup'),
                  style: mobilePillButtonStyle(
                    context,
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                  ),
                  onPressed: actions.backups,
                  icon: const Icon(
                    PhosphorIconsRegular.downloadSimple,
                    size: 14,
                  ),
                  label: const Text('导入备份'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _favoritesCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors, {
    required bool dark,
    required int count,
    required String? cover,
  }) {
    final tint = Color.lerp(
      colors.surface,
      colors.secondaryContainer,
      dark ? .34 : .44,
    )!;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tint, colors.surface],
        ),
        border: Border.all(
          color: colors.secondary.withValues(alpha: dark ? .24 : .18),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? .18 : .04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('library-hub-favorites'),
          onTap: () => app.navigate(AppPage.favorites),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                if (cover != null && cover.isNotEmpty)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: dark ? .30 : .10,
                          ),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Artwork(
                      cover,
                      size: 64,
                      radius: 12,
                      label: '我喜欢的音乐封面',
                    ),
                  )
                else
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          colors.secondary.withValues(alpha: dark ? .36 : .22),
                          colors.secondaryContainer,
                        ],
                      ),
                      border: Border.all(
                        color: colors.secondary.withValues(
                          alpha: dark ? .32 : .20,
                        ),
                      ),
                    ),
                    child: Icon(
                      PhosphorIconsFill.heart,
                      color: colors.secondary,
                      size: 28,
                    ),
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '我的收藏',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        count > 0 ? '$count 首歌曲' : '点亮红心，收藏喜欢的声音',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (count > 0) ...[
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: '播放我的收藏',
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(42),
                      maximumSize: const Size.square(42),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      backgroundColor: colors.secondary,
                      foregroundColor: dark
                          ? const Color(0xFF151515)
                          : Colors.white,
                    ),
                    onPressed: _playFavorites,
                    icon: const Icon(PhosphorIconsFill.play, size: 17),
                  ),
                ],
                const SizedBox(width: 4),
                Icon(
                  PhosphorIconsRegular.caretRight,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _playFavorites() =>
      actions.queueRows(app.library.collectionRows(), playlistTitle: '我的收藏');

  Future<void> _playPlaylist(LibraryPlaylist list) => actions.queueRows(
    app.library.collectionRows(playlistId: list.id),
    groupTitle: list.name,
    playlistTitle: list.name,
  );

  Widget _followsCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors, {
    required bool dark,
    required int followCount,
  }) => Material(
    color: colors.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: colors.outlineVariant),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      key: const ValueKey('library-hub-follows'),
      onTap: () => app.navigate(AppPage.follows),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: colors.secondaryContainer.withValues(
                  alpha: dark ? .55 : .75,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                PhosphorIconsFill.users,
                size: 20,
                color: colors.secondary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '我的关注',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    followCount == 0 ? '关注喜欢的 UP 主并查看合集' : '查看已关注作者的合集与最新投稿',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            if (followCount > 0) ...[
              const SizedBox(width: 8),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: context.musicSoftSurface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3,
                  ),
                  child: Text(
                    '$followCount 位',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(width: 6),
            Icon(
              PhosphorIconsRegular.caretRight,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _playlistCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors, {
    required bool dark,
    required LibraryPlaylist list,
    required bool synced,
  }) {
    final memberCovers = <String>[];
    if (list.cover == null || list.cover!.isEmpty) {
      for (final member in app.library.members(list.id)) {
        final artwork = app.library.song(member.songId)?.artwork;
        if (artwork != null &&
            artwork.isNotEmpty &&
            !memberCovers.contains(artwork)) {
          memberCovers.add(artwork);
          if (memberCovers.length == 4) break;
        }
      }
    }
    final primaryCover = (list.cover != null && list.cover!.isNotEmpty)
        ? list.cover
        : memberCovers.firstOrNull;

    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => app.navigate(AppPage.playlist, playlist: list.id),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
          child: Row(
            children: [
              _PlaylistCover(
                customCover: list.cover,
                collageCovers: memberCovers,
                name: list.name,
                dark: dark,
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      list.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          '${list.count} 首歌曲',
                          style: theme.textTheme.bodySmall,
                        ),
                        if (synced) ...[
                          const SizedBox(width: 8),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.secondaryContainer.withValues(
                                alpha: dark ? .55 : .75,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 1,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    PhosphorIconsRegular.arrowsClockwise,
                                    size: 11,
                                    color: colors.secondary,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    '已同步',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontSize: 11,
                                      color: colors.secondary,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              if (list.count > 0)
                IconButton.filledTonal(
                  tooltip: '播放 ${list.name}',
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(38),
                    maximumSize: const Size.square(38),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    backgroundColor: colors.secondaryContainer.withValues(
                      alpha: dark ? .55 : .75,
                    ),
                    foregroundColor: colors.secondary,
                  ),
                  onPressed: () => _playPlaylist(list),
                  icon: const Icon(PhosphorIconsFill.play, size: 15),
                ),
              IconButton(
                tooltip: '${list.name} 更多操作',
                style: desktopIconStyle(size: 44),
                onPressed: () async {
                  final selected = await showMobileActionSheet(
                    context,
                    title: list.name,
                    subtitle: '${list.count} 首歌曲',
                    artwork: primaryCover,
                    actions: const [
                      RowAction(
                        'open',
                        '打开歌单',
                        PhosphorIconsRegular.folderOpen,
                      ),
                      RowAction('cover', '更换封面…', PhosphorIconsRegular.image),
                      RowAction(
                        'rename',
                        '歌单改名',
                        PhosphorIconsRegular.pencilSimple,
                      ),
                      RowAction.divider(),
                      RowAction(
                        'delete',
                        '删除歌单',
                        PhosphorIconsRegular.trash,
                        danger: true,
                      ),
                    ],
                  );
                  if (!context.mounted || selected == null) return;
                  switch (selected) {
                    case 'open':
                      app.navigate(AppPage.playlist, playlist: list.id);
                    case 'cover':
                      await actions.collectionCover(playlist: list);
                    case 'rename':
                      await actions.renamePlaylist(list);
                    case 'delete':
                      await actions.deletePlaylist(list);
                  }
                },
                icon: const Icon(PhosphorIconsRegular.dotsThree, size: 20),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaylistCover extends StatelessWidget {
  const _PlaylistCover({
    required this.customCover,
    required this.collageCovers,
    required this.name,
    required this.dark,
  });

  final String? customCover;
  final List<String> collageCovers;
  final String name;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    const size = 56.0;
    const radius = 11.0;
    if (customCover != null && customCover!.isNotEmpty) {
      return Artwork(
        customCover,
        size: size,
        radius: radius,
        label: '$name 封面',
      );
    }
    if (collageCovers.length >= 4) {
      const cell = (size - 1.5) / 2;
      return Semantics(
        label: '$name 封面',
        image: true,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: SizedBox.square(
            dimension: size,
            child: ColoredBox(
              color: Theme.of(context).colorScheme.outlineVariant,
              child: Column(
                children: [
                  Row(
                    children: [
                      Artwork(collageCovers[0], size: cell, radius: 0),
                      const SizedBox(width: 1.5),
                      Artwork(collageCovers[1], size: cell, radius: 0),
                    ],
                  ),
                  const SizedBox(height: 1.5),
                  Row(
                    children: [
                      Artwork(collageCovers[2], size: cell, radius: 0),
                      const SizedBox(width: 1.5),
                      Artwork(collageCovers[3], size: cell, radius: 0),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (collageCovers.isNotEmpty) {
      return Artwork(
        collageCovers.first,
        size: size,
        radius: radius,
        label: '$name 封面',
      );
    }
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.secondaryContainer.withValues(alpha: dark ? .65 : .85),
            context.musicSoftSurface,
          ],
        ),
        border: Border.all(
          color: colors.secondary.withValues(alpha: dark ? .24 : .16),
        ),
      ),
      child: Icon(
        PhosphorIconsFill.musicNotesSimple,
        size: 24,
        color: colors.secondary.withValues(alpha: .88),
      ),
    );
  }
}
