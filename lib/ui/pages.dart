import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../playback/models.dart';
import 'actions.dart';
import 'desktop_menu.dart';
import 'theme.dart';
import 'choice_dialog.dart';
import 'desktop_dropdown.dart';
import 'widgets.dart';
import 'library_hub_page.dart';
import 'library_page.dart';
import 'browse_pages.dart';
import 'playlist_square_page.dart';
import 'settings_page.dart';
import 'maintenance_page.dart';
export 'library_page.dart' show LibraryPage, LibraryToolbarController;

class _DiscoverPage extends StatefulWidget {
  const _DiscoverPage({
    required this.app,
    required this.actions,
    required this.sourceRow,
  });
  final AppState app;
  final MusicActions actions;
  final Widget Function(MediaEntry, int) sourceRow;

  @override
  State<_DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<_DiscoverPage> {
  bool followList = true;

  Future<void> _refreshDiscover() async {
    final app = widget.app;
    final followed = app.follows.any(
      (author) => app.sourceEnabled(author.provider),
    );
    await Future.wait([
      app.refreshDiscoveryCharts(),
      if (followed) app.loadFollowUpdates(),
    ]);
    if (!mounted) return;
    if (app.discoveryConfig.showDiscoverChartPicks && app.canDrawChartPicks) {
      app.drawChartPicks();
    }
    if (followed && app.canDrawFollowPicks) app.drawFollowPicks();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final compact = isCompactScreen(context);
    final picks = app.chartPicks;
    final pickSongs = picks.map((pick) => pick.song).toList();
    final chartActions = [
      _drawButton(
        context,
        'chart-discovery-draw',
        app.canDrawChartPicks ? app.drawChartPicks : null,
      ),
      OutlinedButton(
        style: compact
            ? mobilePillButtonStyle(context)
            : desktopOutlineStyle(context),
        onPressed: picks.isEmpty
            ? null
            : () => widget.actions.playItems(
                pickSongs.map(PlaybackItem.chart).toList(),
                groupTitle: '榜单精选',
              ),
        child: const Text('播放全部'),
      ),
      DialogTriggerButton(
        key: const ValueKey('chart-discovery-playlist'),
        style: compact
            ? mobilePillButtonStyle(context)
            : desktopOutlineStyle(context),
        onPressed: picks.isEmpty
            ? null
            : () => widget.actions.addChartsToPlaylist(pickSongs),
        icon: const Icon(PhosphorIconsRegular.playlist, size: 16),
        child: const Text('加入歌单'),
      ),
      if (app.discoveryConfig.chartsEnabled)
        TextButton(
          style: compactTouchButtonStyle(context),
          onPressed: () => app.navigate(AppPage.charts),
          child: const Text('查看榜单'),
        ),
    ];
    final followed = app.follows.any(
      (author) => app.sourceEnabled(author.provider),
    );
    final followPicks = app.followPicks;
    final followDraw = followed
        ? _drawButton(
            context,
            'follow-discovery-draw',
            app.canDrawFollowPicks ? app.drawFollowPicks : null,
          )
        : null;
    void openFollowUpdates() {
      app.browseView('follows').tab = 'updates';
      app.navigate(AppPage.follows);
    }

    final insets = MusicPageInsets.of(context);
    final showChartPicks = app.discoveryConfig.showDiscoverChartPicks;
    final slivers = <Widget>[
      if (showChartPicks) ...[
        SliverToBoxAdapter(
          child: _shelfHeader(
            context,
            title: '榜单精选',
            count: picks.length,
            actions: compact
                ? const []
                : [Wrap(spacing: 8, children: chartActions)],
            mobileActionBar: compact
                ? Wrap(spacing: 8, runSpacing: 8, children: chartActions)
                : null,
          ),
        ),
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ResourceNotice(
                busy: picks.isEmpty && app.chartDiscoveryBusy,
                error: app.chartDiscoveryIssue,
                message:
                    picks.isEmpty &&
                        app.chartDiscoveryBusy &&
                        app.canDrawChartPicks
                    ? '部分榜单已就绪，可以先抽取。'
                    : null,
                retry: app.canDrawChartPicks
                    ? app.drawChartPicks
                    : app.refreshDiscoveryCharts,
              ),
              if (picks.isEmpty &&
                  !app.chartDiscoveryBusy &&
                  app.chartDiscoveryIssue == null)
                EmptyMessage(
                  '榜单读取后就能开始选歌',
                  action: OutlinedButton(
                    onPressed: app.refreshDiscoveryCharts,
                    child: const Text('读取榜单'),
                  ),
                ),
            ],
          ),
        ),
        if (picks.isNotEmpty)
          ListenableBuilder(
            listenable: app.playback,
            builder: (context, _) => SliverList.builder(
              itemCount: picks.length,
              itemBuilder: (context, index) {
                final pick = picks[index];
                return ChartSongRow(
                  key: ValueKey('chart-pick-${pick.key}'),
                  app: app,
                  actions: widget.actions,
                  song: pick.song,
                  appearances: pick.appearances,
                );
              },
            ),
          ),
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: compact ? 24 : 32),
              const Divider(),
              SizedBox(height: compact ? 18 : 24),
            ],
          ),
        ),
      ],
      SliverToBoxAdapter(
        child: _shelfHeader(
          context,
          title: '关注精选',
          count: followPicks.length,
          info: '从已关注 UP 主近期的音乐投稿中随机选歌。',
          actions: compact
              ? [
                  if (followed) ...[
                    IconButton.outlined(
                      tooltip: '刷新关注投稿',
                      style: mobileCircleIconStyle(context, size: 40),
                      onPressed: app.followUpdates.busy
                          ? null
                          : app.loadFollowUpdates,
                      icon: const Icon(
                        PhosphorIconsRegular.arrowsClockwise,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  OutlinedButton(
                    style: mobilePillButtonStyle(
                      context,
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: openFollowUpdates,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('查看全部'),
                        SizedBox(width: 2),
                        Icon(PhosphorIconsRegular.caretRight, size: 14),
                      ],
                    ),
                  ),
                ]
              : [
                  ..._followActions(
                    context,
                    followPicks,
                    draw: followDraw,
                    refreshLabel: followed ? '刷新关注投稿' : null,
                    refresh: app.followUpdates.busy
                        ? null
                        : app.loadFollowUpdates,
                  ),
                  TextButton(
                    onPressed: openFollowUpdates,
                    child: const Text('最近更新'),
                  ),
                ],
          mobileActionBar: followDraw == null
              ? null
              : Align(alignment: Alignment.centerLeft, child: followDraw),
        ),
      ),
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ResourceNotice(
              busy: app.followUpdates.busy,
              error: app.followDiscoveryIssue ?? app.followUpdates.error,
              message: app.followUpdateIssue,
              retry: app.followDiscoveryIssue != null && app.canDrawFollowPicks
                  ? app.drawFollowPicks
                  : app.loadFollowUpdates,
            ),
            if (followPicks.isEmpty &&
                !app.followUpdates.busy &&
                app.followDiscoveryIssue == null &&
                app.followUpdates.error == null)
              EmptyMessage(
                followed ? '暂时没有可推荐的音乐投稿。' : '先关注喜欢的作者',
                verticalPadding: compact ? 28 : 56,
                action: followed
                    ? null
                    : OutlinedButton(
                        style: compact
                            ? mobilePillButtonStyle(context)
                            : desktopOutlineStyle(context),
                        onPressed: () => app.navigate(AppPage.follows),
                        child: const Text('添加关注'),
                      ),
              ),
          ],
        ),
      ),
      if (followPicks.isNotEmpty)
        (followList || compact)
            ? ListenableBuilder(
                listenable: app.playback,
                builder: (context, _) => SliverList.builder(
                  itemCount: followPicks.length,
                  itemBuilder: (context, index) {
                    final entry = followPicks[index];
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        widget.sourceRow(entry, index),
                        const Divider(),
                      ],
                    );
                  },
                ),
              )
            : _coverSliver(followPicks),
    ];
    final scrollView = CustomScrollView(
      key: const PageStorageKey('discover-desktop'),
      physics: compact ? const AlwaysScrollableScrollPhysics() : null,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            0,
            compact ? 10 : insets.top,
            insets.scrollbarGutter,
            24,
          ),
          sliver: SliverMainAxisGroup(slivers: slivers),
        ),
      ],
    );
    if (!compact) return scrollView;
    final featuredTab = RefreshIndicator(
      key: const ValueKey('discover-refresh'),
      onRefresh: _refreshDiscover,
      child: scrollView,
    );
    if (!app.discoveryConfig.playlistSquareEnabled) {
      return Padding(
        padding: EdgeInsets.only(top: insets.top),
        child: featuredTab,
      );
    }
    return MobileSegmentedPageView<String>(
      tabs: const ['featured', 'playlists'],
      labels: const {'featured': '精选', 'playlists': '歌单广场'},
      icons: const {
        'featured': PhosphorIconsRegular.compass,
        'playlists': PhosphorIconsRegular.squaresFour,
      },
      selected: app.discoverTab,
      itemKey: (id) => ValueKey('discover-tab-$id'),
      pageViewKey: const ValueKey('discover-mobile-pages'),
      onSelected: app.selectDiscoverTab,
      children: [
        featuredTab,
        PlaylistSquareBrowsePage(
          app: app,
          actions: widget.actions,
          embedded: true,
        ),
      ],
    );
  }

  Widget _drawButton(BuildContext context, String key, VoidCallback? draw) =>
      FilledButton.icon(
        key: ValueKey(key),
        style: isCompactScreen(context)
            ? mobilePillButtonStyle(context, filled: true)
            : desktopButtonStyle(context, filled: true),
        onPressed: draw,
        icon: const Icon(PhosphorIconsRegular.shuffle, size: 16),
        label: const Text('换一批'),
      );

  List<Widget> _followActions(
    BuildContext context,
    List<MediaEntry> entries, {
    Widget? draw,
    String? refreshLabel,
    VoidCallback? refresh,
  }) {
    final colors = Theme.of(context).colorScheme;
    return [
      DecoratedBox(
        decoration: BoxDecoration(
          color: context.musicSoftSurface,
          border: Border.all(color: colors.outline),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (asList, label, icon) in const [
                (false, '封面视图', PhosphorIconsRegular.squaresFour),
                (true, '列表视图', PhosphorIconsRegular.listBullets),
              ])
                IconButton(
                  tooltip: label,
                  style: desktopIconStyle(size: 28),
                  isSelected: followList == asList,
                  onPressed: () => setState(() => followList = asList),
                  selectedIcon: Icon(icon, color: colors.secondary, size: 18),
                  icon: Icon(icon, size: 18),
                ),
            ],
          ),
        ),
      ),
      const SizedBox(width: 12),
      if (draw != null) ...[draw, const SizedBox(width: 4)],
      OutlinedButton.icon(
        style: desktopOutlineStyle(context),
        onPressed: entries.isEmpty
            ? null
            : () => widget.actions.playItems(
                entries.map(PlaybackItem.source).toList(),
                groupTitle: '关注精选',
              ),
        icon: const Icon(PhosphorIconsFill.play, size: 16),
        label: const Text('播放全部'),
      ),
      const SizedBox(width: 4),
      DialogTriggerButton(
        style: desktopOutlineStyle(context),
        onPressed: entries.isEmpty
            ? null
            : () => widget.actions.addSourcesToPlaylist(entries),
        icon: const Icon(PhosphorIconsRegular.playlist, size: 16),
        child: const Text('加入歌单'),
      ),
      if (refreshLabel != null) ...[
        const SizedBox(width: 4),
        IconButton.outlined(
          tooltip: refreshLabel,
          style: desktopIconStyle().copyWith(
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            side: WidgetStatePropertyAll(BorderSide(color: colors.outline)),
            backgroundColor: WidgetStatePropertyAll(context.musicSoftSurface),
          ),
          onPressed: refresh,
          icon: const Icon(PhosphorIconsRegular.arrowsClockwise, size: 19),
        ),
      ],
    ];
  }

  Widget _shelfHeader(
    BuildContext context, {
    required String title,
    int? count,
    String? info,
    required List<Widget> actions,
    Widget? mobileActionBar,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final compact = isCompactScreen(context);
    final heading = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 36),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge,
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                color: Color.lerp(colors.surface, colors.onSurface, .1),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                child: Text(
                  '$count 首',
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                ),
              ),
            ),
          ],
          if (info != null) ...[
            SizedBox(width: compact ? 4 : 8),
            Tooltip(
              message: info,
              triggerMode: compact ? TooltipTriggerMode.tap : null,
              preferBelow: true,
              child: Padding(
                padding: EdgeInsets.all(compact ? 6 : 2),
                child: Icon(
                  PhosphorIconsRegular.info,
                  size: compact ? 16 : 14,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (compact)
          Row(
            children: [
              Expanded(child: heading),
              if (actions.isNotEmpty) ...[
                const SizedBox(width: 8),
                Row(mainAxisSize: MainAxisSize.min, children: actions),
              ],
            ],
          )
        else
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              heading,
              Wrap(
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              ),
            ],
          ),
        if (compact && mobileActionBar != null) ...[
          const SizedBox(height: 12),
          mobileActionBar,
        ],
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _coverSliver(List<MediaEntry> items) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final maxWidth = constraints.crossAxisExtent;
      final columns = maxWidth >= 800
          ? 4
          : maxWidth >= 600
          ? 3
          : 2;
      final compact = MediaQuery.sizeOf(context).width <= 1250;
      final gap = isCompactScreen(context)
          ? 12.0
          : compact
          ? 16.0
          : 24.0;
      final width = (maxWidth - gap * (columns - 1)) / columns;
      final rowCount = (items.length + columns - 1) ~/ columns;
      return SliverList.builder(
        itemCount: rowCount,
        itemBuilder: (context, row) {
          final start = row * columns;
          return Padding(
            padding: EdgeInsets.only(
              bottom: row == rowCount - 1 ? 0 : (compact ? 16 : 28),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var column = 0; column < columns; column++) ...[
                  if (column > 0) SizedBox(width: gap),
                  SizedBox(
                    width: width,
                    child: start + column < items.length
                        ? _DiscoveryCover(
                            entry: items[start + column],
                            size: width,
                            actions: widget.actions,
                            app: widget.app,
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          );
        },
      );
    },
  );
}

class _DiscoveryCover extends StatefulWidget {
  const _DiscoveryCover({
    required this.entry,
    required this.size,
    required this.actions,
    required this.app,
  });
  final MediaEntry entry;
  final double size;
  final MusicActions actions;
  final AppState app;

  @override
  State<_DiscoveryCover> createState() => _DiscoveryCoverState();
}

class _DiscoveryCoverState extends State<_DiscoveryCover> {
  bool hovering = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final actions = widget.actions;
    final favorite = widget.app.library.isSourceFavorite(entry.ref);
    final theme = Theme.of(context);
    final compact = isCompactScreen(context);
    final textScale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : desktopMotion;
    Future<void> openSheet() async {
      final id = await showMobileActionSheet(
        context,
        title: entry.title,
        subtitle: entry.uploader ?? 'B站音乐',
        artwork: entry.artwork,
        actions: sourceRowActions,
      );
      if (mounted && id != null) await actions.actSource(id, entry);
    }

    final titleWidget = Text(
      entry.title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyLarge?.copyWith(
        fontSize: compact ? 14 : null,
        fontWeight: FontWeight.w500,
        height: 1.45,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MouseRegion(
          onEnter: (_) => setState(() => hovering = true),
          onExit: (_) => setState(() => hovering = false),
          child: Stack(
            children: [
              AnimatedScale(
                scale: hovering ? 1.02 : 1,
                duration: motion,
                curve: desktopEnter,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => actions.playSource(entry),
                  onLongPress: compact ? openSheet : null,
                  child: Artwork(
                    entry.artwork,
                    size: widget.size,
                    label: '${entry.title} 的封面',
                  ),
                ),
              ),
              if (compact || hovering || favorite)
                Positioned(
                  right: 6,
                  top: 6,
                  child: IconButton.filled(
                    tooltip: favorite ? '取消收藏' : '收藏歌曲',
                    style: desktopIconStyle(size: compact ? 34 : 36).copyWith(
                      backgroundColor: WidgetStatePropertyAll(
                        compact
                            ? const Color(0x99000000)
                            : const Color(0xAA000000),
                      ),
                      foregroundColor: WidgetStatePropertyAll(
                        favorite ? theme.colorScheme.secondary : Colors.white,
                      ),
                    ),
                    onPressed: () =>
                        actions.perform(() => widget.app.toggleFavorite(entry)),
                    icon: Icon(
                      favorite
                          ? PhosphorIconsFill.heart
                          : PhosphorIconsRegular.heart,
                      size: 18,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        InkWell(
          onTap: () => actions.playSource(entry),
          onLongPress: compact ? openSheet : null,
          borderRadius: BorderRadius.circular(6),
          child: compact
              ? SizedBox(
                  height: (42 * textScale + 6).ceilToDouble(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 2,
                      vertical: 2,
                    ),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: titleWidget,
                    ),
                  ),
                )
              : SizedBox(
                  height: 45,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: titleWidget,
                    ),
                  ),
                ),
        ),
        const SizedBox(height: 4),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 36),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (entry.artists.isNotEmpty)
                      Text(
                        entry.artists.join(' / '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      )
                    else if (entry.uploader case final uploader?)
                      Text(
                        uploader,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    if (!compact &&
                        entry.artists.isNotEmpty &&
                        entry.uploader != null &&
                        !entry.artists.contains(entry.uploader))
                      Text(
                        entry.uploader!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
              if (!compact)
                Text(
                  'B站',
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                ),
              if (compact)
                IconButton(
                  tooltip: '${entry.title} 的更多操作',
                  style: desktopIconStyle(size: 36),
                  icon: const Icon(PhosphorIconsRegular.dotsThree, size: 20),
                  onPressed: openSheet,
                )
              else
                DesktopPopupMenuButton<String>(
                  tooltip: '${entry.title} 的更多操作',
                  style: desktopIconStyle(),
                  icon: const Icon(PhosphorIconsRegular.dotsThree, size: 20),
                  onSelected: (id) => actions.actSource(id, entry),
                  itemBuilder: (_) => [
                    for (final action in sourceRowActions)
                      PopupMenuItem(
                        value: action.id,
                        child: Text(action.label),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class MusicPages extends StatelessWidget {
  const MusicPages({
    super.key,
    required this.app,
    required this.actions,
    this.libraryToolbar,
  });
  final AppState app;
  final MusicActions actions;
  final LibraryToolbarController? libraryToolbar;
  @override
  Widget build(BuildContext context) => switch (app.page) {
    AppPage.discover => _discover(context),
    AppPage.search => _search(context),
    AppPage.charts => ListenableBuilder(
      listenable: app.playback,
      builder: (context, _) => ChartsBrowsePage(app: app, actions: actions),
    ),
    AppPage.playlistSquare => PlaylistSquareBrowsePage(
      app: app,
      actions: actions,
    ),
    AppPage.externalPlaylist => ListenableBuilder(
      listenable: app.playback,
      builder: (context, _) =>
          ExternalPlaylistDetailPage(app: app, actions: actions),
    ),
    AppPage.follows => FollowsHostPage(app: app, actions: actions),
    AppPage.library => ListenableBuilder(
      listenable: app.playback,
      builder: (context, _) => isCompactScreen(context)
          ? MobileLibraryHubPage(app: app, actions: actions)
          : LibraryPage(
              key: const ValueKey('library-desktop-favorites'),
              app: app,
              actions: actions,
              toolbarController: libraryToolbar,
            ),
    ),
    AppPage.favorites || AppPage.playlist => ListenableBuilder(
      listenable: app.playback,
      builder: (context, _) => LibraryPage(
        key: ValueKey('${app.page}:${app.playlistId}'),
        app: app,
        actions: actions,
        toolbarController: libraryToolbar,
      ),
    ),
    AppPage.songs => MaintenancePage(app: app, actions: actions),
    AppPage.settings => SettingsPage(app: app, actions: actions),
    AppPage.creator => CreatorBrowsePage(app: app, actions: actions),
    AppPage.collection => CollectionBrowsePage(app: app, actions: actions),
    AppPage.player => const SizedBox.shrink(),
  };
  Widget _sourceRow(MediaEntry entry, int index) {
    return TrackRow(
      title: entry.title,
      subtitle: [
        if (entry.uploader != null) entry.uploader!,
        if (entry.publishedAt != null)
          '${entry.publishedAt!.year}/${entry.publishedAt!.month}/${entry.publishedAt!.day}',
        if (entry.playCount != null) '${countLabel(entry.playCount!)} 次播放',
      ].join(' · '),
      artwork: entry.artwork,
      index: index,
      duration: entry.duration,
      selected: app.playback.committed?.entry?.ref == entry.ref,
      favorite: app.library.isSourceFavorite(entry.ref),
      onPlay: () => actions.playSource(entry),
      onFavorite: () => actions.perform(() => app.toggleFavorite(entry)),
      actions: sourceRowActions,
      onAction: (id) => actions.actSource(id, entry),
    );
  }

  Widget _list({
    required Widget header,
    required int count,
    required Widget Function(int) row,
    Widget? footer,
    Widget? empty,
    Future<void> Function()? onRefresh,
    VoidCallback? onLoadMore,
    bool canLoadMore = false,
    bool loadingMore = false,
  }) => Builder(
    builder: (context) {
      final insets = MusicPageInsets.of(context);
      Widget view = CustomScrollView(
        physics: onRefresh != null
            ? const AlwaysScrollableScrollPhysics()
            : null,
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              0,
              insets.top,
              insets.scrollbarGutter,
              0,
            ),
            sliver: SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(child: header),
                if (count == 0)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: empty ?? const EmptyMessage('暂时没有内容'),
                  )
                else
                  SliverList.builder(
                    itemCount: count,
                    itemBuilder: (_, index) => row(index),
                  ),
                if (footer != null) SliverToBoxAdapter(child: footer),
              ],
            ),
          ),
        ],
      );
      if (onLoadMore != null && canLoadMore) {
        view = NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (!loadingMore &&
                notification is ScrollUpdateNotification &&
                notification.metrics.pixels > 0 &&
                notification.metrics.extentAfter <= 240) {
              onLoadMore();
            }
            return false;
          },
          child: view,
        );
      }
      if (onRefresh == null) return view;
      return RefreshIndicator(onRefresh: onRefresh, child: view);
    },
  );
  Widget _discover(BuildContext context) =>
      _DiscoverPage(app: app, actions: actions, sourceRow: _sourceRow);

  Widget _search(BuildContext context) {
    final compact = isCompactScreen(context);
    final videos = app.videos.data;
    final users = app.users.data;
    final resource = app.userSearch ? app.users : app.videos;
    final visibleVideos = app.visibleSearch;
    final count = app.userSearch
        ? users?.items.length ?? 0
        : visibleVideos.length;
    final currentPage = app.userSearch ? users?.page : videos?.page;
    final hasMore =
        app.canPageSearch &&
        (app.userSearch ? users?.hasMore : videos?.hasMore) == true;
    final hidden = app.hiddenSearchSummary;
    return _list(
      onRefresh: compact && app.query.isNotEmpty
          ? () => app.search(app.query, refresh: true)
          : null,
      onLoadMore: compact && currentPage != null && app.query.isNotEmpty
          ? () =>
                app.search(app.query, pageNumber: currentPage + 1, append: true)
          : null,
      canLoadMore: compact && count > 0 && hasMore && resource.error == null,
      loadingMore: resource.busy,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!compact)
            PageHeading(
              app.query.isEmpty ? '搜索' : '“${app.query}”',
              subtitle: app.query.isEmpty
                  ? '寻找歌曲、视频或 UP 主'
                  : app.userSearch
                  ? 'UP 主搜索结果'
                  : '视频搜索结果',
            ),
          Wrap(
            spacing: 8,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MusicSegmentedTabs<bool>(
                labels: const {false: '歌曲', true: '用户'},
                icons: const {
                  false: PhosphorIconsRegular.musicNotes,
                  true: PhosphorIconsRegular.user,
                },
                selected: app.userSearch,
                onSelected: (value) {
                  if (app.userSearch == value) return;
                  app.userSearch = value;
                  app.search(app.query);
                },
              ),
              if (!app.userSearch) ...[
                if (compact)
                  MobilePickerButton<String>(
                    title: '视频排序',
                    prefix: '排序',
                    value: app.searchOrder,
                    options: const [
                      (value: 'totalrank', label: '综合排序', subtitle: null),
                      (value: 'click', label: '最多播放', subtitle: null),
                      (value: 'pubdate', label: '最新发布', subtitle: null),
                      (value: 'stow', label: '最多收藏', subtitle: null),
                    ],
                    onSelected: (value) {
                      app.searchOrder = value;
                      app.search(app.query);
                    },
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 164),
                    child: DesktopDropdownFormField<String>(
                      initialValue: app.searchOrder,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: '排序',
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'totalrank',
                          child: Text('综合排序'),
                        ),
                        DropdownMenuItem(value: 'click', child: Text('最多播放')),
                        DropdownMenuItem(value: 'pubdate', child: Text('最新发布')),
                        DropdownMenuItem(value: 'stow', child: Text('最多收藏')),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          app.searchOrder = value;
                          app.search(app.query);
                        }
                      },
                    ),
                  ),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    app.musicOnly = !app.musicOnly;
                    app.search(app.query);
                  },
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Checkbox(
                          value: app.musicOnly,
                          onChanged: (value) {
                            app.musicOnly = value ?? true;
                            app.search(app.query);
                          },
                        ),
                        const Text('仅音乐区'),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          if (resource.error == null && app.previousSearchLabel != null)
            Text(app.previousSearchLabel!),
          ResourceNotice(
            busy: resource.busy,
            error: resource.error,
            retry: () => app.retrySearch(),
            cancel: () => app.cancelSearch(),
          ),
          if (hidden != null)
            Wrap(
              children: [
                Text(hidden),
                TextButton(
                  onPressed: () {
                    app.searchShowAll = true;
                    app.searchChanged();
                  },
                  child: const Text('显示全部'),
                ),
                if (hasMore && currentPage != null)
                  TextButton(
                    onPressed: resource.busy
                        ? null
                        : () => app.search(
                            app.query,
                            pageNumber: currentPage + 1,
                            append: true,
                          ),
                    child: const Text('下一页'),
                  ),
              ],
            ),
        ],
      ),
      count: app.query.isEmpty ? 0 : count,
      row: (index) {
        if (!app.userSearch) return _sourceRow(visibleVideos[index], index);
        final author = users!.items[index];
        final followed = app.follows.any((item) => item.id == author.id);
        return TrackRow(
          title: author.name,
          subtitle: author.description.isEmpty
              ? '${countLabel(author.fans)} 位粉丝'
              : author.description,
          artwork: author.avatar,
          onPlay: () => app.navigate(AppPage.creator, author: author),
          trailing: TextButton(
            style: desktopButtonStyle(context).copyWith(
              minimumSize: WidgetStatePropertyAll(Size(0, compact ? 44 : 36)),
            ),
            onPressed: () =>
                actions.perform(() => app.setFollow(author, !followed)),
            child: Text(followed ? '已关注' : '关注'),
          ),
        );
      },
      empty: EmptyMessage(
        app.query.isEmpty
            ? '搜索一首想听的歌'
            : resource.busy
            ? '正在搜索'
            : '暂时没有结果',
        detail: app.query.isEmpty
            ? '点击顶部搜索栏输入歌名、歌手或 UP 主。'
            : resource.error == null
            ? '试试其他关键词或关闭音乐区筛选。'
            : '请求未完成，重试后再查看结果。',
        icon: PhosphorIconsRegular.magnifyingGlass,
      ),
      footer: count == 0 || !app.canPageSearch
          ? null
          : PagePagination(
              collectionStyle: true,
              page: app.userSearch ? users!.page : videos!.page,
              total: app.userSearch ? users!.total : videos!.total,
              pageSize: app.userSearch ? users!.pageSize : videos!.pageSize,
              hasMore: app.userSearch ? users!.hasMore : videos!.hasMore,
              busy: resource.busy,
              onLoadMore: compact
                  ? () => app.search(
                      app.query,
                      pageNumber:
                          (app.userSearch ? users!.page : videos!.page) + 1,
                      append: true,
                    )
                  : null,
              onPage: (page) => app.search(app.query, pageNumber: page),
            ),
    );
  }
}
