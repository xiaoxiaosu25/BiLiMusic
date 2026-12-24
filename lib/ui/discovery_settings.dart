import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../app_state.dart';
import '../data/chart_discovery.dart';
import '../data/discovery_config.dart';
import 'settings_widgets.dart';
import 'theme.dart';
import 'widgets.dart';

const chartPlatformIcons = <String, IconData>{
  'netease': PhosphorIconsRegular.record,
  'qq': PhosphorIconsRegular.waveform,
  'apple': PhosphorIconsRegular.musicNote,
  'tme': PhosphorIconsRegular.chartBar,
  'soda': PhosphorIconsRegular.musicNotes,
  'shazam': PhosphorIconsRegular.headphones,
};

const playlistProviderIcons = <String, IconData>{
  'all': PhosphorIconsRegular.squaresFour,
  'netease': PhosphorIconsRegular.record,
  'qq': PhosphorIconsRegular.waveform,
};

const playlistModeIcons = <String, IconData>{
  'random': PhosphorIconsRegular.shuffle,
  'recommend': PhosphorIconsRegular.sparkle,
  'hot': PhosphorIconsRegular.fire,
  'highquality': PhosphorIconsRegular.crown,
  'new': PhosphorIconsRegular.clockClockwise,
  'bookmarked': PhosphorIconsRegular.bookmarkSimple,
};

/// Unified management panel for Music Charts and Playlist Square visibility & order.
class DiscoverySettingsPanel extends StatefulWidget {
  const DiscoverySettingsPanel({
    super.key,
    required this.app,
    this.compact = false,
    this.errorSink,
  });

  final AppState app;
  final bool compact;
  final ValueNotifier<String?>? errorSink;

  @override
  State<DiscoverySettingsPanel> createState() => _DiscoverySettingsPanelState();
}

class _DiscoverySettingsPanelState extends State<DiscoverySettingsPanel> {
  late String _tab;
  final Set<String> _expandedPlatforms = {'netease'};

  AppState get app => widget.app;
  DiscoveryConfig get config => app.discoveryConfig;

  @override
  void initState() {
    super.initState();
    _tab = app.discoverySettingsTab == 'playlists' ? 'playlists' : 'charts';
  }

  @override
  void didUpdateWidget(covariant DiscoverySettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final desired = app.discoverySettingsTab == 'playlists'
        ? 'playlists'
        : 'charts';
    if (desired != _tab) {
      _tab = desired;
    }
  }

  void _selectTab(String next) {
    if (_tab == next) return;
    mobileHapticSelection();
    app.discoverySettingsTab = next;
    setState(() => _tab = next);
  }

  void _update(DiscoveryConfig next, {bool haptic = false}) {
    if (haptic) mobileHapticSelection();
    try {
      app.setDiscoveryConfig(next);
      widget.errorSink?.value = null;
    } catch (issue) {
      widget.errorSink?.value = readableError(issue);
    }
  }

  List<String> get _multiKindPlatformIds => [
    for (final p in config.chartPlatforms)
      if (p.kinds.length > 1) p.id,
  ];

  bool get _allMultiExpanded {
    final ids = _multiKindPlatformIds;
    return ids.isNotEmpty && ids.every(_expandedPlatforms.contains);
  }

  void _toggleExpandAll() {
    mobileHapticSelection();
    setState(() {
      if (_allMultiExpanded) {
        _expandedPlatforms.clear();
      } else {
        _expandedPlatforms.addAll(_multiKindPlatformIds);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isCharts = _tab == 'charts';
    final canReset = isCharts
        ? !config.isChartsDefault
        : !config.isPlaylistSquareDefault;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildTopBar(context, isCharts: isCharts, canReset: canReset),
        const SizedBox(height: 14),
        AnimatedSwitcher(
          duration: desktopMotion,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) =>
              FadeTransition(opacity: animation, child: child),
          child: isCharts
              ? KeyedSubtree(
                  key: const ValueKey('discovery-tab-charts'),
                  child: _buildChartsTab(context),
                )
              : KeyedSubtree(
                  key: const ValueKey('discovery-tab-playlists'),
                  child: _buildPlaylistsTab(context),
                ),
        ),
      ],
    );
  }

  Widget _buildTopBar(
    BuildContext context, {
    required bool isCharts,
    required bool canReset,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tabs = MusicSegmentedTabs<String>(
      labels: const {'charts': '音乐榜单', 'playlists': '歌单广场'},
      icons: const {
        'charts': PhosphorIconsRegular.chartBar,
        'playlists': PhosphorIconsRegular.squaresFour,
      },
      selected: _tab,
      expand: widget.compact,
      compact: !widget.compact,
      itemKey: (id) => ValueKey('discovery-manage-tab-$id'),
      onSelected: _selectTab,
    );

    final resetButton = TextButton.icon(
      key: ValueKey('discovery-reset-${isCharts ? 'charts' : 'playlists'}'),
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        foregroundColor: canReset
            ? colors.secondary
            : colors.onSurfaceVariant.withValues(alpha: .45),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      onPressed: canReset
          ? () => _update(
              isCharts ? config.resetCharts() : config.resetPlaylistSquare(),
              haptic: true,
            )
          : null,
      icon: const Icon(PhosphorIconsRegular.arrowCounterClockwise, size: 15),
      label: const Text('恢复默认'),
    );

    if (widget.compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          tabs,
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  '拖动左侧抓手或点击上下箭头调整展示顺序',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              resetButton,
            ],
          ),
        ],
      );
    }

    return Row(
      children: [
        tabs,
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            '拖动左侧抓手或点击箭头调整顺序，改动实时生效',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
        resetButton,
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 1: 音乐榜单管理
  // ---------------------------------------------------------------------------
  Widget _buildChartsTab(BuildContext context) {
    final enabledPlatforms = config.enabledChartPlatforms;
    final totalPlatforms = config.chartPlatforms.length;
    final enabledKinds = config.enabledChartKindCount;
    final activeAny = config.chartsEnabled || config.chartDiscoveryEnabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _LiveOrderPreviewCard(
          key: const ValueKey('discovery-charts-preview'),
          title: '当前榜单展示顺序预览',
          badge: !activeAny
              ? '模块已关闭'
              : '已开启 ${enabledPlatforms.length}/$totalPlatforms 平台 · $enabledKinds 个榜',
          badgeActive: activeAny && enabledPlatforms.isNotEmpty,
          rows: [
            _PreviewRowData(
              label: '平台顺序',
              emptyText: activeAny
                  ? '暂无已启用的榜单平台，开启下方任一平台即可展示'
                  : '榜单入口与发现页榜单精选均已关闭',
              chips: [
                if (activeAny)
                  for (final (index, platform) in enabledPlatforms.indexed)
                    _PreviewChipData(
                      order: index + 1,
                      icon:
                          chartPlatformIcons[platform.id] ??
                          PhosphorIconsRegular.chartBar,
                      label: chartPlatformLabels[platform.id] ?? platform.id,
                      subLabel: platform.kinds.length > 1
                          ? '${platform.enabledKindIds.length}/${platform.kinds.length}'
                          : null,
                      isDefault: index == 0,
                    ),
              ],
            ),
          ],
        ),
        SettingsSection(
          title: '总开关与发现页联动',
          topSpacing: 16,
          children: [
            SettingsToggleRow(
              key: const ValueKey('discovery-charts-enabled'),
              icon: PhosphorIconsRegular.chartBar,
              title: '显示音乐榜单页面',
              subtitle: '在导航栏中展示音乐榜单入口，关闭后仅隐藏入口不清除本地缓存',
              value: config.chartsEnabled,
              onChanged: (value) =>
                  _update(config.copyWith(chartsEnabled: value)),
            ),
            SettingsToggleRow(
              key: const ValueKey('discovery-chart-discovery-enabled'),
              icon: PhosphorIconsRegular.sparkle,
              title: '发现页展示「榜单精选」',
              subtitle: '在发现页自动从下方已启用的平台与榜单中随机选歌',
              value: config.chartDiscoveryEnabled,
              onChanged: (value) =>
                  _update(config.copyWith(chartDiscoveryEnabled: value)),
            ),
          ],
        ),
        const SizedBox(height: 18),
        _SectionHeaderWithAction(
          title: '榜单平台与子榜管理',
          subtitle: '排在第 1 位的已开启平台与子榜将作为进入榜单页时的默认落点',
          actionLabel: _allMultiExpanded ? '全部收起' : '展开子榜',
          actionIcon: _allMultiExpanded
              ? PhosphorIconsRegular.caretUp
              : PhosphorIconsRegular.caretDown,
          onAction: _toggleExpandAll,
        ),
        AnimatedOpacity(
          duration: desktopMotion,
          opacity: activeAny ? 1.0 : 0.65,
          child: _SortableCardContainer(
            child: ReorderableListView.builder(
              key: const ValueKey('discovery-chart-platforms-list'),
              shrinkWrap: true,
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              proxyDecorator: _buildDragProxy,
              itemCount: config.chartPlatforms.length,
              onReorderItem: (oldIndex, newIndex) => _update(
                config.reorderChartPlatforms(oldIndex, newIndex),
                haptic: true,
              ),
              itemBuilder: (context, index) {
                final platform = config.chartPlatforms[index];
                final enabledOrder = _enabledOrderOf(
                  config.chartPlatforms,
                  index,
                  (p) => p.effectivelyEnabled,
                );
                final isMulti = platform.kinds.length > 1;
                final expanded = isMulti && _expandedPlatforms.contains(platform.id);
                return _ChartPlatformManageItem(
                  key: ValueKey('discovery-chart-platform-${platform.id}'),
                  index: index,
                  total: config.chartPlatforms.length,
                  enabledOrder: enabledOrder,
                  platform: platform,
                  expanded: expanded,
                  compact: widget.compact,
                  showDivider: index > 0,
                  onTogglePlatform: (enabled) => _update(
                    config.toggleChartPlatform(platform.id, enabled),
                  ),
                  onMovePlatform: (delta) => _update(
                    config.moveChartPlatform(platform.id, delta),
                    haptic: true,
                  ),
                  onToggleExpand: isMulti
                      ? () {
                          mobileHapticSelection();
                          setState(() {
                            if (expanded) {
                              _expandedPlatforms.remove(platform.id);
                            } else {
                              _expandedPlatforms.add(platform.id);
                            }
                          });
                        }
                      : null,
                  onToggleKind: (kindId, enabled) => _update(
                    config.toggleChartKind(platform.id, kindId, enabled),
                  ),
                  onMoveKind: (kindId, delta) => _update(
                    config.moveChartKind(platform.id, kindId, delta),
                    haptic: true,
                  ),
                  onReorderKinds: (oldIdx, newIdx) => _update(
                    config.reorderChartKinds(platform.id, oldIdx, newIdx),
                    haptic: true,
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 2: 歌单广场管理
  // ---------------------------------------------------------------------------
  Widget _buildPlaylistsTab(BuildContext context) {
    final visibleProviders = config.visiblePlaylistProviderIds;
    final enabledReal = config.enabledRealPlaylistProviders;
    final previewProvider = visibleProviders.firstOrNull ?? 'all';
    final visibleModes = visibleProviders.isEmpty
        ? const <String>[]
        : config.visiblePlaylistModesFor(previewProvider);
    final squareEnabled = config.playlistSquareEnabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _LiveOrderPreviewCard(
          key: const ValueKey('discovery-playlists-preview'),
          title: '当前歌单广场展示预览',
          badge: !squareEnabled
              ? '模块已关闭'
              : enabledReal.isEmpty
              ? '请开启至少一个来源平台'
              : '${visibleProviders.length} 个平台页签 · ${config.enabledPlaylistModeCount}/${config.playlistModes.length} 板块',
          badgeActive:
              squareEnabled &&
              visibleProviders.isNotEmpty &&
              visibleModes.isNotEmpty,
          rows: [
            _PreviewRowData(
              label: '平台顺序',
              emptyText: squareEnabled
                  ? '至少开启网易云音乐或 QQ 音乐之一后生效'
                  : '歌单广场入口已关闭',
              chips: [
                if (squareEnabled)
                  for (final (index, id) in visibleProviders.indexed)
                    _PreviewChipData(
                      order: index + 1,
                      icon:
                          playlistProviderIcons[id] ??
                          PhosphorIconsRegular.squaresFour,
                      label: playlistProviderLabels[id] ?? id,
                      isDefault: index == 0,
                    ),
              ],
            ),
            if (squareEnabled && visibleProviders.isNotEmpty)
              _PreviewRowData(
                label: '默认板块',
                emptyText: '暂无已启用的推荐/分类板块，请在下方开启至少一项',
                chips: [
                  for (final (index, id) in visibleModes.indexed)
                    _PreviewChipData(
                      order: index + 1,
                      icon:
                          playlistModeIcons[id] ??
                          PhosphorIconsRegular.sparkle,
                      label: playlistModeLabels[id] ?? id,
                      isDefault: index == 0,
                    ),
                ],
              ),
          ],
        ),
        SettingsSection(
          title: '总开关',
          topSpacing: 16,
          children: [
            SettingsToggleRow(
              key: const ValueKey('discovery-playlists-enabled'),
              icon: PhosphorIconsRegular.squaresFour,
              title: '显示歌单广场',
              subtitle: '控制侧边栏与移动端发现页中的歌单广场入口，关闭后保留本地缓存与收藏',
              value: squareEnabled,
              onChanged: (value) =>
                  _update(config.copyWith(playlistSquareEnabled: value)),
            ),
          ],
        ),
        const SizedBox(height: 18),
        _SectionHeaderWithAction(
          title: '歌单平台顺序与开关',
          subtitle: enabledReal.length < 2
              ? '当前「全部平台」将仅聚合已开启的来源，且后台随机补给同步生效'
              : '排在第 1 位的已开启平台将成为默认进入页签',
        ),
        AnimatedOpacity(
          duration: desktopMotion,
          opacity: squareEnabled ? 1.0 : 0.65,
          child: _SortableCardContainer(
            child: ReorderableListView.builder(
              key: const ValueKey('discovery-playlist-providers-list'),
              shrinkWrap: true,
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              proxyDecorator: _buildDragProxy,
              itemCount: config.playlistProviders.length,
              onReorderItem: (oldIndex, newIndex) => _update(
                config.reorderPlaylistProviders(oldIndex, newIndex),
                haptic: true,
              ),
              itemBuilder: (context, index) {
                final item = config.playlistProviders[index];
                final effective =
                    item.enabled &&
                    (item.id != 'all' || enabledReal.isNotEmpty);
                final enabledOrder = _enabledOrderOf(
                  config.playlistProviders,
                  index,
                  (entry) =>
                      entry.enabled &&
                      (entry.id != 'all' || enabledReal.isNotEmpty),
                );
                final subtitle = switch (item.id) {
                  'all' =>
                    enabledReal.isEmpty
                        ? '需先开启至少一个真实音乐平台'
                        : '聚合已开启的平台（${enabledReal.map((id) => playlistProviderLabels[id] ?? id).join(' + ')}）',
                  'netease' => '支持随机推荐、官方推荐、热门、精品与分类歌单',
                  'qq' => '支持随机推荐、官方推荐、热门、最新与分类歌单',
                  _ => '',
                };
                return _SortableManageRow(
                  key: ValueKey('discovery-playlist-provider-${item.id}'),
                  index: index,
                  total: config.playlistProviders.length,
                  enabled: item.enabled,
                  effectivelyEnabled: effective,
                  enabledOrder: enabledOrder,
                  icon:
                      playlistProviderIcons[item.id] ??
                      PhosphorIconsRegular.squaresFour,
                  title: playlistProviderFullLabels[item.id] ?? item.id,
                  subtitle: subtitle,
                  compact: widget.compact,
                  showDivider: index > 0,
                  keyPrefix: 'playlist-provider-${item.id}',
                  onToggle: (value) =>
                      _update(config.togglePlaylistProvider(item.id, value)),
                  onMove: (delta) => _update(
                    config.movePlaylistProvider(item.id, delta),
                    haptic: true,
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 18),
        const _SectionHeaderWithAction(
          title: '推荐、热门、精品等板块顺序',
          subtitle: '决定歌单广场筛选栏的展示顺序；各平台会自动隐藏不支持的专属板块',
        ),
        AnimatedOpacity(
          duration: desktopMotion,
          opacity: squareEnabled ? 1.0 : 0.65,
          child: _SortableCardContainer(
            child: ReorderableListView.builder(
              key: const ValueKey('discovery-playlist-modes-list'),
              shrinkWrap: true,
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              proxyDecorator: _buildDragProxy,
              itemCount: config.playlistModes.length,
              onReorderItem: (oldIndex, newIndex) => _update(
                config.reorderPlaylistModes(oldIndex, newIndex),
                haptic: true,
              ),
              itemBuilder: (context, index) {
                final item = config.playlistModes[index];
                final enabledOrder = _enabledOrderOf(
                  config.playlistModes,
                  index,
                  (entry) => entry.enabled,
                );
                final scopeTag = playlistModeScopeHint[item.id];
                return _SortableManageRow(
                  key: ValueKey('discovery-playlist-mode-${item.id}'),
                  index: index,
                  total: config.playlistModes.length,
                  enabled: item.enabled,
                  effectivelyEnabled: item.enabled,
                  enabledOrder: enabledOrder,
                  icon:
                      playlistModeIcons[item.id] ??
                      PhosphorIconsRegular.sparkle,
                  title: playlistModeLabels[item.id] ?? item.id,
                  subtitle: playlistModeDescriptions[item.id] ?? '',
                  badge: scopeTag == null ? null : '仅$scopeTag',
                  compact: widget.compact,
                  showDivider: index > 0,
                  keyPrefix: 'playlist-mode-${item.id}',
                  onToggle: (value) =>
                      _update(config.togglePlaylistMode(item.id, value)),
                  onMove: (delta) => _update(
                    config.movePlaylistMode(item.id, delta),
                    haptic: true,
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  static int? _enabledOrderOf<T>(
    List<T> items,
    int index,
    bool Function(T) isEnabled,
  ) {
    if (!isEnabled(items[index])) return null;
    var order = 0;
    for (var i = 0; i <= index; i++) {
      if (isEnabled(items[i])) order++;
    }
    return order;
  }

  Widget _buildDragProxy(
    Widget child,
    int index,
    Animation<double> animation,
  ) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(animation.value);
        final colors = Theme.of(context).colorScheme;
        return Transform.scale(
          scale: lerpDouble(1.0, 1.012, t)!,
          child: Material(
            elevation: lerpDouble(0, 10, t)!,
            shadowColor: colors.shadow.withValues(alpha: .22),
            color: colors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: Color.lerp(
                  colors.outlineVariant,
                  colors.secondary.withValues(alpha: .65),
                  t,
                )!,
                width: lerpDouble(1, 1.4, t)!,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

// =============================================================================
// 实时预览条组件
// =============================================================================

class _PreviewChipData {
  const _PreviewChipData({
    required this.order,
    required this.icon,
    required this.label,
    this.subLabel,
    this.isDefault = false,
  });

  final int order;
  final IconData icon;
  final String label;
  final String? subLabel;
  final bool isDefault;
}

class _PreviewRowData {
  const _PreviewRowData({
    required this.label,
    required this.chips,
    required this.emptyText,
  });

  final String label;
  final List<_PreviewChipData> chips;
  final String emptyText;
}

class _LiveOrderPreviewCard extends StatelessWidget {
  const _LiveOrderPreviewCard({
    super.key,
    required this.title,
    required this.badge,
    required this.badgeActive,
    required this.rows,
  });

  final String title;
  final String badge;
  final bool badgeActive;
  final List<_PreviewRowData> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final compact = isCompactScreen(context);
    return Container(
      padding: EdgeInsets.all(compact ? 12 : 14),
      decoration: BoxDecoration(
        color: context.musicSoftSurface,
        borderRadius: BorderRadius.circular(compact ? 14 : 12),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                PhosphorIconsRegular.eye,
                size: 15,
                color: colors.secondary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeActive
                      ? colors.secondaryContainer
                      : colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: badgeActive
                        ? colors.secondary.withValues(alpha: .3)
                        : colors.outlineVariant,
                  ),
                ),
                child: Text(
                  badge,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: badgeActive
                        ? colors.secondary
                        : colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          for (final (rowIndex, row) in rows.indexed) ...[
            SizedBox(height: rowIndex == 0 ? 10 : 8),
            if (rows.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  row.label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (row.chips.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  row.emptyText,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final chip in row.chips)
                    _PreviewPill(chip: chip),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

class _PreviewPill extends StatelessWidget {
  const _PreviewPill({required this.chip});

  final _PreviewChipData chip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final primary = chip.isDefault;
    return AnimatedContainer(
      duration: desktopMotion,
      padding: const EdgeInsets.fromLTRB(5, 4, 8, 4),
      decoration: BoxDecoration(
        color: primary ? colors.secondaryContainer : colors.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: primary
              ? colors.secondary.withValues(alpha: .42)
              : colors.outlineVariant,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: primary
                  ? colors.secondary
                  : colors.surfaceContainerHighest,
              shape: BoxShape.circle,
            ),
            child: Text(
              '${chip.order}',
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: primary ? colors.onSecondary : colors.onSurfaceVariant,
                height: 1,
              ),
            ),
          ),
          const SizedBox(width: 5),
          Icon(
            chip.icon,
            size: 13,
            color: primary ? colors.secondary : colors.onSurfaceVariant,
          ),
          const SizedBox(width: 4),
          Text(
            chip.label,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: primary ? FontWeight.w600 : FontWeight.w500,
              color: primary ? colors.onSurface : colors.onSurface,
            ),
          ),
          if (chip.subLabel != null) ...[
            const SizedBox(width: 4),
            Text(
              chip.subLabel!,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10.5,
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          if (primary) ...[
            const SizedBox(width: 4),
            Text(
              '默认',
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: colors.secondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// =============================================================================
// 分组标题与容器
// =============================================================================

class _SectionHeaderWithAction extends StatelessWidget {
  const _SectionHeaderWithAction({
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
  });

  final String title;
  final String? subtitle;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: const Size(0, 28),
                foregroundColor: colors.onSurfaceVariant,
              ),
              onPressed: onAction,
              icon: Icon(actionIcon ?? PhosphorIconsRegular.caretDown, size: 13),
              label: Text(
                actionLabel!,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SortableCardContainer extends StatelessWidget {
  const _SortableCardContainer({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final compact = isCompactScreen(context);
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(compact ? 14 : 12),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

// =============================================================================
// 通用可拖拽 + 可点击排序行
// =============================================================================

class _SortableManageRow extends StatelessWidget {
  const _SortableManageRow({
    super.key,
    required this.index,
    required this.total,
    required this.enabled,
    required this.effectivelyEnabled,
    required this.enabledOrder,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.badge,
    required this.compact,
    required this.showDivider,
    required this.keyPrefix,
    required this.onToggle,
    required this.onMove,
    this.extraTrailing,
    this.onTapRow,
    this.bottomChild,
  });

  final int index;
  final int total;
  final bool enabled;
  final bool effectivelyEnabled;
  final int? enabledOrder;
  final IconData icon;
  final String title;
  final String subtitle;
  final String? badge;
  final bool compact;
  final bool showDivider;
  final String keyPrefix;
  final ValueChanged<bool> onToggle;
  final ValueChanged<int> onMove;
  final Widget? extraTrailing;
  final VoidCallback? onTapRow;
  final Widget? bottomChild;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isFirstEnabled = enabledOrder == 1;

    final rowContent = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 12,
        vertical: compact ? 10 : 9,
      ),
      child: Row(
        children: [
          _DragHandle(
            index: index,
            key: ValueKey('drag-$keyPrefix'),
            compact: compact,
          ),
          SizedBox(width: compact ? 6 : 8),
          _OrderIconBadge(
            icon: icon,
            enabled: effectivelyEnabled,
            order: enabledOrder,
            compact: compact,
          ),
          SizedBox(width: compact ? 10 : 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 2,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: compact ? 14.5 : 14,
                        fontWeight: FontWeight.w500,
                        color: effectivelyEnabled
                            ? colors.onSurface
                            : colors.onSurfaceVariant.withValues(alpha: .65),
                      ),
                    ),
                    if (isFirstEnabled)
                      _TinyTag(
                        label: '默认',
                        highlighted: true,
                      ),
                    if (badge != null)
                      _TinyTag(
                        label: badge!,
                        highlighted: false,
                      ),
                  ],
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: compact ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: effectivelyEnabled
                          ? colors.onSurfaceVariant
                          : colors.onSurfaceVariant.withValues(alpha: .55),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (extraTrailing != null) ...[
            const SizedBox(width: 6),
            extraTrailing!,
          ],
          const SizedBox(width: 6),
          _OrderStepperButtons(
            keyPrefix: keyPrefix,
            canMoveUp: index > 0,
            canMoveDown: index < total - 1,
            compact: compact,
            onMoveUp: () => onMove(-1),
            onMoveDown: () => onMove(1),
          ),
          SizedBox(width: compact ? 4 : 8),
          Transform.scale(
            scale: compact ? 0.9 : 0.88,
            child: Switch(
              key: ValueKey('toggle-$keyPrefix'),
              value: enabled,
              onChanged: (value) {
                mobileHapticSelection();
                onToggle(value);
              },
            ),
          ),
        ],
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showDivider)
          const Divider(height: 1, indent: 14, endIndent: 14),
        if (onTapRow != null)
          InkWell(onTap: onTapRow, child: rowContent)
        else
          rowContent,
        ?bottomChild,
      ],
    );
  }
}

// =============================================================================
// 榜单平台项（含可展开的嵌套子榜排序区）
// =============================================================================

class _ChartPlatformManageItem extends StatelessWidget {
  const _ChartPlatformManageItem({
    super.key,
    required this.index,
    required this.total,
    required this.enabledOrder,
    required this.platform,
    required this.expanded,
    required this.compact,
    required this.showDivider,
    required this.onTogglePlatform,
    required this.onMovePlatform,
    required this.onToggleExpand,
    required this.onToggleKind,
    required this.onMoveKind,
    required this.onReorderKinds,
  });

  final int index;
  final int total;
  final int? enabledOrder;
  final ChartPlatformConfig platform;
  final bool expanded;
  final bool compact;
  final bool showDivider;
  final ValueChanged<bool> onTogglePlatform;
  final ValueChanged<int> onMovePlatform;
  final VoidCallback? onToggleExpand;
  final void Function(String kindId, bool enabled) onToggleKind;
  final void Function(String kindId, int delta) onMoveKind;
  final void Function(int oldIndex, int newIndex) onReorderKinds;

  @override
  Widget build(BuildContext context) {
    final labels = chartChoices[platform.id] ?? const <String, String>{};
    final enabledKindNames = [
      for (final kind in platform.kinds)
        if (kind.enabled) labels[kind.id] ?? kind.id,
    ];
    final subtitle = !platform.effectivelyEnabled
        ? '已关闭'
        : platform.kinds.length > 1
        ? enabledKindNames.join(' · ')
        : '包含：${enabledKindNames.join(' · ')}';

    final expandButton = onToggleExpand == null
        ? null
        : _ExpandKindsChip(
            key: ValueKey('expand-chart-platform-${platform.id}'),
            count: platform.kinds.length,
            enabledCount: platform.enabledKindIds.length,
            expanded: expanded,
            compact: compact,
            onTap: onToggleExpand!,
          );

    return _SortableManageRow(
      index: index,
      total: total,
      enabled: platform.enabled,
      effectivelyEnabled: platform.effectivelyEnabled,
      enabledOrder: enabledOrder,
      icon:
          chartPlatformIcons[platform.id] ?? PhosphorIconsRegular.chartBar,
      title: chartPlatformLabels[platform.id] ?? platform.id,
      subtitle: subtitle,
      compact: compact,
      showDivider: showDivider,
      keyPrefix: 'chart-platform-${platform.id}',
      onToggle: onTogglePlatform,
      onMove: onMovePlatform,
      extraTrailing: expandButton,
      onTapRow: onToggleExpand,
      bottomChild: onToggleExpand == null
          ? null
          : AnimatedSize(
              duration: desktopMotion,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: expanded
                  ? _NestedChartKindsSection(
                      platform: platform,
                      labels: labels,
                      compact: compact,
                      onToggleKind: onToggleKind,
                      onMoveKind: onMoveKind,
                      onReorderKinds: onReorderKinds,
                    )
                  : const SizedBox.shrink(),
            ),
    );
  }
}

class _ExpandKindsChip extends StatelessWidget {
  const _ExpandKindsChip({
    super.key,
    required this.count,
    required this.enabledCount,
    required this.expanded,
    required this.compact,
    required this.onTap,
  });

  final int count;
  final int enabledCount;
  final bool expanded;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Tooltip(
      message: expanded ? '收起子榜排序' : '展开管理该平台下的 $count 个榜单',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: desktopMotion,
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 7 : 9,
            vertical: 4,
          ),
          decoration: BoxDecoration(
            color: expanded
                ? colors.secondaryContainer
                : colors.surfaceContainerHighest.withValues(alpha: .7),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: expanded
                  ? colors.secondary.withValues(alpha: .35)
                  : colors.outlineVariant,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                compact ? '$enabledCount/$count' : '$enabledCount/$count 榜',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: expanded
                      ? colors.secondary
                      : colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 2),
              AnimatedRotation(
                turns: expanded ? 0.5 : 0.0,
                duration: desktopMotion,
                child: Icon(
                  PhosphorIconsRegular.caretDown,
                  size: 12,
                  color: expanded
                      ? colors.secondary
                      : colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NestedChartKindsSection extends StatelessWidget {
  const _NestedChartKindsSection({
    required this.platform,
    required this.labels,
    required this.compact,
    required this.onToggleKind,
    required this.onMoveKind,
    required this.onReorderKinds,
  });

  final ChartPlatformConfig platform;
  final Map<String, String> labels;
  final bool compact;
  final void Function(String kindId, bool enabled) onToggleKind;
  final void Function(String kindId, int delta) onMoveKind;
  final void Function(int oldIndex, int newIndex) onReorderKinds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      margin: EdgeInsets.fromLTRB(compact ? 12 : 20, 0, compact ? 12 : 16, 12),
      decoration: BoxDecoration(
        color: context.musicSoftSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: Row(
              children: [
                Container(
                  width: 3,
                  height: 12,
                  decoration: BoxDecoration(
                    color: colors.secondary,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '子榜顺序与开关（拖动或点击箭头排序）',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          ReorderableListView.builder(
            key: ValueKey('discovery-chart-kinds-${platform.id}'),
            shrinkWrap: true,
            primary: false,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: platform.kinds.length,
            onReorderItem: onReorderKinds,
            proxyDecorator: (child, index, animation) {
              return AnimatedBuilder(
                animation: animation,
                builder: (context, child) {
                  final t = Curves.easeOutCubic.transform(animation.value);
                  return Material(
                    elevation: lerpDouble(0, 6, t)!,
                    color: colors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(
                        color: colors.secondary.withValues(alpha: .55),
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: child,
                  );
                },
                child: child,
              );
            },
            itemBuilder: (context, index) {
              final kind = platform.kinds[index];
              final effective = platform.enabled && kind.enabled;
              var enabledOrder = 0;
              if (effective) {
                for (var i = 0; i <= index; i++) {
                  if (platform.kinds[i].enabled) enabledOrder++;
                }
              }
              final keyPrefix = 'chart-kind-${platform.id}-${kind.id}';
              return Column(
                key: ValueKey('discovery-$keyPrefix'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (index > 0)
                    const Divider(height: 1, indent: 12, endIndent: 12),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 8 : 10,
                      vertical: compact ? 6 : 5,
                    ),
                    child: Row(
                      children: [
                        _DragHandle(
                          index: index,
                          key: ValueKey('drag-$keyPrefix'),
                          compact: compact,
                          small: true,
                        ),
                        const SizedBox(width: 6),
                        Container(
                          width: 22,
                          height: 22,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: effective
                                ? (enabledOrder == 1
                                      ? colors.secondaryContainer
                                      : colors.surface)
                                : colors.surfaceContainerHighest.withValues(
                                    alpha: .6,
                                  ),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: effective && enabledOrder == 1
                                  ? colors.secondary.withValues(alpha: .4)
                                  : colors.outlineVariant,
                            ),
                          ),
                          child: Text(
                            effective ? '$enabledOrder' : '–',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: effective && enabledOrder == 1
                                  ? colors.secondary
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 6,
                            children: [
                              Text(
                                labels[kind.id] ?? kind.id,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w500,
                                  color: effective
                                      ? colors.onSurface
                                      : colors.onSurfaceVariant.withValues(
                                          alpha: .6,
                                        ),
                                ),
                              ),
                              if (effective && enabledOrder == 1)
                                const _TinyTag(
                                  label: '默认榜',
                                  highlighted: true,
                                ),
                            ],
                          ),
                        ),
                        _OrderStepperButtons(
                          keyPrefix: keyPrefix,
                          canMoveUp: index > 0,
                          canMoveDown: index < platform.kinds.length - 1,
                          compact: compact,
                          small: true,
                          onMoveUp: () => onMoveKind(kind.id, -1),
                          onMoveDown: () => onMoveKind(kind.id, 1),
                        ),
                        const SizedBox(width: 4),
                        Transform.scale(
                          scale: 0.82,
                          child: Switch(
                            key: ValueKey('toggle-$keyPrefix'),
                            value: kind.enabled,
                            onChanged: (value) {
                              mobileHapticSelection();
                              onToggleKind(kind.id, value);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// 基础原子交互控件
// =============================================================================

class _DragHandle extends StatelessWidget {
  const _DragHandle({
    super.key,
    required this.index,
    required this.compact,
    this.small = false,
  });

  final int index;
  final bool compact;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final size = small ? (compact ? 30.0 : 26.0) : (compact ? 34.0 : 28.0);
    return ReorderableDragStartListener(
      index: index,
      child: Tooltip(
        message: '拖动排序',
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: Icon(
                PhosphorIconsRegular.dotsSixVertical,
                size: small ? 16 : 18,
                color: colors.onSurfaceVariant.withValues(alpha: .72),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OrderIconBadge extends StatelessWidget {
  const _OrderIconBadge({
    required this.icon,
    required this.enabled,
    required this.order,
    required this.compact,
  });

  final IconData icon;
  final bool enabled;
  final int? order;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isFirst = order == 1;
    final boxSize = compact ? 38.0 : 36.0;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        AnimatedContainer(
          duration: desktopMotion,
          width: boxSize,
          height: boxSize,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: enabled
                ? (isFirst
                      ? colors.secondaryContainer
                      : context.musicSoftSurface)
                : colors.surfaceContainerHighest.withValues(alpha: .55),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: enabled
                  ? (isFirst
                        ? colors.secondary.withValues(alpha: .4)
                        : colors.outlineVariant)
                  : colors.outlineVariant.withValues(alpha: .6),
            ),
          ),
          child: Icon(
            icon,
            size: 18,
            color: enabled
                ? (isFirst ? colors.secondary : colors.onSurface)
                : colors.onSurfaceVariant.withValues(alpha: .55),
          ),
        ),
        if (order != null)
          Positioned(
            right: -4,
            top: -4,
            child: Container(
              constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isFirst
                    ? colors.secondary
                    : colors.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: colors.surface, width: 1.5),
              ),
              child: Text(
                '$order',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                  color: isFirst ? colors.onSecondary : colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _OrderStepperButtons extends StatelessWidget {
  const _OrderStepperButtons({
    required this.keyPrefix,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.compact,
    this.small = false,
    required this.onMoveUp,
    required this.onMoveDown,
  });

  final String keyPrefix;
  final bool canMoveUp;
  final bool canMoveDown;
  final bool compact;
  final bool small;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final btnSize = small
        ? (compact ? 28.0 : 24.0)
        : (compact ? 30.0 : 26.0);
    final iconSize = small ? 13.0 : 14.0;

    Widget buildBtn({
      required Key key,
      required String tooltip,
      required IconData icon,
      required bool enabled,
      required VoidCallback onTap,
    }) {
      return Tooltip(
        message: tooltip,
        child: InkWell(
          key: key,
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: btnSize,
            height: btnSize,
            child: Icon(
              icon,
              size: iconSize,
              color: enabled
                  ? colors.onSurfaceVariant
                  : colors.onSurfaceVariant.withValues(alpha: .28),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: context.musicSoftSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          buildBtn(
            key: ValueKey('move-up-$keyPrefix'),
            tooltip: '上移一位',
            icon: PhosphorIconsRegular.arrowUp,
            enabled: canMoveUp,
            onTap: onMoveUp,
          ),
          Container(width: 1, height: btnSize * 0.55, color: colors.outlineVariant),
          buildBtn(
            key: ValueKey('move-down-$keyPrefix'),
            tooltip: '下移一位',
            icon: PhosphorIconsRegular.arrowDown,
            enabled: canMoveDown,
            onTap: onMoveDown,
          ),
        ],
      ),
    );
  }
}

class _TinyTag extends StatelessWidget {
  const _TinyTag({required this.label, required this.highlighted});

  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: highlighted
            ? colors.secondaryContainer
            : colors.surfaceContainerHighest.withValues(alpha: .75),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: highlighted
              ? colors.secondary.withValues(alpha: .32)
              : colors.outlineVariant,
        ),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: highlighted ? colors.secondary : colors.onSurfaceVariant,
          height: 1.2,
        ),
      ),
    );
  }
}
