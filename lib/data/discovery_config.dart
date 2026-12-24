import 'chart_discovery.dart';
import 'models.dart';

const defaultChartPlatformOrder = <String>[
  'netease',
  'qq',
  'apple',
  'tme',
  'soda',
  'shazam',
];

const chartPlatformLabels = <String, String>{
  'netease': '网易云',
  'qq': 'QQ 音乐',
  'apple': 'Apple Music',
  'tme': '腾讯由你榜',
  'soda': '汽水音乐',
  'shazam': 'Shazam',
};

const defaultPlaylistProviderOrder = <String>['all', 'netease', 'qq'];

const playlistProviderLabels = <String, String>{
  'all': '全部',
  'netease': '网易云',
  'qq': 'QQ 音乐',
};

const playlistProviderFullLabels = <String, String>{
  'all': '全部平台',
  'netease': '网易云音乐',
  'qq': 'QQ 音乐',
};

const defaultPlaylistModeOrder = <String>[
  'random',
  'recommend',
  'hot',
  'highquality',
  'new',
  'bookmarked',
];

const playlistModeLabels = <String, String>{
  'random': '随机推荐',
  'recommend': '官方推荐',
  'hot': '热门',
  'highquality': '精品',
  'new': '最新',
  'bookmarked': '已收藏',
};

const playlistModeDescriptions = <String, String>{
  'random': '从本地歌单缓存池中按权重随机抽选一批',
  'recommend': '各平台精选与编辑推荐歌单',
  'hot': '按热度与播放量排序的歌单',
  'highquality': '网易云音乐专属高质量精品歌单',
  'new': 'QQ 音乐最新上架与更新歌单',
  'bookmarked': '已收藏到本机的外部歌单',
};

const playlistModeScopeHint = <String, String>{
  'highquality': '网易云',
  'new': 'QQ 音乐',
};

bool playlistModeSupportedForProvider(
  String mode,
  String provider, {
  required Iterable<String> enabledRealProviders,
}) {
  final real = enabledRealProviders.toSet();
  return switch (mode) {
    'highquality' =>
      (provider == 'netease' && real.contains('netease')) ||
          (provider == 'all' && real.contains('netease')),
    'new' => provider == 'qq' && real.contains('qq'),
    'random' || 'recommend' || 'hot' || 'bookmarked' =>
      provider == 'all' ? real.isNotEmpty : real.contains(provider),
    _ => false,
  };
}

class DiscoveryItemConfig {
  const DiscoveryItemConfig({required this.id, this.enabled = true});

  final String id;
  final bool enabled;

  DiscoveryItemConfig copyWith({bool? enabled}) =>
      DiscoveryItemConfig(id: id, enabled: enabled ?? this.enabled);

  Map<String, dynamic> toJson() => {'id': id, 'enabled': enabled};

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DiscoveryItemConfig &&
          id == other.id &&
          enabled == other.enabled;

  @override
  int get hashCode => Object.hash(id, enabled);
}

class ChartPlatformConfig {
  const ChartPlatformConfig({
    required this.id,
    this.enabled = true,
    required this.kinds,
  });

  final String id;
  final bool enabled;
  final List<DiscoveryItemConfig> kinds;

  List<String> get enabledKindIds => [
    for (final kind in kinds)
      if (kind.enabled) kind.id,
  ];

  bool get effectivelyEnabled => enabled && enabledKindIds.isNotEmpty;

  ChartPlatformConfig copyWith({
    bool? enabled,
    List<DiscoveryItemConfig>? kinds,
  }) => ChartPlatformConfig(
    id: id,
    enabled: enabled ?? this.enabled,
    kinds: kinds == null ? this.kinds : List.unmodifiable(kinds),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'enabled': enabled,
    'kinds': [for (final kind in kinds) kind.toJson()],
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ChartPlatformConfig ||
        id != other.id ||
        enabled != other.enabled ||
        kinds.length != other.kinds.length) {
      return false;
    }
    for (var i = 0; i < kinds.length; i++) {
      if (kinds[i] != other.kinds[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(id, enabled, Object.hashAll(kinds));
}

class DiscoveryConfig {
  DiscoveryConfig({
    this.chartsEnabled = true,
    this.chartDiscoveryEnabled = true,
    required List<ChartPlatformConfig> chartPlatforms,
    this.playlistSquareEnabled = true,
    required List<DiscoveryItemConfig> playlistProviders,
    required List<DiscoveryItemConfig> playlistModes,
  }) : chartPlatforms = List.unmodifiable(chartPlatforms),
       playlistProviders = List.unmodifiable(playlistProviders),
       playlistModes = List.unmodifiable(playlistModes);

  factory DiscoveryConfig.defaults() => DiscoveryConfig(
    chartsEnabled: true,
    chartDiscoveryEnabled: true,
    chartPlatforms: _defaultChartPlatforms(),
    playlistSquareEnabled: true,
    playlistProviders: _defaultPlaylistProviders(),
    playlistModes: _defaultPlaylistModes(),
  );

  factory DiscoveryConfig.fromJson(Map<String, dynamic> json) {
    if (json.isEmpty) return DiscoveryConfig.defaults();
    final chartsEnabled = json['chartsEnabled'] is bool
        ? json['chartsEnabled'] as bool
        : true;
    final chartDiscoveryEnabled = json['chartDiscoveryEnabled'] is bool
        ? json['chartDiscoveryEnabled'] as bool
        : true;
    final playlistSquareEnabled = json['playlistSquareEnabled'] is bool
        ? json['playlistSquareEnabled'] as bool
        : true;
    return DiscoveryConfig(
      chartsEnabled: chartsEnabled,
      chartDiscoveryEnabled: chartDiscoveryEnabled,
      chartPlatforms: _normalizeChartPlatforms(json['chartPlatforms']),
      playlistSquareEnabled: playlistSquareEnabled,
      playlistProviders: _normalizeItems(
        json['playlistProviders'],
        defaultPlaylistProviderOrder,
      ),
      playlistModes: _normalizeItems(
        json['playlistModes'],
        defaultPlaylistModeOrder,
      ),
    );
  }

  final bool chartsEnabled;
  final bool chartDiscoveryEnabled;
  final List<ChartPlatformConfig> chartPlatforms;
  final bool playlistSquareEnabled;
  final List<DiscoveryItemConfig> playlistProviders;
  final List<DiscoveryItemConfig> playlistModes;

  static List<ChartPlatformConfig> _defaultChartPlatforms() => [
    for (final provider in defaultChartPlatformOrder)
      ChartPlatformConfig(
        id: provider,
        enabled: true,
        kinds: List.unmodifiable([
          for (final kind in chartChoices[provider]!.keys)
            DiscoveryItemConfig(id: kind, enabled: true),
        ]),
      ),
  ];

  static List<DiscoveryItemConfig> _defaultPlaylistProviders() => [
    for (final id in defaultPlaylistProviderOrder)
      DiscoveryItemConfig(id: id, enabled: true),
  ];

  static List<DiscoveryItemConfig> _defaultPlaylistModes() => [
    for (final id in defaultPlaylistModeOrder)
      DiscoveryItemConfig(id: id, enabled: true),
  ];

  static List<DiscoveryItemConfig> _normalizeItems(
    Object? raw,
    List<String> knownOrder,
  ) {
    final allowed = knownOrder.toSet();
    final result = <DiscoveryItemConfig>[];
    final seen = <String>{};
    if (raw is List) {
      for (final entry in raw) {
        if (entry is! Map) continue;
        final id = entry['id'];
        if (id is! String || !allowed.contains(id) || !seen.add(id)) continue;
        final enabled = entry['enabled'] is bool
            ? entry['enabled'] as bool
            : true;
        result.add(DiscoveryItemConfig(id: id, enabled: enabled));
      }
    }
    for (final id in knownOrder) {
      if (seen.add(id)) {
        result.add(DiscoveryItemConfig(id: id, enabled: true));
      }
    }
    return result;
  }

  static List<ChartPlatformConfig> _normalizeChartPlatforms(Object? raw) {
    final allowed = defaultChartPlatformOrder.toSet();
    final result = <ChartPlatformConfig>[];
    final seen = <String>{};
    if (raw is List) {
      for (final entry in raw) {
        if (entry is! Map) continue;
        final id = entry['id'];
        if (id is! String || !allowed.contains(id) || !seen.add(id)) continue;
        final knownKinds = chartChoices[id]!.keys.toList();
        final kinds = _normalizeItems(entry['kinds'], knownKinds);
        final rawEnabled = entry['enabled'] is bool
            ? entry['enabled'] as bool
            : true;
        result.add(
          ChartPlatformConfig(
            id: id,
            enabled: rawEnabled && kinds.any((k) => k.enabled),
            kinds: kinds,
          ),
        );
      }
    }
    for (final id in defaultChartPlatformOrder) {
      if (seen.add(id)) {
        result.add(
          ChartPlatformConfig(
            id: id,
            enabled: true,
            kinds: [
              for (final kind in chartChoices[id]!.keys)
                DiscoveryItemConfig(id: kind, enabled: true),
            ],
          ),
        );
      }
    }
    return result;
  }

  // ---- Charts queries ----

  List<ChartPlatformConfig> get enabledChartPlatforms => [
    for (final platform in chartPlatforms)
      if (platform.effectivelyEnabled) platform,
  ];

  List<String> get enabledChartPlatformIds => [
    for (final platform in enabledChartPlatforms) platform.id,
  ];

  Map<String, String> get enabledChartPlatformLabels => {
    for (final platform in enabledChartPlatforms)
      platform.id: chartPlatformLabels[platform.id] ?? platform.id,
  };

  Map<String, String> enabledChartKindsFor(String provider) {
    final platform = chartPlatforms
        .where((item) => item.id == provider)
        .firstOrNull;
    final labels = chartChoices[provider];
    if (platform == null || labels == null || !platform.effectivelyEnabled) {
      return const {};
    }
    return {
      for (final kind in platform.kinds)
        if (kind.enabled && labels.containsKey(kind.id))
          kind.id: labels[kind.id]!,
    };
  }

  int get totalChartKindCount =>
      chartPlatforms.fold(0, (sum, p) => sum + p.kinds.length);

  int get enabledChartKindCount => enabledChartPlatforms.fold(
    0,
    (sum, p) => sum + p.enabledKindIds.length,
  );

  bool get hasEnabledCharts => enabledChartPlatforms.isNotEmpty;

  bool get showDiscoverChartPicks =>
      chartDiscoveryEnabled && hasEnabledCharts;

  bool isChartEnabled(String provider, String kind) =>
      enabledChartKindsFor(provider).containsKey(kind);

  ({String provider, String kind})? get defaultChartSelection {
    final first = enabledChartPlatforms.firstOrNull;
    if (first == null) return null;
    final kind = first.enabledKindIds.firstOrNull;
    if (kind == null) return null;
    return (provider: first.id, kind: kind);
  }

  // ---- Playlist square queries ----

  List<String> get enabledRealPlaylistProviders => [
    for (final item in playlistProviders)
      if (item.enabled && item.id != 'all') item.id,
  ];

  List<String> get visiblePlaylistProviderIds {
    final real = enabledRealPlaylistProviders;
    if (real.isEmpty) return const [];
    return [
      for (final item in playlistProviders)
        if (item.enabled && (item.id == 'all' || real.contains(item.id)))
          item.id,
    ];
  }

  Map<String, String> get visiblePlaylistProviderLabels => {
    for (final id in visiblePlaylistProviderIds)
      id: playlistProviderLabels[id] ?? id,
  };

  List<String> visiblePlaylistModesFor(String provider) {
    final real = enabledRealPlaylistProviders;
    if (real.isEmpty) return const [];
    return [
      for (final item in playlistModes)
        if (item.enabled &&
            playlistModeSupportedForProvider(
              item.id,
              provider,
              enabledRealProviders: real,
            ))
          item.id,
    ];
  }

  Map<String, String> visiblePlaylistModeLabelsFor(String provider) => {
    for (final id in visiblePlaylistModesFor(provider))
      id: playlistModeLabels[id] ?? id,
  };

  String? get defaultPlaylistProvider {
    for (final id in visiblePlaylistProviderIds) {
      if (visiblePlaylistModesFor(id).isNotEmpty) return id;
    }
    return visiblePlaylistProviderIds.firstOrNull;
  }

  bool get hasAnyVisiblePlaylistMode => visiblePlaylistProviderIds.any(
    (id) => visiblePlaylistModesFor(id).isNotEmpty,
  );

  bool get hasVisiblePlaylistSquare =>
      playlistSquareEnabled && visiblePlaylistProviderIds.isNotEmpty;

  int get enabledPlaylistModeCount =>
      playlistModes.where((item) => item.enabled).length;

  // ---- Reset detection ----

  bool get isChartsDefault {
    final defaults = DiscoveryConfig.defaults();
    if (chartsEnabled != defaults.chartsEnabled ||
        chartDiscoveryEnabled != defaults.chartDiscoveryEnabled ||
        chartPlatforms.length != defaults.chartPlatforms.length) {
      return false;
    }
    for (var i = 0; i < chartPlatforms.length; i++) {
      if (chartPlatforms[i] != defaults.chartPlatforms[i]) return false;
    }
    return true;
  }

  bool get isPlaylistSquareDefault {
    final defaults = DiscoveryConfig.defaults();
    if (playlistSquareEnabled != defaults.playlistSquareEnabled ||
        playlistProviders.length != defaults.playlistProviders.length ||
        playlistModes.length != defaults.playlistModes.length) {
      return false;
    }
    for (var i = 0; i < playlistProviders.length; i++) {
      if (playlistProviders[i] != defaults.playlistProviders[i]) return false;
    }
    for (var i = 0; i < playlistModes.length; i++) {
      if (playlistModes[i] != defaults.playlistModes[i]) return false;
    }
    return true;
  }

  bool get isDefault => isChartsDefault && isPlaylistSquareDefault;

  // ---- Immutable mutators ----

  DiscoveryConfig copyWith({
    bool? chartsEnabled,
    bool? chartDiscoveryEnabled,
    List<ChartPlatformConfig>? chartPlatforms,
    bool? playlistSquareEnabled,
    List<DiscoveryItemConfig>? playlistProviders,
    List<DiscoveryItemConfig>? playlistModes,
  }) => DiscoveryConfig(
    chartsEnabled: chartsEnabled ?? this.chartsEnabled,
    chartDiscoveryEnabled: chartDiscoveryEnabled ?? this.chartDiscoveryEnabled,
    chartPlatforms: chartPlatforms ?? this.chartPlatforms,
    playlistSquareEnabled: playlistSquareEnabled ?? this.playlistSquareEnabled,
    playlistProviders: playlistProviders ?? this.playlistProviders,
    playlistModes: playlistModes ?? this.playlistModes,
  );

  DiscoveryConfig toggleChartPlatform(String id, bool enabled) => copyWith(
    chartPlatforms: [
      for (final platform in chartPlatforms)
        if (platform.id != id)
          platform
        else
          platform.copyWith(
            enabled: enabled,
            kinds: enabled && platform.enabledKindIds.isEmpty
                ? [
                    for (var i = 0; i < platform.kinds.length; i++)
                      platform.kinds[i].copyWith(enabled: i == 0),
                  ]
                : platform.kinds,
          ),
    ],
  );

  DiscoveryConfig reorderChartPlatforms(int oldIndex, int newIndex) => copyWith(
    chartPlatforms: _reorderList(chartPlatforms, oldIndex, newIndex),
  );

  DiscoveryConfig moveChartPlatform(String id, int delta) {
    final index = chartPlatforms.indexWhere((item) => item.id == id);
    if (index < 0) return this;
    final target = index + delta;
    if (target < 0 || target >= chartPlatforms.length) return this;
    return copyWith(chartPlatforms: _swapList(chartPlatforms, index, target));
  }

  DiscoveryConfig toggleChartKind(
    String platformId,
    String kindId,
    bool enabled,
  ) => copyWith(
    chartPlatforms: [
      for (final platform in chartPlatforms)
        if (platform.id != platformId)
          platform
        else
          () {
            final nextKinds = [
              for (final kind in platform.kinds)
                kind.id == kindId ? kind.copyWith(enabled: enabled) : kind,
            ];
            final anyEnabled = nextKinds.any((k) => k.enabled);
            return platform.copyWith(
              enabled: enabled ? true : (platform.enabled && anyEnabled),
              kinds: nextKinds,
            );
          }(),
    ],
  );

  DiscoveryConfig reorderChartKinds(
    String platformId,
    int oldIndex,
    int newIndex,
  ) => copyWith(
    chartPlatforms: [
      for (final platform in chartPlatforms)
        if (platform.id != platformId)
          platform
        else
          platform.copyWith(
            kinds: _reorderList(platform.kinds, oldIndex, newIndex),
          ),
    ],
  );

  DiscoveryConfig moveChartKind(String platformId, String kindId, int delta) =>
      copyWith(
        chartPlatforms: [
          for (final platform in chartPlatforms)
            if (platform.id != platformId)
              platform
            else
              () {
                final index = platform.kinds.indexWhere(
                  (item) => item.id == kindId,
                );
                final target = index + delta;
                if (index < 0 || target < 0 || target >= platform.kinds.length) {
                  return platform;
                }
                return platform.copyWith(
                  kinds: _swapList(platform.kinds, index, target),
                );
              }(),
        ],
      );

  DiscoveryConfig togglePlaylistProvider(String id, bool enabled) => copyWith(
    playlistProviders: [
      for (final item in playlistProviders)
        item.id == id ? item.copyWith(enabled: enabled) : item,
    ],
  );

  DiscoveryConfig reorderPlaylistProviders(int oldIndex, int newIndex) =>
      copyWith(
        playlistProviders: _reorderList(playlistProviders, oldIndex, newIndex),
      );

  DiscoveryConfig movePlaylistProvider(String id, int delta) {
    final index = playlistProviders.indexWhere((item) => item.id == id);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= playlistProviders.length) {
      return this;
    }
    return copyWith(
      playlistProviders: _swapList(playlistProviders, index, target),
    );
  }

  DiscoveryConfig togglePlaylistMode(String id, bool enabled) => copyWith(
    playlistModes: [
      for (final item in playlistModes)
        item.id == id ? item.copyWith(enabled: enabled) : item,
    ],
  );

  DiscoveryConfig reorderPlaylistModes(int oldIndex, int newIndex) => copyWith(
    playlistModes: _reorderList(playlistModes, oldIndex, newIndex),
  );

  DiscoveryConfig movePlaylistMode(String id, int delta) {
    final index = playlistModes.indexWhere((item) => item.id == id);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= playlistModes.length) {
      return this;
    }
    return copyWith(playlistModes: _swapList(playlistModes, index, target));
  }

  DiscoveryConfig resetCharts() => copyWith(
    chartsEnabled: true,
    chartDiscoveryEnabled: true,
    chartPlatforms: _defaultChartPlatforms(),
  );

  DiscoveryConfig resetPlaylistSquare() => copyWith(
    playlistSquareEnabled: true,
    playlistProviders: _defaultPlaylistProviders(),
    playlistModes: _defaultPlaylistModes(),
  );

  Map<String, dynamic> toJson() => {
    'version': 1,
    'chartsEnabled': chartsEnabled,
    'chartDiscoveryEnabled': chartDiscoveryEnabled,
    'chartPlatforms': [for (final platform in chartPlatforms) platform.toJson()],
    'playlistSquareEnabled': playlistSquareEnabled,
    'playlistProviders': [for (final item in playlistProviders) item.toJson()],
    'playlistModes': [for (final item in playlistModes) item.toJson()],
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! DiscoveryConfig ||
        chartsEnabled != other.chartsEnabled ||
        chartDiscoveryEnabled != other.chartDiscoveryEnabled ||
        playlistSquareEnabled != other.playlistSquareEnabled ||
        chartPlatforms.length != other.chartPlatforms.length ||
        playlistProviders.length != other.playlistProviders.length ||
        playlistModes.length != other.playlistModes.length) {
      return false;
    }
    for (var i = 0; i < chartPlatforms.length; i++) {
      if (chartPlatforms[i] != other.chartPlatforms[i]) return false;
    }
    for (var i = 0; i < playlistProviders.length; i++) {
      if (playlistProviders[i] != other.playlistProviders[i]) return false;
    }
    for (var i = 0; i < playlistModes.length; i++) {
      if (playlistModes[i] != other.playlistModes[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    chartsEnabled,
    chartDiscoveryEnabled,
    Object.hashAll(chartPlatforms),
    playlistSquareEnabled,
    Object.hashAll(playlistProviders),
    Object.hashAll(playlistModes),
  );
}

List<T> _reorderList<T>(List<T> source, int oldIndex, int newIndex) {
  if (oldIndex < 0 || oldIndex >= source.length) return source;
  final target = newIndex.clamp(0, source.length - 1);
  if (target == oldIndex) return source;
  final next = List<T>.of(source);
  final item = next.removeAt(oldIndex);
  next.insert(target, item);
  return next;
}

List<T> _swapList<T>(List<T> source, int a, int b) {
  final next = List<T>.of(source);
  final temp = next[a];
  next[a] = next[b];
  next[b] = temp;
  return next;
}

void validateDiscoveryConfig(Object? value) {
  if (value is! Map) {
    throw const LibraryException('榜单与歌单管理配置格式无效');
  }
  for (final key in [
    'chartsEnabled',
    'chartDiscoveryEnabled',
    'playlistSquareEnabled',
  ]) {
    if (value.containsKey(key) && value[key] is! bool) {
      throw const LibraryException('榜单与歌单开关设置值无效');
    }
  }
  void checkItems(Object? raw) {
    if (raw == null) return;
    if (raw is! List) {
      throw const LibraryException('榜单与歌单排序列表格式无效');
    }
    for (final entry in raw) {
      if (entry is! Map ||
          entry['id'] is! String ||
          (entry.containsKey('enabled') && entry['enabled'] is! bool)) {
        throw const LibraryException('榜单与歌单项配置无效');
      }
    }
  }

  checkItems(value['playlistProviders']);
  checkItems(value['playlistModes']);
  final rawPlatforms = value['chartPlatforms'];
  if (rawPlatforms != null) {
    if (rawPlatforms is! List) {
      throw const LibraryException('榜单平台配置格式无效');
    }
    for (final entry in rawPlatforms) {
      if (entry is! Map ||
          entry['id'] is! String ||
          (entry.containsKey('enabled') && entry['enabled'] is! bool)) {
        throw const LibraryException('榜单平台项配置无效');
      }
      checkItems(entry['kinds']);
    }
  }
}
