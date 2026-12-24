import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../data/browse_models.dart';
import '../data/chart_discovery.dart';
import '../playback/models.dart';
import 'actions.dart';
import 'discovery_settings.dart';
import 'public_list_dialog.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'choice_dialog.dart';
import 'desktop_dropdown.dart';
import 'widgets.dart';

String browseDate(DateTime? value) => value == null
    ? '发布时间未知'
    : '${value.year}/${value.month.toString().padLeft(2, '0')}/${value.day.toString().padLeft(2, '0')}';
String browseDateTime(DateTime value, {bool seconds = false}) =>
    '${browseDate(value)} ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}${seconds ? ':${value.second.toString().padLeft(2, '0')}' : ''}';

class _BrowseCardTarget extends StatefulWidget {
  const _BrowseCardTarget({
    super.key,
    required this.autofocus,
    required this.onFocused,
    this.onOpen,
    required this.child,
  });
  final bool autofocus;
  final VoidCallback onFocused;
  final VoidCallback? onOpen;
  final Widget child;
  @override
  State<_BrowseCardTarget> createState() => _BrowseCardTargetState();
}

class _BrowseCardTargetState extends State<_BrowseCardTarget> {
  final focus = FocusNode(debugLabel: '浏览卡片');
  bool focused = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.autofocus) focus.requestFocus();
    });
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: focus,
    onFocusChange: (value) {
      if (value) widget.onFocused();
      setState(() => focused = value);
    },
    onKeyEvent: (node, event) {
      if (node.hasPrimaryFocus &&
          widget.onOpen != null &&
          event is KeyDownEvent &&
          [
            LogicalKeyboardKey.enter,
            LogicalKeyboardKey.space,
          ].contains(event.logicalKey)) {
        widget.onOpen!();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: Container(
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: focused
              ? Theme.of(context).colorScheme.secondary
              : Colors.transparent,
        ),
      ),
      child: widget.child,
    ),
  );
}

class BrowseTabs extends StatelessWidget {
  const BrowseTabs({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.icons = const {},
    this.wrapCompact = false,
  });
  final Map<String, String> labels;
  final String selected;
  final ValueChanged<String> onSelected;
  final Map<String, IconData> icons;
  final bool wrapCompact;

  @override
  Widget build(BuildContext context) {
    final compact = isCompactScreen(context);
    final horizontalStrip = compact && !wrapCompact;
    return MusicSegmentedTabs<String>(
      labels: labels,
      icons: icons,
      selected: selected,
      onSelected: onSelected,
      scrollable: horizontalStrip,
      wrap: !horizontalStrip && labels.length > 3,
      itemKey: (id) => ValueKey('browse-tab-$id'),
    );
  }
}

class BrowseList extends StatefulWidget {
  const BrowseList({
    super.key,
    required this.view,
    required this.header,
    required this.count,
    required this.row,
    this.footer,
    this.empty,
    this.gridMinWidth,
    this.gridHeight,
    this.fitGrid = false,
    this.onRefresh,
    this.refreshKey,
    this.onLoadMore,
    this.canLoadMore = false,
    this.loadingMore = false,
    this.includeTopInset = true,
    this.topInset,
    this.listKey = const ValueKey('browse-list'),
  });
  final BrowseViewState view;
  final Widget header;
  final int count;
  final Widget Function(int) row;
  final Widget? footer, empty;
  final double? gridMinWidth;
  final double Function(double width, double textScale)? gridHeight;
  final bool fitGrid;
  final Future<void> Function()? onRefresh;
  final Key? refreshKey;
  final VoidCallback? onLoadMore;
  final bool canLoadMore;
  final bool loadingMore;
  final bool includeTopInset;
  final double? topInset;
  final Key? listKey;
  @override
  State<BrowseList> createState() => _BrowseListState();
}

class _BrowseListState extends State<BrowseList> {
  int? _pendingLoadMoreCount;
  late final ScrollController scroll = ScrollController(
    initialScrollOffset: widget.view.scrollOffset,
  )..addListener(_onScroll);

  void _onScroll() {
    if (!scroll.hasClients) return;
    final position = scroll.position;
    widget.view.scrollOffset = position.pixels;
    if (widget.onLoadMore != null &&
        widget.canLoadMore &&
        !widget.loadingMore &&
        _pendingLoadMoreCount != widget.count &&
        position.pixels > 0 &&
        position.extentAfter <= 240) {
      _pendingLoadMoreCount = widget.count;
      widget.onLoadMore!();
    }
  }

  @override
  void didUpdateWidget(covariant BrowseList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.count != widget.count ||
        (oldWidget.loadingMore && !widget.loadingMore) ||
        !widget.canLoadMore) {
      _pendingLoadMoreCount = null;
    }
  }

  @override
  void dispose() {
    scroll.removeListener(_onScroll);
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final insets = MusicPageInsets.of(context);
    final list = CustomScrollView(
      controller: scroll,
      key: widget.listKey,
      physics: widget.onRefresh != null
          ? const AlwaysScrollableScrollPhysics()
          : null,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            0,
            widget.topInset ?? (widget.includeTopInset ? insets.top : 0),
            insets.scrollbarGutter,
            0,
          ),
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(child: widget.header),
              if (widget.count == 0)
                SliverToBoxAdapter(
                  child: widget.empty ?? const EmptyMessage('暂无内容'),
                ),
              if (widget.gridMinWidth != null && widget.count > 0)
                SliverLayoutBuilder(
                  builder: (context, constraints) {
                    var columns = math.max(
                      1,
                      ((constraints.crossAxisExtent + 16) /
                              (widget.gridMinWidth! + 16))
                          .floor(),
                    );
                    if (widget.fitGrid) {
                      columns = math.min(columns, widget.count);
                    }
                    final width =
                        (constraints.crossAxisExtent - (columns - 1) * 16) /
                        columns;
                    final scale =
                        MediaQuery.textScalerOf(context).scale(14) / 14;
                    return SliverGrid.builder(
                      itemCount: widget.count,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 16,
                        mainAxisSpacing: 16,
                        mainAxisExtent: widget.gridHeight!(width, scale),
                      ),
                      itemBuilder: (context, index) => widget.row(index),
                    );
                  },
                )
              else
                SliverList.builder(
                  itemCount: widget.count,
                  itemBuilder: (context, index) => widget.row(index),
                ),
              if (widget.footer != null)
                SliverToBoxAdapter(child: widget.footer!),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        ),
      ],
    );
    if (widget.onRefresh == null) return list;
    return RefreshIndicator(
      key: widget.refreshKey,
      onRefresh: widget.onRefresh!,
      child: list,
    );
  }
}

Widget browseSourceRow(
  AppState app,
  MusicActions actions,
  MediaEntry entry,
  int index,
  BrowseViewState view, {
  bool showDate = true,
}) => DecoratedBox(
  decoration: BoxDecoration(
    border: Border(
      bottom: BorderSide(
        color: Theme.of(actions.context).colorScheme.outlineVariant,
      ),
    ),
  ),
  child: TrackRow(
    key: ValueKey('browse-source-${entry.ref.key}:$index'),
    title: entry.title,
    sourceLabel: 'B站',
    subtitle: showDate
        ? entry.publishedAt == null
              ? '发布时间未知'
              : browseDateTime(entry.publishedAt!)
        : '',
    sourceAuthor: MediaQuery.sizeOf(actions.context).width > 1250
        ? entry.uploader ?? '作者未知'
        : null,
    searchResult: true,
    showSearchSource: true,
    showSubtitleWithAuthor: true,
    artwork: entry.artwork,
    index: index,
    duration: entry.duration,
    libraryResult: true,
    browseResult: true,
    favorite: app.library.isSourceFavorite(entry.ref),
    menuTitle: entry.title,
    menuSubtitle: 'B站视频 · 当前分 P',
    onPlay: () => actions.playSource(entry),
    onFavorite: () => actions.perform(() => app.toggleFavorite(entry)),
    actions: sourceRowActions,
    onAction: (id) => actions.actSource(id, entry),
    onFocused: () => view.focusedRow = '${entry.ref.key}:$index',
    autofocus: view.focusedRow == '${entry.ref.key}:$index',
  ),
);

Widget browseSourceHeader(BuildContext context) => LayoutBuilder(
  builder: (context, constraints) => constraints.maxWidth < 540
      ? const SizedBox(height: 12)
      : SearchTrackHeader(
          showAuthor: MediaQuery.sizeOf(context).width > 1250,
          showSource: true,
        ),
);

Widget browseAuthorHeading(
  BuildContext context,
  AppState app,
  MusicActions actions,
  Creator author,
) {
  final followed = app.follows.any((item) => item.id == author.id);
  final compact = isCompactScreen(context);
  return Padding(
    padding: EdgeInsets.symmetric(vertical: compact ? 14 : 24),
    child: Row(
      children: [
        ClipOval(
          child: Artwork(
            author.avatar,
            size: compact ? 48 : 56,
            label: '作者头像',
            placeholder: PhosphorIconsRegular.userCircle,
          ),
        ),
        SizedBox(width: compact ? 12 : 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                author.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  alignment: Alignment.centerLeft,
                  minimumSize: Size(0, compact ? 36 : 24),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => launchUrl(
                  Uri.parse('https://space.bilibili.com/${author.id}'),
                ),
                child: const Text('B站 · 查看作者主页'),
              ),
            ],
          ),
        ),
        SizedBox(width: compact ? 8 : 12),
        OutlinedButton.icon(
          key: const ValueKey('follow-creator'),
          style: compact
              ? mobilePillButtonStyle(context)
              : desktopButtonStyle(context).copyWith(
                  minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
                ),
          onPressed: () =>
              actions.perform(() => app.setFollow(author, !followed)),
          icon: Icon(
            followed ? PhosphorIconsRegular.check : PhosphorIconsRegular.plus,
            size: 16,
          ),
          label: Text(followed ? '取消关注' : '关注作者'),
        ),
      ],
    ),
  );
}

Widget _inlineExternalLink(
  BuildContext context,
  String label,
  VoidCallback onTap,
) {
  final color = Theme.of(context).colorScheme.secondary;
  return InkWell(
    borderRadius: BorderRadius.circular(6),
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: color, fontWeight: FontWeight.w500),
          ),
          const SizedBox(width: 2),
          Icon(PhosphorIconsRegular.arrowUpRight, size: 12, color: color),
        ],
      ),
    ),
  );
}

Widget browseContentHeading(
  BuildContext context,
  String title,
  int count,
  List<Widget> actions,
) => Padding(
  padding: const EdgeInsets.only(bottom: 16),
  child: LayoutBuilder(
    builder: (context, box) {
      final label = Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.titleLarge,
      );
      final controls = Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('$count 首', style: Theme.of(context).textTheme.bodySmall),
          ...actions,
        ],
      );
      return box.maxWidth < 700
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [label, const SizedBox(height: 12), controls],
            )
          : Row(
              children: [
                Expanded(child: label),
                controls,
              ],
            );
    },
  ),
);

class ChartsBrowsePage extends StatefulWidget {
  const ChartsBrowsePage({super.key, required this.app, required this.actions});
  final AppState app;
  final MusicActions actions;

  @override
  State<ChartsBrowsePage> createState() => _ChartsBrowsePageState();
}

class _ChartsBrowsePageState extends State<ChartsBrowsePage> {
  AppState get app => widget.app;
  MusicActions get actions => widget.actions;

  List<String> get _platformOrder =>
      app.discoveryConfig.enabledChartPlatformIds;
  Map<String, String> get _platformLabels =>
      app.discoveryConfig.enabledChartPlatformLabels;

  final Map<String, String> _rememberedKinds = {};
  late PageController _pageController;
  List<String> _lastPlatformOrder = const [];
  int _animationToken = 0;
  int? _activeAnimationToken;
  bool _syncScheduled = false;
  bool _syncAllowAnimation = true;
  bool _suppressPageChanged = false;
  int _lastSyncedPage = 0;

  bool get _animatingToTab => _activeAnimationToken != null;

  int _indexForProvider(String provider) {
    final index = _platformOrder.indexOf(provider);
    return index < 0 ? 0 : index;
  }

  String _kindForProvider(String provider) {
    final enabledKinds = app.discoveryConfig.enabledChartKindsFor(provider);
    if (provider == app.chartProvider &&
        enabledKinds.containsKey(app.chartKind)) {
      return app.chartKind;
    }
    final remembered = _rememberedKinds[provider];
    if (remembered != null && enabledKinds.containsKey(remembered)) {
      return remembered;
    }
    return enabledKinds.keys.firstOrNull ??
        chartChoices[provider]?.keys.firstOrNull ??
        'hot';
  }

  @override
  void initState() {
    super.initState();
    _rememberedKinds[app.chartProvider] = app.chartKind;
    _lastPlatformOrder = List<String>.of(_platformOrder);
    _lastSyncedPage = _indexForProvider(app.chartProvider);
    _pageController = PageController(initialPage: _lastSyncedPage);
  }

  @override
  void didUpdateWidget(covariant ChartsBrowsePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _rememberedKinds[app.chartProvider] = app.chartKind;
    _syncPageControllerToApp();
  }

  void _animatePageTo(int targetPage, {bool allowAnimation = true}) {
    if (!_pageController.hasClients) return;
    if (_pageController.page?.round() == targetPage) return;
    final token = ++_animationToken;
    _activeAnimationToken = token;
    final disableMotion =
        !allowAnimation ||
        MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled;
    if (disableMotion) {
      _pageController.jumpToPage(targetPage);
      if (_activeAnimationToken == token) {
        _activeAnimationToken = null;
      }
      return;
    }
    _pageController
        .animateToPage(
          targetPage,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          if (mounted && _activeAnimationToken == token) {
            _activeAnimationToken = null;
          }
        });
  }

  void _scheduleSyncPageController({bool allowAnimation = true}) {
    if (!allowAnimation) _syncAllowAnimation = false;
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final animate = _syncAllowAnimation;
      _syncScheduled = false;
      _syncAllowAnimation = true;
      _suppressPageChanged = false;
      if (!mounted || !_pageController.hasClients) return;
      final target = _indexForProvider(app.chartProvider);
      if (target == _lastSyncedPage &&
          (_animatingToTab || _pageController.page?.round() == target)) {
        return;
      }
      _lastSyncedPage = target;
      _animatePageTo(target, allowAnimation: animate);
    });
  }

  void _syncPageControllerToApp() {
    final currentOrder = _platformOrder;
    final orderChanged = !listEquals(_lastPlatformOrder, currentOrder);
    if (orderChanged) {
      _lastPlatformOrder = List<String>.of(currentOrder);
    }
    final target = _indexForProvider(app.chartProvider);
    if (!_pageController.hasClients) {
      if (_pageController.initialPage != target) {
        _pageController.dispose();
        _pageController = PageController(initialPage: target);
      }
      _lastSyncedPage = target;
      _suppressPageChanged = false;
      return;
    }
    final needsSync =
        orderChanged ||
        target != _lastSyncedPage ||
        (!_animatingToTab && _pageController.page?.round() != target);
    if (needsSync) {
      if (orderChanged || target != _lastSyncedPage) {
        _suppressPageChanged = true;
      }
      _scheduleSyncPageController(allowAnimation: !orderChanged);
    }
  }

  void _switchProvider(String provider, {bool animatePage = true}) {
    if (app.chartProvider == provider) return;
    _rememberedKinds[app.chartProvider] = app.chartKind;
    final enabledKinds = app.discoveryConfig.enabledChartKindsFor(provider);
    final remembered = _rememberedKinds[provider];
    final nextKind =
        (remembered != null && enabledKinds.containsKey(remembered))
        ? remembered
        : (enabledKinds.keys.firstOrNull ??
              chartChoices[provider]?.keys.firstOrNull ??
              'hot');
    final targetPage = _indexForProvider(provider);
    _lastSyncedPage = targetPage;
    app.chartProvider = provider;
    app.chartKind = nextKind;
    app.chartPeriod = 'latest';
    app.loadCharts(clear: true, onlyIfStale: true);
    if (animatePage && _pageController.hasClients) {
      _animatePageTo(targetPage);
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Widget? _chartSelector(
    BuildContext context, {
    required String provider,
    required String kind,
    required MusicChart? chart,
    bool showMobilePrefix = true,
  }) {
    final kinds = app.discoveryConfig.enabledChartKindsFor(provider);
    if (kinds.length > 1) {
      final selectedKind = kinds.containsKey(kind) ? kind : kinds.keys.first;
      return _select(context, '选择榜单', selectedKind, kinds, (value) {
        _rememberedKinds[provider] = value;
        app.chartProvider = provider;
        app.chartKind = value;
        app.loadCharts(clear: true, onlyIfStale: true);
      }, showMobilePrefix: showMobilePrefix);
    }
    if (provider == 'bilibili') {
      return _select(
        context,
        'B站热歌榜期次',
        app.chartPeriod,
        {
          'latest': '最新一期',
          for (final period in chart?.periods ?? <ChartPeriod>[])
            period.id:
                '第 ${period.number} 期 · ${browseDate(period.publishedAt)}',
        },
        (value) {
          app.chartPeriod = value;
          app.loadCharts(onlyIfStale: true);
        },
        showMobilePrefix: showMobilePrefix,
        period: true,
      );
    }
    return null;
  }

  Widget _buildMobilePage(BuildContext context, String provider) {
    final isCurrent = provider == app.chartProvider;
    final kind = _kindForProvider(provider);
    final chart = isCurrent
        ? app.chartDetails
        : app.cachedChartFor(provider, kind);
    final songs = isCurrent
        ? (app.charts.data ?? chart?.songs ?? const <CatalogueSong>[])
        : (chart?.songs ?? const <CatalogueSong>[]);
    final busy = isCurrent && app.charts.busy;
    final error = isCurrent ? app.charts.error : null;
    final headerArtwork = (chart?.artwork != null && chart!.artwork!.isNotEmpty)
        ? chart.artwork
        : songs
              .map((song) => song.artwork)
              .whereType<String>()
              .where((value) => value.isNotEmpty)
              .firstOrNull;
    final visibleCount = math.min(
      songs.length,
      (isCurrent ? app.chartPage : 1) * app.chartPageSize,
    );
    final shown = songs.take(visibleCount).toList();
    final hasMoreCharts = isCurrent && shown.length < songs.length;
    void loadMoreCharts() {
      if (!hasMoreCharts || app.charts.busy) return;
      app.chartPage = (shown.length / app.chartPageSize).ceil() + 1;
      app.changed();
    }

    final id =
        'charts:$provider:$kind:${chart?.period?.id ?? (isCurrent ? app.chartPeriod : 'latest')}';
    final view = app.browseView(id);
    final fallbackTitle =
        '${_platformLabels[provider] ?? '音乐榜单'} · ${chartChoices[provider]?[kind] ?? ''}';
    return BrowseList(
      key: ValueKey(id),
      listKey: ValueKey('browse-list-$provider'),
      includeTopInset: false,
      view: view,
      refreshKey: ValueKey('charts-refresh-$provider'),
      onRefresh: () => app.loadCharts(force: true),
      onLoadMore: isCurrent ? loadMoreCharts : null,
      canLoadMore: hasMoreCharts,
      loadingMore: busy,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (headerArtwork != null && headerArtwork.isNotEmpty) ...[
                Artwork(
                  headerArtwork,
                  size: 56,
                  radius: 10,
                  label: '${chart?.title ?? fallbackTitle}封面',
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 2,
                      children: [
                        Text(
                          chart?.title ?? fallbackTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        if (songs.isNotEmpty)
                          Text(
                            '${songs.length} 首',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
                    ),
                    if (chart != null) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '${chart.period == null ? '' : '第 ${chart.period!.number} 期 · '}${chart.updatedAt == null ? '' : '更新 ${browseDate(chart.updatedAt)} · '}获取于 ${browseDateTime(chart.fetchedAt)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          _inlineExternalLink(
                            context,
                            '查看原榜',
                            () => launchUrl(Uri.parse(chart.sourceUrl)),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          MobileActionBar(
            primary: FilledButton.icon(
              key: isCurrent ? const ValueKey('play-chart-all') : null,
              style: mobilePillButtonStyle(context, filled: true),
              onPressed: songs.isEmpty
                  ? null
                  : () => actions.playItems(
                      songs.map(PlaybackItem.chart).toList(),
                    ),
              icon: const Icon(PhosphorIconsFill.play, size: 15),
              label: const Text(
                '播放全部',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            secondary: [
              if (_chartSelector(
                    context,
                    provider: provider,
                    kind: kind,
                    chart: chart,
                    showMobilePrefix: false,
                  )
                  case final selector?)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: provider == 'bilibili' ? 148 : 136,
                  ),
                  child: selector,
                ),
              IconButton.outlined(
                key: isCurrent ? const ValueKey('refresh-chart') : null,
                tooltip: '刷新榜单',
                style: mobileCircleIconStyle(context),
                onPressed: busy ? null : () => app.loadCharts(force: true),
                icon: const Icon(PhosphorIconsRegular.arrowClockwise, size: 18),
              ),
              IconButton.outlined(
                key: isCurrent ? const ValueKey('charts-manage-button') : null,
                tooltip: '管理榜单与排序',
                style: mobileCircleIconStyle(context),
                onPressed: () =>
                    openDiscoverySettingsPage(context, app, tab: 'charts'),
                icon: const Icon(
                  PhosphorIconsRegular.slidersHorizontal,
                  size: 18,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ResourceNotice(
            busy: busy,
            message: isCurrent
                ? (app.chartCacheIssue ??
                      (chart?.partial == true ? '当前显示部分榜单，刷新可重试完整榜单。' : null))
                : null,
            error: error == null
                ? null
                : '$error${songs.isEmpty ? '' : ' · 已保留上次读取的榜单。'}',
            retry: () => app.loadCharts(force: true),
            cancel: () {
              app.charts.cancel();
              app.changed();
            },
          ),
          if (isCurrent && app.playback.skippedItems.isNotEmpty)
            Text(
              '单曲不可用：${app.playback.skippedItems.map((item) => item.title).take(5).join('、')}，队列已保留这些歌曲。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
      empty: !isCurrent && chart == null
          ? const EmptyMessage('滑动松手后自动加载榜单')
          : null,
      count: shown.length,
      row: (index) {
        final song = shown[index];
        final rowKey = '${song.id}:$index';
        return ChartSongRow(
          key: ValueKey('chart-song-$provider-$rowKey'),
          app: app,
          actions: actions,
          song: song,
          index: (song.rank ?? index + 1) - 1,
          autofocus: view.focusedRow == rowKey,
          onFocused: () => view.focusedRow = rowKey,
        );
      },
      footer: chart == null || songs.isEmpty
          ? null
          : PagePagination(
              collectionStyle: true,
              page: isCurrent ? app.chartPage : 1,
              pageSize: app.chartPageSize,
              onPageSize: (size) {
                app.chartPageSize = size;
                app.chartPage = 1;
                app.changed();
              },
              total: songs.length,
              hasMore: hasMoreCharts,
              busy: busy,
              onLoadMore: isCurrent ? loadMoreCharts : null,
              onPage: (page) {
                app.chartPage = page;
                app.changed();
              },
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = isCompactScreen(context);
    final platformOrder = _platformOrder;
    final platformLabels = _platformLabels;
    if (platformOrder.isEmpty) {
      return Center(
        child: EmptyMessage(
          '当前没有已启用的榜单平台',
          action: FilledButton.icon(
            key: const ValueKey('charts-empty-manage'),
            style: compact
                ? mobilePillButtonStyle(context, filled: true)
                : desktopButtonStyle(context, filled: true),
            onPressed: () =>
                openDiscoverySettingsPage(context, app, tab: 'charts'),
            icon: const Icon(PhosphorIconsRegular.slidersHorizontal, size: 16),
            label: const Text('前往管理榜单'),
          ),
        ),
      );
    }
    _rememberedKinds[app.chartProvider] = app.chartKind;
    if (compact && platformOrder.contains(app.chartProvider)) {
      _syncPageControllerToApp();
      final insets = MusicPageInsets.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              0,
              insets.top,
              insets.scrollbarGutter,
              12,
            ),
            child: BrowseTabs(
              key: const ValueKey('charts-platform-tabs'),
              icons: chartPlatformIcons,
              labels: platformLabels,
              selected: app.chartProvider,
              onSelected: (value) => _switchProvider(value),
            ),
          ),
          Expanded(
            child: PageView.builder(
              key: const ValueKey('charts-page-view'),
              controller: _pageController,
              itemCount: platformOrder.length,
              onPageChanged: (index) {
                if (_animatingToTab || _suppressPageChanged) return;
                if (index < 0 || index >= platformOrder.length) return;
                if (_lastSyncedPage != _indexForProvider(app.chartProvider)) {
                  return;
                }
                final provider = platformOrder[index];
                if (provider == app.chartProvider) return;
                mobileHapticSelection();
                _switchProvider(provider, animatePage: false);
              },
              itemBuilder: (context, index) =>
                  _buildMobilePage(context, platformOrder[index]),
            ),
          ),
        ],
      );
    }

    final chart = app.chartDetails;
    final songs = app.charts.data ?? const <CatalogueSong>[];
    final headerArtwork = (chart?.artwork != null && chart!.artwork!.isNotEmpty)
        ? chart.artwork
        : songs
              .map((song) => song.artwork)
              .whereType<String>()
              .where((value) => value.isNotEmpty)
              .firstOrNull;
    final start = compact ? 0 : (app.chartPage - 1) * app.chartPageSize;
    final visibleCount = compact
        ? math.min(songs.length, app.chartPage * app.chartPageSize)
        : app.chartPageSize;
    final shown = songs.skip(start).take(visibleCount).toList();
    final hasMoreCharts = compact && shown.length < songs.length;
    void loadMoreCharts() {
      if (!hasMoreCharts || app.charts.busy) return;
      app.chartPage = (shown.length / app.chartPageSize).ceil() + 1;
      app.changed();
    }

    final id = compact
        ? 'charts:${app.chartProvider}:${app.chartKind}:${chart?.period?.id ?? app.chartPeriod}'
        : 'charts:${app.chartProvider}:${app.chartKind}:${chart?.period?.id ?? app.chartPeriod}:${app.chartPage}:${app.chartPageSize}';
    final view = app.browseView(id);
    return BrowseList(
      key: ValueKey(id),
      view: view,
      refreshKey: const ValueKey('charts-refresh'),
      onRefresh: compact ? () => app.loadCharts(force: true) : null,
      onLoadMore: compact ? loadMoreCharts : null,
      canLoadMore: hasMoreCharts,
      loadingMore: app.charts.busy,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BrowseTabs(
            key: const ValueKey('charts-platform-tabs'),
            icons: chartPlatformIcons,
            labels: platformLabels,
            selected: platformLabels.containsKey(app.chartProvider)
                ? app.chartProvider
                : platformOrder.first,
            onSelected: (value) => _switchProvider(value, animatePage: false),
          ),
          SizedBox(height: compact ? 14 : 20),
          LayoutBuilder(
            builder: (context, box) {
              final selector = _chartSelector(
                context,
                provider: app.chartProvider,
                kind: app.chartKind,
                chart: chart,
              );
              final titleGroup = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (headerArtwork != null && headerArtwork.isNotEmpty) ...[
                    Artwork(
                      headerArtwork,
                      size: 64,
                      radius: 10,
                      label: '${chart?.title ?? '音乐榜单'}封面',
                    ),
                    const SizedBox(width: 14),
                  ],
                  Flexible(
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 10,
                      runSpacing: 4,
                      children: [
                        Text(
                          chart?.title ?? '音乐榜单',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(
                          '${songs.length} 首',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              );
              final controls = Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.end,
                children: [
                  ?selector,
                  IconButton(
                    key: const ValueKey('charts-manage-button'),
                    tooltip: '管理榜单与排序',
                    style: desktopIconStyle(size: 36),
                    onPressed: () =>
                        openDiscoverySettingsPage(context, app, tab: 'charts'),
                    icon: const Icon(
                      PhosphorIconsRegular.slidersHorizontal,
                      size: 18,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('refresh-chart'),
                    tooltip: '刷新榜单',
                    style: desktopIconStyle(size: 36),
                    onPressed: app.charts.busy
                        ? null
                        : () => app.loadCharts(force: true),
                    icon: const Icon(
                      PhosphorIconsRegular.arrowClockwise,
                      size: 18,
                    ),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('play-chart-all'),
                    style: desktopButtonStyle(context, filled: true),
                    onPressed: songs.isEmpty
                        ? null
                        : () => actions.playItems(
                            songs.map(PlaybackItem.chart).toList(),
                          ),
                    icon: const Icon(PhosphorIconsFill.play, size: 14),
                    label: const Text('播放全部'),
                  ),
                ],
              );
              if (box.maxWidth < 680) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [titleGroup, const SizedBox(height: 12), controls],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: titleGroup),
                  const SizedBox(width: 12),
                  controls,
                ],
              );
            },
          ),
          if (chart != null)
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 12),
              child: Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${chart.period == null ? '' : '第 ${chart.period!.number} 期 · '}${chart.updatedAt == null ? '' : '来源更新 ${browseDate(chart.updatedAt)} · '}获取于 ${browseDateTime(chart.fetchedAt, seconds: true)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  TextButton(
                    style: desktopButtonStyle(context),
                    onPressed: () => launchUrl(Uri.parse(chart.sourceUrl)),
                    child: const Text('查看原榜'),
                  ),
                ],
              ),
            ),
          ResourceNotice(
            busy: app.charts.busy,
            message:
                app.chartCacheIssue ??
                (chart?.partial == true ? '当前显示部分榜单，刷新可重试完整榜单。' : null),
            error: app.charts.error == null
                ? null
                : '${app.charts.error}${songs.isEmpty ? '' : ' · 已保留上次读取的榜单。'}',
            retry: () => app.loadCharts(force: true),
            cancel: () {
              app.charts.cancel();
              app.changed();
            },
          ),
          if (app.playback.skippedItems.isNotEmpty)
            Text(
              '单曲不可用：${app.playback.skippedItems.map((item) => item.title).take(5).join('、')}，队列已保留这些歌曲。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
      count: shown.length,
      row: (index) {
        final song = shown[index];
        final rowKey = '${song.id}:${start + index}';
        return ChartSongRow(
          key: ValueKey('chart-song-$rowKey'),
          app: app,
          actions: actions,
          song: song,
          index: (song.rank ?? start + index + 1) - 1,
          autofocus: view.focusedRow == rowKey,
          onFocused: () => view.focusedRow = rowKey,
        );
      },
      footer: chart == null || songs.isEmpty
          ? null
          : PagePagination(
              collectionStyle: true,
              page: app.chartPage,
              pageSize: app.chartPageSize,
              onPageSize: (size) {
                app.chartPageSize = size;
                app.chartPage = 1;
                app.changed();
              },
              total: songs.length,
              hasMore: compact ? hasMoreCharts : null,
              busy: app.charts.busy,
              onLoadMore: compact ? loadMoreCharts : null,
              onPage: (page) {
                app.chartPage = page;
                app.changed();
              },
            ),
    );
  }

  Widget _select(
    BuildContext context,
    String label,
    String value,
    Map<String, String> values,
    ValueChanged<String> onSelected, {
    bool showMobilePrefix = true,
    bool period = false,
  }) {
    final compact = isCompactScreen(context);
    if (compact) {
      return MobilePickerButton<String>(
        key: ValueKey('$label:$value'),
        title: label,
        prefix: showMobilePrefix ? (period ? '期次' : '榜单') : null,
        value: value,
        options: [
          for (final entry in values.entries)
            (value: entry.key, label: entry.value, subtitle: null),
        ],
        onSelected: onSelected,
      );
    }
    final maxDropdown = period ? 264.0 : 140.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          period ? '期次' : '榜单',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.max(120.0, maxDropdown),
            minHeight: compact ? 44 : 40,
          ),
          child: DesktopDropdownFormField<String>(
            isExpanded: true,
            key: ValueKey('$label:$value'),
            initialValue: value,
            decoration: InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: compact ? 10 : 8,
              ),
            ),
            items: values.entries
                .map(
                  (entry) => DropdownMenuItem(
                    value: entry.key,
                    child: Text(
                      entry.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: (value) {
              if (value != null) onSelected(value);
            },
          ),
        ),
      ],
    );
  }
}

class ChartSongRow extends StatelessWidget {
  const ChartSongRow({
    super.key,
    required this.app,
    required this.actions,
    required this.song,
    this.index,
    this.appearances = const [],
    this.autofocus = false,
    this.onFocused,
  });

  final AppState app;
  final MusicActions actions;
  final CatalogueSong song;
  final int? index;
  final List<ChartAppearance> appearances;
  final bool autofocus;
  final VoidCallback? onFocused;

  @override
  Widget build(BuildContext context) {
    final saved = app.library.findCatalogueSong(song);
    final favorite = saved != null && app.library.isFavorite(saved.id);
    final playingSong = app.playback.committed?.item.catalogue;
    final selected =
        playingSong?.provider == song.provider && playingSong?.id == song.id;
    final artist = song.artists.isEmpty ? '歌手未知' : song.artists.join(' / ');
    final label = appearances
        .map((entry) => '${entry.title} #${entry.rank}')
        .join(' · ');
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: TrackRow(
        title: song.title,
        subtitle: appearances.isEmpty
            ? artist
            : '${appearances.first.title} #${appearances.first.rank} · $artist',
        artwork: song.artwork,
        index: index,
        libraryResult: true,
        chartResult: true,
        favorite: favorite,
        selected: selected,
        playing: selected && app.playback.playing,
        menuTitle: song.title,
        menuSubtitle: label.isEmpty ? '榜单歌曲 · 播放时自动匹配来源' : label,
        onPlay: () => actions.playChart(song),
        onFavorite: () => actions.perform(() => app.favoriteCatalogue(song)),
        trailing: isCompactScreen(context)
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '搜索其他版本 · ${song.title}',
                    style: desktopIconStyle(),
                    icon: const Icon(
                      PhosphorIconsRegular.magnifyingGlass,
                      size: 18,
                    ),
                    onPressed: () => actions.chooseChartSource(song),
                  ),
                  IconButton(
                    tooltip: '直接播放 ${song.title}',
                    style: desktopIconStyle(),
                    onPressed: () => actions.playChart(song),
                    icon: const Icon(PhosphorIconsFill.play, size: 14),
                  ),
                ],
              ),
        actions: [
          const RowAction('play', '立即播放', PhosphorIconsRegular.play),
          const RowAction('next', '下一首播放', PhosphorIconsRegular.queue),
          const RowAction('queue', '加入队尾', PhosphorIconsRegular.listPlus),
          const RowAction.divider(),
          RowAction(
            'favorite',
            favorite ? '取消收藏' : '收藏',
            PhosphorIconsRegular.heart,
          ),
          const RowAction('playlist', '加入歌单', PhosphorIconsRegular.playlist),
          const RowAction(
            'source',
            '搜索其他版本…',
            PhosphorIconsRegular.magnifyingGlass,
          ),
        ],
        onAction: (id) => actions.perform(() async {
          switch (id) {
            case 'play':
              await actions.playChart(song);
            case 'next' || 'queue':
              await actions.addItems([
                PlaybackItem.chart(song),
              ], next: id == 'next');
            case 'favorite':
              app.favoriteCatalogue(song);
            case 'playlist':
              await actions.addChartsToPlaylist([song]);
            case 'source':
              await actions.chooseChartSource(song);
          }
        }),
        autofocus: autofocus,
        onFocused: onFocused,
      ),
    );
  }
}

class CreatorBrowsePage extends StatelessWidget {
  const CreatorBrowsePage({
    super.key,
    required this.app,
    required this.actions,
  });
  final AppState app;
  final MusicActions actions;
  @override
  Widget build(BuildContext context) {
    final author = app.creator;
    if (author == null) return const EmptyMessage('请选择一位 UP 主');
    final navigationView = app.browseView('creator:${author.key}');
    final videos = app.creatorVideos.data;
    final collections =
        app.creatorCollections.data ?? const <VideoCollection>[];
    final collectionTab = navigationView.tab == 'collections';
    final page = collectionTab ? app.creatorCollectionsPage : videos?.page ?? 1;
    final compact = isCompactScreen(context);
    final viewId = compact
        ? 'creator:${author.id}:${navigationView.tab}'
        : 'creator:${author.id}:${navigationView.tab}:$page';
    final view = app.browseView(viewId);
    final shown = collectionTab
        ? collections.length
        : videos?.items.length ?? 0;
    final creatorCanLoadMore = collectionTab
        ? app.creatorCollectionsMore
        : videos?.hasMore == true;
    final creatorLoadingMore = collectionTab
        ? app.creatorCollections.busy
        : app.creatorVideos.busy;
    void loadMoreCreator() {
      if (collectionTab) {
        app.loadCollections(
          author,
          pageNumber: app.creatorCollectionsPage + 1,
          append: true,
        );
      } else if (videos != null) {
        app.loadCreator(author, pageNumber: videos.page + 1, append: true);
      }
    }

    return BrowseList(
      key: ValueKey(viewId),
      view: view,
      refreshKey: const ValueKey('creator-refresh'),
      onRefresh: compact
          ? () => collectionTab
                ? app.loadCollections(author, pageNumber: 1)
                : app.loadCreator(author, pageNumber: 1)
          : null,
      onLoadMore: compact ? loadMoreCreator : null,
      canLoadMore: compact && creatorCanLoadMore,
      loadingMore: creatorLoadingMore,
      gridMinWidth: collectionTab ? (compact ? 156 : 180) : null,
      gridHeight: (width, scale) =>
          (width - 24) * 10 / 16 + 104 * math.max(1, scale),
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!compact) ...[
            Text('作者内容', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 28),
            TextButton.icon(
              key: const ValueKey('browse-back'),
              onPressed: app.back,
              icon: const Icon(PhosphorIconsRegular.arrowLeft, size: 16),
              label: const Text('返回'),
            ),
          ],
          browseAuthorHeading(context, app, actions, author),
          if (compact && collectionTab)
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: BrowseTabs(
                      labels: const {'collections': '合集', 'videos': '全部投稿'},
                      selected: navigationView.tab,
                      onSelected: (value) {
                        navigationView.tab = value;
                        app.changed();
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.outlined(
                  tooltip: '刷新合集',
                  style: mobileCircleIconStyle(context),
                  onPressed: () => app.loadCollections(
                    author,
                    pageNumber: app.creatorCollectionsPage,
                  ),
                  icon: const Icon(
                    PhosphorIconsRegular.arrowClockwise,
                    size: 18,
                  ),
                ),
              ],
            )
          else
            BrowseTabs(
              labels: const {'collections': '合集', 'videos': '全部投稿'},
              selected: navigationView.tab,
              onSelected: (value) {
                navigationView.tab = value;
                app.changed();
              },
            ),
          if (compact && !collectionTab) ...[
            const SizedBox(height: 14),
            MobileActionBar(
              primary: FilledButton.icon(
                key: const ValueKey('creator-play-page'),
                style: mobilePillButtonStyle(context, filled: true),
                onPressed: videos?.items.isNotEmpty == true
                    ? () => actions.playItems(
                        videos!.items.map(PlaybackItem.source).toList(),
                      )
                    : null,
                icon: const Icon(PhosphorIconsFill.play, size: 15),
                label: const Text(
                  '播放本页',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              secondary: [
                OutlinedButton.icon(
                  style: mobilePillButtonStyle(
                    context,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  onPressed: videos?.items.isNotEmpty == true
                      ? () => actions.addSourcesToPlaylist(videos!.items)
                      : null,
                  icon: const Icon(PhosphorIconsRegular.playlist, size: 17),
                  label: const Text(
                    '加入歌单',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton.outlined(
                  tooltip: '刷新投稿',
                  style: mobileCircleIconStyle(context),
                  onPressed: () =>
                      app.loadCreator(author, pageNumber: videos?.page ?? 1),
                  icon: const Icon(
                    PhosphorIconsRegular.arrowClockwise,
                    size: 18,
                  ),
                ),
              ],
            ),
          ] else if (!compact) ...[
            const SizedBox(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!collectionTab) ...[
                  FilledButton.icon(
                    key: const ValueKey('creator-play-page'),
                    style: desktopButtonStyle(context, filled: true),
                    onPressed: videos?.items.isNotEmpty == true
                        ? () => actions.playItems(
                            videos!.items.map(PlaybackItem.source).toList(),
                          )
                        : null,
                    icon: const Icon(PhosphorIconsFill.play, size: 14),
                    label: const Text('播放本页'),
                  ),
                  DialogTriggerButton(
                    style: desktopOutlineStyle(context),
                    onPressed: videos?.items.isNotEmpty == true
                        ? () => actions.addSourcesToPlaylist(videos!.items)
                        : null,
                    child: const Text('本页加入歌单'),
                  ),
                ],
                IconButton(
                  tooltip: collectionTab ? '刷新合集' : '刷新投稿',
                  onPressed: () => collectionTab
                      ? app.loadCollections(
                          author,
                          pageNumber: app.creatorCollectionsPage,
                        )
                      : app.loadCreator(author, pageNumber: videos?.page ?? 1),
                  icon: const Icon(
                    PhosphorIconsRegular.arrowClockwise,
                    size: 18,
                  ),
                ),
              ],
            ),
          ],
          ResourceNotice(
            busy: collectionTab
                ? app.creatorCollections.busy
                : app.creatorVideos.busy,
            error: collectionTab
                ? app.creatorCollections.error
                : app.creatorVideos.error,
            retry: () => collectionTab
                ? app.loadCollections(
                    author,
                    pageNumber: app.creatorCollectionsPage,
                  )
                : app.loadCreator(author, pageNumber: videos?.page ?? 1),
            cancel: () {
              (collectionTab ? app.creatorCollections : app.creatorVideos)
                  .cancel();
              app.changed();
            },
          ),
          if (!collectionTab) browseSourceHeader(context),
          if (collectionTab) const SizedBox(height: 12),
        ],
      ),
      count: shown,
      row: (index) {
        if (!collectionTab) {
          return browseSourceRow(
            app,
            actions,
            videos!.items[index],
            compact ? index : (videos.page - 1) * videos.pageSize + index,
            view,
          );
        }
        final collection = collections[index];
        void open() {
          view.focusedRow = collection.id;
          app.openCollection(collection);
        }

        return _BrowseCardTarget(
          key: ValueKey('creator-collection-${collection.id}'),
          onFocused: () => view.focusedRow = collection.id,
          onOpen: open,
          autofocus: view.focusedRow == collection.id,
          child: TextButton(
            onPressed: open,
            style: TextButton.styleFrom(
              alignment: Alignment.topLeft,
              padding: const EdgeInsets.all(12),
              foregroundColor: Theme.of(context).colorScheme.onSurface,
              backgroundColor: Theme.of(context).colorScheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) => AspectRatio(
                    aspectRatio: 16 / 10,
                    child: Artwork(
                      collection.artwork,
                      size: constraints.hasBoundedWidth
                          ? constraints.maxWidth
                          : 180,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  collection.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyLarge
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  '${collection.count} 个视频',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        );
      },
      footer: collectionTab
          ? PagePagination(
              collectionStyle: true,
              page: app.creatorCollectionsPage,
              pageSize: 20,
              total: app.creatorCollectionsTotal,
              hasMore: app.creatorCollectionsMore,
              busy: app.creatorCollections.busy,
              onLoadMore: compact
                  ? () => app.loadCollections(
                      author,
                      pageNumber: app.creatorCollectionsPage + 1,
                      append: true,
                    )
                  : null,
              onPage: (page) {
                app.loadCollections(author, pageNumber: page);
              },
            )
          : videos == null
          ? null
          : PagePagination(
              collectionStyle: true,
              page: videos.page,
              total: videos.total,
              hasMore: videos.hasMore,
              busy: app.creatorVideos.busy,
              onLoadMore: compact
                  ? () => app.loadCreator(
                      author,
                      pageNumber: videos.page + 1,
                      append: true,
                    )
                  : null,
              onPage: (page) {
                app.loadCreator(author, pageNumber: page);
              },
            ),
    );
  }
}

class CollectionBrowsePage extends StatelessWidget {
  const CollectionBrowsePage({
    super.key,
    required this.app,
    required this.actions,
  });
  final AppState app;
  final MusicActions actions;
  @override
  Widget build(BuildContext context) {
    final collection = app.collection;
    if (collection == null) return const EmptyMessage('请选择一个合集');
    final data = app.collectionVideos.data;
    final compact = isCompactScreen(context);
    final collectionViewId = compact
        ? 'collection:${collection.key}'
        : 'collection:${collection.key}:${data?.page}';
    final view = app.browseView(collectionViewId);
    return BrowseList(
      key: ValueKey(collectionViewId),
      view: view,
      refreshKey: const ValueKey('collection-refresh'),
      onRefresh: compact
          ? () => app.openCollection(collection, pageNumber: 1)
          : null,
      onLoadMore: compact && data != null
          ? () => app.openCollection(
              collection,
              pageNumber: data.page + 1,
              append: true,
            )
          : null,
      canLoadMore: compact && data?.hasMore == true,
      loadingMore: app.collectionVideos.busy,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!compact) ...[
            Text('作者内容', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 28),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton.icon(
                  key: const ValueKey('browse-back'),
                  onPressed: app.back,
                  icon: const Icon(PhosphorIconsRegular.arrowLeft, size: 16),
                  label: const Text('返回作者'),
                ),
                OutlinedButton.icon(
                  style: desktopOutlineStyle(context),
                  onPressed: app.collectionVideos.busy
                      ? null
                      : () => app.openCollection(
                          collection,
                          pageNumber: data?.page ?? 1,
                        ),
                  icon: const Icon(
                    PhosphorIconsRegular.arrowClockwise,
                    size: 16,
                  ),
                  label: const Text('刷新'),
                ),
              ],
            ),
          ],
          browseAuthorHeading(
            context,
            app,
            actions,
            app.creator ??
                app.resolveCreator(
                  Creator(collection.creatorId, 'UP ${collection.creatorId}'),
                ),
          ),
          const SizedBox(height: 8),
          if (compact) ...[
            Text(
              collection.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${data?.items.length ?? 0} 首',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                _inlineExternalLink(
                  context,
                  '查看原合集',
                  () => launchUrl(
                    Uri.parse(
                      'https://space.bilibili.com/${collection.creatorId}/channel/${collection.kind == 'series' ? 'seriesdetail' : 'collectiondetail'}?sid=${collection.id}',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            MobileActionBar(
              primary: FilledButton.icon(
                style: mobilePillButtonStyle(context, filled: true),
                onPressed: data?.items.isNotEmpty == true
                    ? () => actions.playItems(
                        data!.items.map(PlaybackItem.source).toList(),
                      )
                    : null,
                icon: const Icon(PhosphorIconsFill.play, size: 15),
                label: const Text(
                  '播放本页',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              secondary: [
                OutlinedButton.icon(
                  key: const ValueKey('collection-import'),
                  style: mobilePillButtonStyle(
                    context,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  onPressed: () => showPublicListDialog(
                    context,
                    app,
                    reference: PublicListRef(
                      collection.kind,
                      collection.id,
                      collection.creatorId,
                    ),
                    title: collection.title,
                  ),
                  icon: const Icon(PhosphorIconsRegular.playlist, size: 17),
                  label: const Text(
                    '预览并加入',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton.outlined(
                  tooltip: '刷新合集',
                  style: mobileCircleIconStyle(context),
                  onPressed: app.collectionVideos.busy
                      ? null
                      : () => app.openCollection(
                          collection,
                          pageNumber: data?.page ?? 1,
                        ),
                  icon: const Icon(
                    PhosphorIconsRegular.arrowClockwise,
                    size: 18,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ] else
            browseContentHeading(
              context,
              collection.title,
              data?.items.length ?? 0,
              [
                FilledButton.icon(
                  style: desktopButtonStyle(context, filled: true),
                  onPressed: data?.items.isNotEmpty == true
                      ? () => actions.playItems(
                          data!.items.map(PlaybackItem.source).toList(),
                        )
                      : null,
                  icon: const Icon(PhosphorIconsFill.play, size: 14),
                  label: const Text('播放本页'),
                ),
                OutlinedButton(
                  key: const ValueKey('collection-import'),
                  style: desktopOutlineStyle(context),
                  onPressed: () => showPublicListDialog(
                    context,
                    app,
                    reference: PublicListRef(
                      collection.kind,
                      collection.id,
                      collection.creatorId,
                    ),
                    title: collection.title,
                  ),
                  child: const Text('预览整个合集并加入'),
                ),
                TextButton(
                  style: desktopButtonStyle(context),
                  onPressed: () => launchUrl(
                    Uri.parse(
                      'https://space.bilibili.com/${collection.creatorId}/channel/${collection.kind == 'series' ? 'seriesdetail' : 'collectiondetail'}?sid=${collection.id}',
                    ),
                  ),
                  child: const Text('查看原合集'),
                ),
              ],
            ),
          ResourceNotice(
            busy: app.collectionVideos.busy,
            error: app.collectionVideos.error,
            retry: () =>
                app.openCollection(collection, pageNumber: data?.page ?? 1),
            cancel: () {
              app.collectionVideos.cancel();
              app.changed();
            },
          ),
          browseSourceHeader(context),
        ],
      ),
      count: data?.items.length ?? 0,
      row: (index) => browseSourceRow(
        app,
        actions,
        data!.items[index],
        compact ? index : (data.page - 1) * data.pageSize + index,
        view,
        showDate: false,
      ),
      footer: data == null
          ? null
          : PagePagination(
              collectionStyle: true,
              page: data.page,
              total: data.total,
              hasMore: data.hasMore,
              busy: app.collectionVideos.busy,
              onLoadMore: compact
                  ? () => app.openCollection(
                      collection,
                      pageNumber: data.page + 1,
                      append: true,
                    )
                  : null,
              onPage: (page) =>
                  app.openCollection(collection, pageNumber: page),
            ),
    );
  }
}

class FollowsBrowsePage extends StatelessWidget {
  const FollowsBrowsePage({
    super.key,
    required this.app,
    required this.actions,
    this.tabOverride,
  });
  final AppState app;
  final MusicActions actions;
  final String? tabOverride;
  @override
  Widget build(BuildContext context) {
    final navigationView = app.browseView('follows');
    final authors = app.follows;
    final tab = tabOverride ?? navigationView.tab;
    final updates = tab == 'updates';
    final videos = app.followUpdates.data ?? const <MediaEntry>[];
    final compact = isCompactScreen(context);
    final size = navigationView.pageSize;
    final pages = math.max(1, (videos.length / size).ceil());
    final page = navigationView.page.clamp(1, pages);
    final viewId = compact ? 'follows:$tab:$size' : 'follows:$tab:$page:$size';
    final view = app.browseView(viewId);
    final start = compact ? 0 : (page - 1) * size;
    final visibleCount = compact ? math.min(videos.length, page * size) : size;
    final shown = videos.skip(start).take(visibleCount).toList();
    final hasMoreUpdates = compact && updates && shown.length < videos.length;
    void loadMoreUpdates() {
      if (!hasMoreUpdates || app.followUpdates.busy) return;
      navigationView.page = page + 1;
      app.changed();
    }

    final embedded = tabOverride != null;
    return BrowseList(
      key: ValueKey(viewId),
      view: view,
      includeTopInset: !embedded,
      topInset: embedded ? 6 : null,
      refreshKey: const ValueKey('follows-refresh'),
      onRefresh: compact && updates ? app.loadFollowUpdates : null,
      onLoadMore: compact && updates ? loadMoreUpdates : null,
      canLoadMore: hasMoreUpdates,
      loadingMore: app.followUpdates.busy,
      gridMinWidth: updates ? null : 260,
      gridHeight: (width, scale) =>
          (compact ? 94 : 104) * math.max(1, scale) + (compact ? 12 : 0),
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (compact) ...[
            if (!embedded)
              BrowseTabs(
                labels: const {'videos': '关注的 UP', 'updates': '最近更新'},
                selected: tab,
                onSelected: app.selectFollowTab,
              ),
            if (!embedded) const SizedBox(height: 14),
            if (updates) ...[
              MobileActionBar(
                primary: FilledButton.icon(
                  key: const ValueKey('follow-play-page'),
                  style: mobilePillButtonStyle(context, filled: true),
                  onPressed: shown.isEmpty
                      ? null
                      : () => actions.playItems(
                          shown.map(PlaybackItem.source).toList(),
                        ),
                  icon: const Icon(PhosphorIconsFill.play, size: 15),
                  label: const Text(
                    '播放本页',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                secondary: [
                  OutlinedButton.icon(
                    style: mobilePillButtonStyle(
                      context,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    onPressed: shown.isEmpty
                        ? null
                        : () => actions.addSourcesToPlaylist(shown),
                    icon: const Icon(PhosphorIconsRegular.playlist, size: 17),
                    label: const Text(
                      '加入歌单',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton.outlined(
                    tooltip: '刷新更新',
                    style: mobileCircleIconStyle(context),
                    onPressed: app.followUpdates.busy
                        ? null
                        : app.loadFollowUpdates,
                    icon: const Icon(
                      PhosphorIconsRegular.arrowClockwise,
                      size: 18,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${authors.length} 位已关注作者 · 点击作者查看合集',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    key: const ValueKey('add-follow'),
                    style: mobilePillButtonStyle(
                      context,
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: () {
                      app.userSearch = true;
                      actions.searchMusic();
                    },
                    icon: const Icon(PhosphorIconsRegular.plus, size: 15),
                    label: const Text('添加关注'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
          ] else ...[
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                BrowseTabs(
                  labels: const {'videos': '关注的 UP', 'updates': '最近更新'},
                  selected: navigationView.tab,
                  onSelected: app.selectFollowTab,
                ),
                if (updates) ...[
                  FilledButton.icon(
                    key: const ValueKey('follow-play-page'),
                    style: desktopButtonStyle(context, filled: true),
                    onPressed: shown.isEmpty
                        ? null
                        : () => actions.playItems(
                            shown.map(PlaybackItem.source).toList(),
                          ),
                    icon: const Icon(PhosphorIconsFill.play, size: 14),
                    label: const Text('播放本页'),
                  ),
                  DialogTriggerButton(
                    style: desktopOutlineStyle(context),
                    onPressed: shown.isEmpty
                        ? null
                        : () => actions.addSourcesToPlaylist(shown),
                    child: const Text('本页加入歌单'),
                  ),
                  IconButton(
                    tooltip: '刷新更新',
                    onPressed: app.followUpdates.busy
                        ? null
                        : app.loadFollowUpdates,
                    icon: const Icon(
                      PhosphorIconsRegular.arrowClockwise,
                      size: 18,
                    ),
                  ),
                ],
                OutlinedButton.icon(
                  key: const ValueKey('add-follow'),
                  style: desktopButtonStyle(context),
                  onPressed: () {
                    app.userSearch = true;
                    actions.searchMusic();
                  },
                  icon: const Icon(PhosphorIconsRegular.plus, size: 16),
                  label: const Text('添加关注'),
                ),
              ],
            ),
            const SizedBox(height: 20),
          ],
          if (updates) ...[
            ResourceNotice(
              busy: app.followUpdates.busy,
              error: app.followUpdates.error,
              message: app.followUpdateIssue,
              retry: app.loadFollowUpdates,
              cancel: () {
                app.followUpdates.cancel();
                app.changed();
              },
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                '已关注作者的近期投稿 · 按发布时间倒序 · 本批共 ${videos.length} 条',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            if (videos.isNotEmpty) browseSourceHeader(context),
          ],
          if (!updates && !compact)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                '${authors.length} 位已关注作者 · 点击作者查看合集',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
      count: updates ? shown.length : authors.length,
      row: (index) {
        if (updates) {
          return browseSourceRow(
            app,
            actions,
            shown[index],
            start + index,
            view,
          );
        }
        final author = authors[index];
        final supported = app.sourceEnabled(author.provider);
        void open() {
          view.focusedRow = author.id;
          app.navigate(AppPage.creator, author: author);
        }

        return _BrowseCardTarget(
          key: ValueKey('follow-author-${author.id}'),
          onFocused: () => view.focusedRow = author.id,
          onOpen: supported ? open : null,
          autofocus: view.focusedRow == author.id,
          child: Container(
            padding: EdgeInsets.all(compact ? 14 : 20),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextButton(
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      alignment: Alignment.centerLeft,
                    ),
                    onPressed: supported ? open : null,
                    child: Row(
                      children: [
                        ClipOval(
                          child: Artwork(
                            author.avatar,
                            size: compact ? 48 : 56,
                            label: '作者头像',
                            placeholder: PhosphorIconsRegular.userCircle,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                author.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyLarge
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                supported ? 'B站 · 查看合集' : '当前不支持的来源 · 可取消关注',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: '取消关注 ${author.name}',
                  style: desktopIconStyle(),
                  onPressed: () =>
                      actions.perform(() => app.setFollow(author, false)),
                  icon: const Icon(PhosphorIconsRegular.check, size: 18),
                ),
              ],
            ),
          ),
        );
      },
      empty: !updates || authors.isEmpty
          ? const EmptyMessage('关注喜欢的音乐作者', detail: '搜索 UP 主并关注，就能在这里找到他们的投稿。')
          : app.followUpdates.busy || app.followUpdates.error != null
          ? const SizedBox.shrink()
          : const EmptyMessage('暂时没有可展示的更新。'),
      footer: !updates || videos.isEmpty
          ? null
          : PagePagination(
              collectionStyle: true,
              page: page,
              total: videos.length,
              pageSize: size,
              hasMore: compact ? hasMoreUpdates : null,
              onPageSize: (size) {
                navigationView.pageSize = size;
                navigationView.page = 1;
                app.changed();
              },
              busy: app.followUpdates.busy,
              onLoadMore: compact ? loadMoreUpdates : null,
              onPage: (page) {
                navigationView.page = page;
                app.changed();
              },
            ),
    );
  }
}

class FollowsHostPage extends StatelessWidget {
  const FollowsHostPage({super.key, required this.app, required this.actions});
  final AppState app;
  final MusicActions actions;

  @override
  Widget build(BuildContext context) {
    if (!isCompactScreen(context)) {
      return FollowsBrowsePage(app: app, actions: actions);
    }
    final selected = app.browseView('follows').tab == 'updates'
        ? 'updates'
        : 'videos';
    return MobileSegmentedPageView<String>(
      tabs: const ['videos', 'updates'],
      labels: const {'videos': '关注的 UP', 'updates': '最近更新'},
      icons: const {
        'videos': PhosphorIconsRegular.userCircle,
        'updates': PhosphorIconsRegular.clockClockwise,
      },
      selected: selected,
      itemKey: (id) => ValueKey('browse-tab-$id'),
      pageViewKey: const ValueKey('follows-mobile-pages'),
      onSelected: app.selectFollowTab,
      children: [
        FollowsBrowsePage(
          key: const ValueKey('follows-page-videos'),
          app: app,
          actions: actions,
          tabOverride: 'videos',
        ),
        FollowsBrowsePage(
          key: const ValueKey('follows-page-updates'),
          app: app,
          actions: actions,
          tabOverride: 'updates',
        ),
      ],
    );
  }
}
