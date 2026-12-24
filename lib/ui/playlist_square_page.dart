import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../data/discovery_config.dart';
import '../data/playlist_discovery.dart';
import '../playback/models.dart';
import 'actions.dart';
import 'browse_pages.dart';
import 'dialogs.dart';
import 'discovery_settings.dart';
import 'external_playlist_dialog.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

class PlaylistSquareBrowsePage extends StatefulWidget {
  const PlaylistSquareBrowsePage({
    super.key,
    required this.app,
    required this.actions,
    this.embedded = false,
  });
  final AppState app;
  final MusicActions actions;
  final bool embedded;

  @override
  State<PlaylistSquareBrowsePage> createState() =>
      _PlaylistSquareBrowsePageState();
}

class _PlaylistSquareBrowsePageState extends State<PlaylistSquareBrowsePage> {
  late final _search = TextEditingController(
    text: widget.app.playlistSquareQuery,
  );
  final _scroll = ScrollController();

  AppState get app => widget.app;
  MusicActions get actions => widget.actions;

  Map<String, String> get _platformLabels =>
      app.discoveryConfig.visiblePlaylistProviderLabels;

  Map<String, String> _modeLabels(String provider) =>
      app.discoveryConfig.visiblePlaylistModeLabelsFor(provider);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    if (!app.playlistSquare.busy && app.playlistSquare.data == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final config = app.discoveryConfig;
        final visibleProviders = config.visiblePlaylistProviderIds;
        if (visibleProviders.isEmpty ||
            !visibleProviders.contains(app.playlistSquareProvider)) {
          return;
        }
        if (app.playlistSquareProvider != 'all') {
          unawaited(app.loadPlaylistCategories(app.playlistSquareProvider));
        }
        if (config
            .visiblePlaylistModesFor(app.playlistSquareProvider)
            .isNotEmpty) {
          unawaited(app.loadPlaylistSquare(onlyIfEmpty: true));
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant PlaylistSquareBrowsePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_search.text != app.playlistSquareQuery &&
        app.playlistSquareQuery.isEmpty) {
      _search.clear();
    }
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    _search.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final data = app.playlistSquare.data;
    if (data == null || !data.hasMore || app.playlistSquare.busy) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 320) {
      unawaited(app.loadPlaylistSquare(append: true));
    }
  }

  String _allCategoryId(String provider) =>
      provider == 'qq' ? '10000000' : '全部';

  bool _isAllCategory(String provider, String category) =>
      category.isEmpty || category == _allCategoryId(provider);

  List<CataloguePlaylistCategory> _quickCategories() {
    final provider = app.playlistSquareProvider;
    if (provider == 'all') return const [];
    final all = app.playlistCategories.data;
    if (all == null || all.isEmpty) {
      return provider == 'netease'
          ? const [
              CataloguePlaylistCategory(id: '全部', name: '全部', hot: true),
              CataloguePlaylistCategory(id: '华语', name: '华语', hot: true),
              CataloguePlaylistCategory(id: '流行', name: '流行', hot: true),
              CataloguePlaylistCategory(id: '欧美', name: '欧美', hot: true),
              CataloguePlaylistCategory(id: '日语', name: '日语', hot: true),
              CataloguePlaylistCategory(id: '轻音乐', name: '轻音乐', hot: true),
              CataloguePlaylistCategory(id: '民谣', name: '民谣', hot: true),
              CataloguePlaylistCategory(id: '电子', name: '电子', hot: true),
              CataloguePlaylistCategory(id: '夜晚', name: '夜晚', hot: true),
            ]
          : const [
              CataloguePlaylistCategory(id: '10000000', name: '全部', hot: true),
            ];
    }
    final hot = all.where((item) => item.hot).take(10).toList();
    final activeId = app.playlistSquareCategory;
    if (activeId.isNotEmpty && hot.every((item) => item.id != activeId)) {
      final active = all.where((item) => item.id == activeId).firstOrNull;
      if (active != null) hot.insert(1, active);
    }
    return hot;
  }

  Future<void> _showMobileSourceSheet() async {
    final currentProvider = app.playlistSquareProvider;
    final currentMode = app.playlistSquareMode;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final count = app.totalCachedPlaylistCount;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('筛选来源与模式', style: theme.textTheme.titleMedium),
                    ),
                    Text(
                      '本地已缓存 $count 张',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text('歌单来源', style: theme.textTheme.labelMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in _platformLabels.entries)
                      ChoiceChip(
                        key: ValueKey('playlist-sheet-provider-${entry.key}'),
                        label: Text(
                          entry.key == 'all' ? '全部平台' : entry.value,
                        ),
                        selected: currentProvider == entry.key,
                        onSelected: (_) {
                          Navigator.of(sheetContext).pop();
                          app.configurePlaylistSquare(provider: entry.key);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Text('浏览模式', style: theme.textTheme.labelMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in _modeLabels(currentProvider).entries)
                      ChoiceChip(
                        key: ValueKey('playlist-sheet-mode-${entry.key}'),
                        label: Text(entry.value),
                        selected: currentMode == entry.key,
                        onSelected: (_) {
                          Navigator.of(sheetContext).pop();
                          if (entry.key == 'random') {
                            unawaited(app.drawRandomPlaylists());
                          } else {
                            app.configurePlaylistSquare(
                              mode: entry.key,
                              category: entry.key == 'recommend' ? '' : null,
                            );
                          }
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: mobilePillButtonStyle(sheetContext),
                        onPressed: app.playlistHarvestBusy
                            ? null
                            : () {
                                Navigator.of(sheetContext).pop();
                                unawaited(
                                  app.harvestNextPlaylistSeed(manual: true),
                                );
                              },
                        icon: const Icon(
                          PhosphorIconsRegular.cloudArrowDown,
                          size: 16,
                        ),
                        label: const Text('补充一批歌单到缓存'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      key: const ValueKey('playlist-square-manage-button'),
                      style: mobilePillButtonStyle(sheetContext),
                      onPressed: () {
                        Navigator.of(sheetContext).pop();
                        openDiscoverySettingsPage(
                          context,
                          app,
                          tab: 'playlists',
                        );
                      },
                      icon: const Icon(
                        PhosphorIconsRegular.slidersHorizontal,
                        size: 16,
                      ),
                      label: const Text('管理排序'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showAllCategories() async {
    final enabledReal = app.discoveryConfig.enabledRealPlaylistProviders;
    final provider = app.playlistSquareProvider == 'all'
        ? (enabledReal.firstOrNull ?? 'netease')
        : app.playlistSquareProvider;
    if (app.playlistSquareProvider == 'all' &&
        _platformLabels.containsKey(provider)) {
      app.configurePlaylistSquare(provider: provider);
    }
    var categories = app.playlistCategories.data;
    if (categories == null || categories.isEmpty) {
      await app.loadPlaylistCategories(provider, force: true);
      categories = app.playlistCategories.data;
    }
    if (!mounted) return;
    final items = categories ?? const <CataloguePlaylistCategory>[];
    if (items.isEmpty) return;
    final grouped = <String, List<CataloguePlaylistCategory>>{};
    for (final item in items) {
      final key = item.group ?? '分类';
      grouped.putIfAbsent(key, () => []).add(item);
    }
    final active = app.playlistSquareCategory.isEmpty
        ? _allCategoryId(provider)
        : app.playlistSquareCategory;
    final picked = await showDialog<CataloguePlaylistCategory>(
      context: context,
      builder: (context) => MusicDialog(
        title: '${_platformLabels[provider] ?? ''} · 全部分类',
        width: 640,
        height: 540,
        body: ListView(
          children: [
            for (final entry in grouped.entries) ...[
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 8),
                child: Text(
                  entry.key,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final item in entry.value)
                    ChoiceChip(
                      label: Text(item.name),
                      selected: active == item.id,
                      onSelected: (_) => Navigator.of(context).pop(item),
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
        footer: TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final isAll = _isAllCategory(provider, picked.id);
    app.configurePlaylistSquare(
      category: isAll ? '' : picked.id,
      categoryName: isAll ? '' : picked.name,
      query: '',
    );
    _search.clear();
  }

  void _submitRemoteSearch() {
    final text = _search.text.trim();
    if (text.isEmpty) {
      _clearSearch();
      return;
    }
    app.configurePlaylistSquare(query: text, remoteSearch: true);
  }

  void _clearSearch() {
    _search.clear();
    if (app.playlistSquareQuery.isNotEmpty) {
      app.configurePlaylistSquare(query: '', remoteSearch: false);
    } else {
      setState(() {});
    }
  }

  Widget _buildMobileHeader(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors,
    String provider,
    String effectiveMode,
    Map<String, String> modeLabels,
    bool searching,
    int itemCount,
    int totalCached,
  ) {
    final providerText = provider == 'all'
        ? '全部平台'
        : (playlistProviderLabels[provider] ?? provider);
    final categoryText = app.playlistSquareCategoryName.isEmpty
        ? '分类'
        : app.playlistSquareCategoryName;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Row 1: Single clean search pill + shuffle draw + share link
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 40,
                child: TextField(
                  key: const ValueKey('playlist-square-search'),
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _submitRemoteSearch(),
                  onChanged: (value) {
                    app.searchPlaylistSquareLocal(value);
                    setState(() {});
                  },
                  style: theme.textTheme.bodyMedium,
                  decoration: InputDecoration(
                    hintText: '搜歌单（本地秒搜 / 回车联网）',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    prefixIcon: const Icon(
                      PhosphorIconsRegular.magnifyingGlass,
                      size: 16,
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    suffixIcon: (_search.text.isNotEmpty || searching)
                        ? IconButton(
                            tooltip: '清空搜索',
                            padding: EdgeInsets.zero,
                            onPressed: _clearSearch,
                            icon: const Icon(PhosphorIconsRegular.x, size: 15),
                          )
                        : null,
                    suffixIconConstraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                  ),
                ),
              ),
            ),
            if (modeLabels.containsKey('random')) ...[
              const SizedBox(width: 8),
              IconButton.outlined(
                key: const ValueKey('playlist-square-draw'),
                tooltip: '随机抽一批歌单',
                style: mobileCircleIconStyle(context, size: 40),
                onPressed: () {
                  _search.clear();
                  unawaited(app.drawRandomPlaylists());
                },
                icon: const Icon(PhosphorIconsRegular.shuffle, size: 18),
              ),
              const SizedBox(width: 6),
            ] else
              const SizedBox(width: 8),
            IconButton.outlined(
              key: const ValueKey('playlist-square-link-button'),
              tooltip: '粘贴分享链接',
              style: mobileCircleIconStyle(context, size: 40),
              onPressed: () =>
                  showExternalPlaylistLinkDialog(context, app, actions),
              icon: const Icon(PhosphorIconsRegular.link, size: 18),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // Row 2: ONE single horizontal compact filter strip — zero stacking!
        if (!searching)
          SizedBox(
            height: 36 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5),
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                ActionChip(
                  key: const ValueKey('playlist-mobile-source-picker'),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  avatar: Icon(
                    playlistProviderIcons[provider] ??
                        PhosphorIconsRegular.funnel,
                    size: 14,
                  ),
                  label: Text('$providerText ▾'),
                  onPressed: _showMobileSourceSheet,
                ),
                const SizedBox(width: 8),
                for (final entry in modeLabels.entries) ...[
                  ChoiceChip(
                    key: ValueKey('playlist-mode-${entry.key}'),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    label: Text(entry.value),
                    selected: effectiveMode == entry.key,
                    onSelected: (_) {
                      if (entry.key == 'random') {
                        unawaited(app.drawRandomPlaylists());
                      } else {
                        app.configurePlaylistSquare(
                          mode: entry.key,
                          category: entry.key == 'recommend' ? '' : null,
                        );
                      }
                    },
                  ),
                  const SizedBox(width: 8),
                ],
                ActionChip(
                  key: const ValueKey('playlist-all-categories'),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  avatar: const Icon(PhosphorIconsRegular.tag, size: 14),
                  label: Text('$categoryText ▾'),
                  onPressed: _showAllCategories,
                ),
              ],
            ),
          )
        else
          Row(
            children: [
              Expanded(
                child: Text(
                  app.playlistSquareRemoteSearch
                      ? '联网搜索“${app.playlistSquareQuery}” · $itemCount 个'
                      : '本地缓存命中 $itemCount 个',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ),
              if (!app.playlistSquareRemoteSearch)
                TextButton(
                  key: const ValueKey('playlist-square-remote-search'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: _submitRemoteSearch,
                  child: const Text('联网搜更多'),
                ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: _clearSearch,
                child: const Text('返回'),
              ),
            ],
          ),
        // Subtle 1-line pool/harvest info
        if (!searching && (totalCached > 0 || app.playlistHarvestNotice != null))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    app.playlistHarvestNotice ??
                        '本地已收录 $totalCached 张歌单 · 点击歌单即拉取曲目',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontSize: 11.5,
                    ),
                  ),
                ),
                if (effectiveMode == 'random')
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      minimumSize: const Size(0, 28),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: app.playlistHarvestBusy
                        ? null
                        : () => unawaited(
                            app.harvestNextPlaylistSeed(manual: true),
                          ),
                    child: Text(app.playlistHarvestBusy ? '补充中…' : '补一批'),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        ResourceNotice(
          busy: app.playlistSquare.busy && itemCount == 0,
          error: app.playlistSquare.error,
          retry: () => app.loadPlaylistSquare(clear: itemCount == 0),
          cancel: app.playlistSquare.busy ? app.playlistSquare.cancel : null,
        ),
      ],
    );
  }

  Widget _buildDesktopHeader(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors,
    String provider,
    String effectiveMode,
    Map<String, String> modeLabels,
    String activeCategory,
    List<CataloguePlaylistCategory> quickCategories,
    bool searching,
    int itemCount,
    int totalCached,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.embedded) ...[
          Row(
            children: [
              Text('歌单广场', style: theme.textTheme.headlineMedium),
              const SizedBox(width: 12),
              if (totalCached > 0)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Text(
                      '本地已收录 $totalCached 张',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              const Spacer(),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (modeLabels.containsKey('random'))
                    FilledButton.tonalIcon(
                      key: const ValueKey('playlist-square-draw'),
                      style: desktopButtonStyle(context),
                      onPressed: () {
                        _search.clear();
                        unawaited(app.drawRandomPlaylists());
                      },
                      icon: const Icon(PhosphorIconsRegular.shuffle, size: 16),
                      label: const Text('随机抽一批'),
                    ),
                  OutlinedButton.icon(
                    key: const ValueKey('playlist-square-harvest'),
                    style: desktopOutlineStyle(context),
                    onPressed: app.playlistHarvestBusy
                        ? null
                        : () => unawaited(
                            app.harvestNextPlaylistSeed(manual: true),
                          ),
                    icon: const Icon(
                      PhosphorIconsRegular.cloudArrowDown,
                      size: 16,
                    ),
                    label: Text(app.playlistHarvestBusy ? '正在补充…' : '补充歌单'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('playlist-square-link-button'),
                    style: desktopOutlineStyle(context),
                    onPressed: () =>
                        showExternalPlaylistLinkDialog(context, app, actions),
                    icon: const Icon(PhosphorIconsRegular.link, size: 16),
                    label: const Text('粘贴分享链接'),
                  ),
                  IconButton(
                    key: const ValueKey('playlist-square-manage-button'),
                    tooltip: '管理平台、推荐板块与排序',
                    style: desktopIconStyle(size: 36),
                    onPressed: () => openDiscoverySettingsPage(
                      context,
                      app,
                      tab: 'playlists',
                    ),
                    icon: const Icon(
                      PhosphorIconsRegular.slidersHorizontal,
                      size: 18,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 18),
        ],
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_platformLabels.isNotEmpty)
                  MusicSegmentedTabs<String>(
                    labels: _platformLabels,
                    icons: playlistProviderIcons,
                    selected: _platformLabels.containsKey(provider)
                        ? provider
                        : _platformLabels.keys.first,
                    itemKey: (id) => ValueKey('playlist-provider-$id'),
                    onSelected: (next) =>
                        app.configurePlaylistSquare(provider: next),
                  ),
                if (!searching && modeLabels.isNotEmpty)
                  MusicSegmentedTabs<String>(
                    labels: modeLabels,
                    selected: effectiveMode,
                    itemKey: (id) => ValueKey('playlist-mode-$id'),
                    onSelected: (next) {
                      if (next == 'random') {
                        unawaited(app.drawRandomPlaylists());
                      } else {
                        app.configurePlaylistSquare(
                          mode: next,
                          category: next == 'recommend' ? '' : null,
                        );
                      }
                    },
                  ),
              ],
            ),
            SizedBox(
              width: 260,
              height: 36,
              child: TextField(
                key: const ValueKey('playlist-square-search'),
                controller: _search,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _submitRemoteSearch(),
                onChanged: (value) {
                  app.searchPlaylistSquareLocal(value);
                  setState(() {});
                },
                style: theme.textTheme.bodyMedium,
                decoration: InputDecoration(
                  hintText: '本地秒搜，回车联网搜更多',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  prefixIcon: const Icon(
                    PhosphorIconsRegular.magnifyingGlass,
                    size: 16,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 34,
                    minHeight: 34,
                  ),
                  suffixIcon: (_search.text.isNotEmpty || searching)
                      ? IconButton(
                          tooltip: '清空搜索',
                          padding: EdgeInsets.zero,
                          onPressed: _clearSearch,
                          icon: const Icon(PhosphorIconsRegular.x, size: 15),
                        )
                      : null,
                  suffixIconConstraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (!searching &&
            provider != 'all' &&
            effectiveMode != 'bookmarked' &&
            quickCategories.isNotEmpty) ...[
          const SizedBox(height: 12),
          SizedBox(
            height: 34,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: quickCategories.length + 1,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                if (index == quickCategories.length) {
                  return ActionChip(
                    key: const ValueKey('playlist-all-categories'),
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(
                      PhosphorIconsRegular.squaresFour,
                      size: 14,
                    ),
                    label: const Text('全部分类'),
                    onPressed: _showAllCategories,
                  );
                }
                final category = quickCategories[index];
                final selected = activeCategory == category.id;
                return ChoiceChip(
                  key: ValueKey('playlist-cat-${category.id}'),
                  visualDensity: VisualDensity.compact,
                  label: Text(category.name),
                  selected: selected,
                  onSelected: (_) {
                    final isAll = _isAllCategory(provider, category.id);
                    app.configurePlaylistSquare(
                      category: isAll ? '' : category.id,
                      categoryName: isAll ? '' : category.name,
                    );
                  },
                );
              },
            ),
          ),
        ],
        if (searching) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  app.playlistSquareRemoteSearch
                      ? '联网搜索“${app.playlistSquareQuery}” · 已展示 $itemCount 个歌单（已同步加入本地缓存）'
                      : '本地缓存秒搜“${app.playlistSquareQuery}” · 命中 $itemCount 个歌单',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              if (!app.playlistSquareRemoteSearch)
                OutlinedButton(
                  key: const ValueKey('playlist-square-remote-search'),
                  style: desktopOutlineStyle(context),
                  onPressed: _submitRemoteSearch,
                  child: const Text('联网搜更多'),
                ),
              const SizedBox(width: 6),
              TextButton(
                onPressed: _clearSearch,
                child: const Text('返回广场'),
              ),
            ],
          ),
        ] else if (app.playlistHarvestNotice != null) ...[
          const SizedBox(height: 8),
          Text(
            app.playlistHarvestNotice!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 10),
        ResourceNotice(
          busy: app.playlistSquare.busy && itemCount == 0,
          error: app.playlistSquare.error,
          retry: () => app.loadPlaylistSquare(clear: itemCount == 0),
          cancel: app.playlistSquare.busy ? app.playlistSquare.cancel : null,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = isCompactScreen(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final insets = MusicPageInsets.of(context);
    final data = app.playlistSquare.data;
    final items = data?.items ?? const <CachedExternalPlaylist>[];
    final providerLabels = _platformLabels;
    if (providerLabels.isEmpty) {
      return Center(
        child: EmptyMessage(
          '当前没有已启用的歌单来源平台',
          action: FilledButton.icon(
            key: const ValueKey('playlist-square-empty-manage'),
            style: compact
                ? mobilePillButtonStyle(context, filled: true)
                : desktopButtonStyle(context, filled: true),
            onPressed: () =>
                openDiscoverySettingsPage(context, app, tab: 'playlists'),
            icon: const Icon(PhosphorIconsRegular.slidersHorizontal, size: 16),
            label: const Text('前往管理歌单平台'),
          ),
        ),
      );
    }
    final provider = providerLabels.containsKey(app.playlistSquareProvider)
        ? app.playlistSquareProvider
        : (app.discoveryConfig.defaultPlaylistProvider ??
              providerLabels.keys.first);
    final modeLabels = _modeLabels(provider);
    if (modeLabels.isEmpty) {
      final hasOtherModes = app.discoveryConfig.hasAnyVisiblePlaylistMode;
      final manageButton = FilledButton.icon(
        key: const ValueKey('playlist-square-empty-modes-manage'),
        style: compact
            ? mobilePillButtonStyle(context, filled: true)
            : desktopButtonStyle(context, filled: true),
        onPressed: () =>
            openDiscoverySettingsPage(context, app, tab: 'playlists'),
        icon: const Icon(PhosphorIconsRegular.slidersHorizontal, size: 16),
        label: const Text('前往管理歌单板块'),
      );
      if (!hasOtherModes) {
        return Center(
          child: EmptyMessage(
            '当前没有已启用的歌单推荐/分类板块',
            action: manageButton,
          ),
        );
      }
      return Padding(
        padding: EdgeInsets.fromLTRB(
          0,
          widget.embedded ? 4 : insets.top,
          widget.embedded ? 0 : insets.scrollbarGutter,
          28,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: MusicSegmentedTabs<String>(
                labels: providerLabels,
                icons: playlistProviderIcons,
                selected: provider,
                scrollable: compact,
                itemKey: (id) => ValueKey('playlist-provider-$id'),
                onSelected: (next) =>
                    app.configurePlaylistSquare(provider: next),
              ),
            ),
            Expanded(
              child: Center(
                child: EmptyMessage(
                  '当前平台没有已启用的歌单推荐/分类板块，可切换其他平台或调整设置',
                  action: manageButton,
                ),
              ),
            ),
          ],
        ),
      );
    }
    final effectiveMode = modeLabels.containsKey(app.playlistSquareMode)
        ? app.playlistSquareMode
        : modeLabels.keys.first;
    final activeCategory = app.playlistSquareCategory.isEmpty
        ? _allCategoryId(provider)
        : app.playlistSquareCategory;
    final quickCategories = _quickCategories();
    final searching = app.playlistSquareQuery.isNotEmpty;
    final totalCached = app.totalCachedPlaylistCount;

    final header = compact
        ? _buildMobileHeader(
            context,
            theme,
            colors,
            provider,
            effectiveMode,
            modeLabels,
            searching,
            items.length,
            totalCached,
          )
        : _buildDesktopHeader(
            context,
            theme,
            colors,
            provider,
            effectiveMode,
            modeLabels,
            activeCategory,
            quickCategories,
            searching,
            items.length,
            totalCached,
          );

    final scrollView = LayoutBuilder(
      builder: (context, constraints) {
        final usableWidth = math.max(
          260.0,
          constraints.maxWidth - (widget.embedded ? 0 : insets.scrollbarGutter),
        );
        final columns = compact
            ? (usableWidth >= 560 ? 3 : 2)
            : math.max(3, (usableWidth / 196).floor());
        final spacing = compact ? 12.0 : 18.0;
        final cardWidth = (usableWidth - spacing * (columns - 1)) / columns;
        final textScale = MediaQuery.textScalerOf(
          context,
        ).scale(1).clamp(1.0, 1.6);
        final cardHeight = cardWidth + (compact ? 70.0 : 74.0) * textScale;

        return CustomScrollView(
          key: PageStorageKey(
            'playlist-square-${widget.embedded}-$provider-$effectiveMode-$activeCategory-${app.playlistSquareQuery}-${app.playlistSquareRemoteSearch}',
          ),
          controller: _scroll,
          physics: compact ? const AlwaysScrollableScrollPhysics() : null,
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                0,
                widget.embedded ? 4 : insets.top,
                widget.embedded ? 0 : insets.scrollbarGutter,
                28,
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(child: header),
                  if (items.isEmpty &&
                      !app.playlistSquare.busy &&
                      app.playlistSquare.error == null)
                    SliverToBoxAdapter(
                      child: EmptyMessage(
                        effectiveMode == 'bookmarked'
                            ? '还没有收藏外部歌单，在歌单详情点一下收藏即可存为书签'
                            : searching && !app.playlistSquareRemoteSearch
                            ? '本地缓存暂未命中“${app.playlistSquareQuery}”，可以试试联网搜索'
                            : searching
                            ? '没有找到匹配的公开歌单'
                            : '暂时没有获取到歌单',
                        action: searching && !app.playlistSquareRemoteSearch
                            ? FilledButton.tonal(
                                onPressed: _submitRemoteSearch,
                                child: const Text('联网搜索'),
                              )
                            : effectiveMode == 'bookmarked'
                            ? (modeLabels.containsKey('random')
                                  ? OutlinedButton(
                                      onPressed: () =>
                                          unawaited(app.drawRandomPlaylists()),
                                      child: const Text('去随机逛逛'),
                                    )
                                  : null)
                            : OutlinedButton(
                                onPressed: () =>
                                    app.loadPlaylistSquare(clear: true),
                                child: const Text('重新读取'),
                              ),
                      ),
                    ),
                  if (items.isNotEmpty)
                    SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisSpacing: spacing,
                        crossAxisSpacing: spacing,
                        mainAxisExtent: cardHeight,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => _PlaylistSquareCard(
                          key: ValueKey('playlist-card-${items[index].key}'),
                          item: items[index],
                          coverSize: cardWidth,
                          onTap: () => app.openExternalPlaylist(
                            items[index].ref,
                            preview: items[index].summary,
                            origin: items[index].origin,
                          ),
                          onToggleBookmark: () =>
                              app.toggleExternalPlaylistBookmark(
                                items[index].summary,
                                origin: items[index].origin,
                              ),
                        ),
                        childCount: items.length,
                      ),
                    ),
                  if (items.isNotEmpty &&
                      (data?.hasMore == true ||
                          app.playlistSquare.busy ||
                          effectiveMode == 'random'))
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 18),
                        child: Center(
                          child: app.playlistSquare.busy
                              ? SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colors.secondary,
                                  ),
                                )
                              : effectiveMode == 'random'
                              ? OutlinedButton.icon(
                                  key: const ValueKey(
                                    'playlist-square-draw-bottom',
                                  ),
                                  onPressed: () =>
                                      unawaited(app.drawRandomPlaylists()),
                                  icon: const Icon(
                                    PhosphorIconsRegular.shuffle,
                                    size: 16,
                                  ),
                                  label: const Text('换一批随机歌单'),
                                )
                              : OutlinedButton(
                                  key: const ValueKey(
                                    'playlist-square-load-more',
                                  ),
                                  onPressed: () =>
                                      app.loadPlaylistSquare(append: true),
                                  child: const Text('加载更多歌单'),
                                ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );

    if (!compact) return scrollView;
    return RefreshIndicator(
      key: const ValueKey('playlist-square-refresh'),
      onRefresh: () => effectiveMode == 'random'
          ? app.drawRandomPlaylists()
          : app.loadPlaylistSquare(clear: false),
      child: scrollView,
    );
  }
}

class _PlaylistSquareCard extends StatelessWidget {
  const _PlaylistSquareCard({
    super.key,
    required this.item,
    required this.coverSize,
    required this.onTap,
    required this.onToggleBookmark,
  });
  final CachedExternalPlaylist item;
  final double coverSize;
  final VoidCallback onTap;
  final VoidCallback onToggleBookmark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final playlist = item.summary;
    final meta = [
      if (playlist.creator != null) playlist.creator!,
      if (playlist.trackCount > 0) '${playlist.trackCount} 首',
    ].join(' · ');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: coverSize,
              height: coverSize,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Artwork(
                    playlist.artwork,
                    size: coverSize,
                    radius: 12,
                    label: playlist.title,
                    placeholder: PhosphorIconsRegular.playlist,
                  ),
                  // Top-left clear source/origin label (e.g. 网易云 · 官方推荐 / QQ 音乐 · 热门歌单)
                  Positioned(
                    top: 7,
                    left: 7,
                    right: item.bookmarked ? 32 : 7,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2.5,
                          ),
                          child: Text(
                            item.origin,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (item.bookmarked)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: GestureDetector(
                        onTap: onToggleBookmark,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.56),
                            shape: BoxShape.circle,
                          ),
                          child: const Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(
                              PhosphorIconsFill.bookmarkSimple,
                              size: 12,
                              color: Colors.amberAccent,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (playlist.playCount != null)
                    Positioned(
                      bottom: 7,
                      right: 7,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.58),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6.5,
                            vertical: 2.5,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                PhosphorIconsFill.play,
                                size: 9.5,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                countLabel(playlist.playCount!),
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: Colors.white,
                                  fontSize: 10,
                                  height: 1.2,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              playlist.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
                height: 1.26,
              ),
            ),
            if (meta.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontSize: 11.5,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class ExternalPlaylistDetailPage extends StatefulWidget {
  const ExternalPlaylistDetailPage({
    super.key,
    required this.app,
    required this.actions,
  });
  final AppState app;
  final MusicActions actions;

  @override
  State<ExternalPlaylistDetailPage> createState() =>
      _ExternalPlaylistDetailPageState();
}

class _ExternalPlaylistDetailPageState
    extends State<ExternalPlaylistDetailPage> {
  final _scroll = ScrollController();

  AppState get app => widget.app;
  MusicActions get actions => widget.actions;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final detail = app.externalPlaylist.data;
    if (detail == null || !detail.hasMore || app.externalPlaylist.busy) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 360) {
      unawaited(app.loadMoreExternalPlaylistSongs());
    }
  }

  @override
  Widget build(BuildContext context) {
    final ref = app.externalPlaylistRef;
    final detail = app.externalPlaylist.data;
    final summary = detail?.summary ?? app.externalPlaylistPreview;
    if (ref == null && summary == null) {
      return const EmptyMessage('请选择一个歌单');
    }
    final compact = isCompactScreen(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final insets = MusicPageInsets.of(context);
    final songs = detail?.songs ?? const <CatalogueSong>[];
    final title = summary?.title ?? '外部歌单';
    final originLabel =
        app.externalPlaylistOrigin ??
        externalPlaylistProviderLabel(summary?.provider ?? ref?.provider ?? '');
    final trackCount = (summary?.trackCount ?? 0) > songs.length
        ? summary!.trackCount
        : songs.length;
    final bookmarked =
        summary != null && app.isExternalPlaylistBookmarked(summary.key);

    void playAll() {
      if (songs.isEmpty) return;
      actions.playItems(
        songs.map(PlaybackItem.chart).toList(),
        groupTitle: title,
      );
    }

    void openImport() {
      if (detail == null) return;
      showExternalPlaylistImportDialog(context, app, detail);
    }

    void toggleBookmark() {
      if (summary == null) return;
      app.toggleExternalPlaylistBookmark(summary, origin: originLabel);
    }

    Future<void> refresh() async {
      if (ref == null) return;
      await app.openExternalPlaylist(
        ref,
        preview: summary,
        origin: originLabel,
        record: false,
      );
    }

    final metaParts = [
      if (summary?.creator != null) summary!.creator!,
      if (trackCount > 0) '$trackCount 首',
      if (summary?.playCount != null) '${countLabel(summary!.playCount!)} 播放',
    ].join(' · ');

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact) ...[
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                key: const ValueKey('external-playlist-back'),
                onPressed: app.back,
                icon: const Icon(PhosphorIconsRegular.arrowLeft, size: 16),
                label: const Text('返回'),
              ),
              OutlinedButton.icon(
                style: desktopOutlineStyle(context),
                onPressed: app.externalPlaylist.busy ? null : refresh,
                icon: const Icon(PhosphorIconsRegular.arrowClockwise, size: 16),
                label: const Text('刷新'),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Artwork(
              summary?.artwork,
              size: compact ? 104 : 156,
              radius: 14,
              label: title,
              placeholder: PhosphorIconsRegular.playlist,
            ),
            SizedBox(width: compact ? 14 : 22),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.secondaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      child: Text(
                        originLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSecondaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: compact
                        ? theme.textTheme.titleLarge
                        : theme.textTheme.headlineSmall,
                  ),
                  if (metaParts.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      metaParts,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (summary?.tags.isNotEmpty == true) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final tag in summary!.tags.take(5))
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 3,
                              ),
                              child: Text(
                                tag,
                                style: theme.textTheme.labelSmall,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (summary?.description.isNotEmpty == true) ...[
                    const SizedBox(height: 8),
                    Text(
                      summary!.description,
                      maxLines: compact ? 2 : 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (summary?.sourceUrl != null) ...[
                    const SizedBox(height: 6),
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => launchUrl(Uri.parse(summary!.sourceUrl!)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '查看原平台歌单',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.secondary,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              PhosphorIconsRegular.arrowUpRight,
                              size: 13,
                              color: colors.secondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (!compact) ...[
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          key: const ValueKey('external-playlist-play-all'),
                          style: desktopButtonStyle(context, filled: true),
                          onPressed: songs.isEmpty ? null : playAll,
                          icon: const Icon(PhosphorIconsFill.play, size: 14),
                          label: const Text('播放全部'),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('external-playlist-bookmark'),
                          style: desktopOutlineStyle(context),
                          onPressed: summary == null ? null : toggleBookmark,
                          icon: Icon(
                            bookmarked
                                ? PhosphorIconsFill.bookmarkSimple
                                : PhosphorIconsRegular.bookmarkSimple,
                            size: 16,
                          ),
                          label: Text(bookmarked ? '已收藏歌单' : '收藏歌单'),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('external-playlist-import'),
                          style: desktopOutlineStyle(context),
                          onPressed: detail == null || songs.isEmpty
                              ? null
                              : openImport,
                          icon: const Icon(
                            PhosphorIconsRegular.playlist,
                            size: 16,
                          ),
                          label: const Text('导入本地歌单'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (compact) ...[
          const SizedBox(height: 14),
          MobileActionBar(
            primary: FilledButton.icon(
              key: const ValueKey('external-playlist-play-all'),
              style: mobilePillButtonStyle(context, filled: true),
              onPressed: songs.isEmpty ? null : playAll,
              icon: const Icon(PhosphorIconsFill.play, size: 15),
              label: const Text('播放全部'),
            ),
            secondary: [
              IconButton.outlined(
                key: const ValueKey('external-playlist-bookmark'),
                tooltip: bookmarked ? '取消收藏歌单' : '收藏歌单书签',
                style: mobileCircleIconStyle(context, size: 40),
                onPressed: summary == null ? null : toggleBookmark,
                icon: Icon(
                  bookmarked
                      ? PhosphorIconsFill.bookmarkSimple
                      : PhosphorIconsRegular.bookmarkSimple,
                  size: 18,
                ),
              ),
              OutlinedButton.icon(
                key: const ValueKey('external-playlist-import'),
                style: mobilePillButtonStyle(
                  context,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                onPressed: detail == null || songs.isEmpty ? null : openImport,
                icon: const Icon(PhosphorIconsRegular.playlist, size: 16),
                label: const Text('导入歌单'),
              ),
              IconButton.outlined(
                tooltip: '刷新歌单',
                style: mobileCircleIconStyle(context, size: 40),
                onPressed: app.externalPlaylist.busy ? null : refresh,
                icon: const Icon(
                  PhosphorIconsRegular.arrowsClockwise,
                  size: 18,
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        ResourceNotice(
          busy: app.externalPlaylist.busy && songs.isEmpty,
          error: app.externalPlaylist.error,
          retry: refresh,
          cancel: app.externalPlaylist.busy
              ? app.externalPlaylist.cancel
              : null,
        ),
        const Divider(),
      ],
    );

    final scrollView = CustomScrollView(
      key: ValueKey('external-playlist-detail-${ref?.key}'),
      controller: _scroll,
      physics: compact ? const AlwaysScrollableScrollPhysics() : null,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            0,
            insets.top,
            insets.scrollbarGutter,
            28,
          ),
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(child: header),
              if (songs.isEmpty &&
                  !app.externalPlaylist.busy &&
                  app.externalPlaylist.error == null)
                const SliverToBoxAdapter(
                  child: EmptyMessage('这个歌单暂时没有可显示的歌曲'),
                ),
              if (songs.isNotEmpty)
                ListenableBuilder(
                  listenable: app.playback,
                  builder: (context, _) => SliverList.builder(
                    itemCount: songs.length,
                    itemBuilder: (context, index) => ChartSongRow(
                      key: ValueKey(
                        'external-song-${songs[index].provider}-${songs[index].id}-$index',
                      ),
                      app: app,
                      actions: actions,
                      song: songs[index],
                      index: index,
                    ),
                  ),
                ),
              if (detail != null &&
                  (detail.hasMore ||
                      (app.externalPlaylist.busy && songs.isNotEmpty)))
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Center(
                      child: app.externalPlaylist.busy
                          ? SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colors.secondary,
                              ),
                            )
                          : OutlinedButton(
                              key: const ValueKey(
                                'external-playlist-load-more',
                              ),
                              onPressed: app.loadMoreExternalPlaylistSongs,
                              child: Text(
                                '加载更多（已显示 ${songs.length}/$trackCount 首）',
                              ),
                            ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );

    if (!compact) return scrollView;
    return RefreshIndicator(
      onRefresh: refresh,
      child: scrollView,
    );
  }
}
