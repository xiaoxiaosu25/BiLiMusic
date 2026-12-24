import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../app_version.dart';
import '../data/search_policy.dart';
import '../data/settings.dart';
import 'actions.dart';
import 'discovery_settings.dart';
import 'lyrics_settings_dialog.dart';
import 'settings_widgets.dart';
import 'sync_dialog.dart';
import 'theme.dart';
import 'welcome_settings.dart';
import 'widgets.dart';

typedef _SettingsGroup = ({String id, String label, IconData icon, int tier});

Future<void> openDiscoverySettingsPage(
  BuildContext context,
  AppState app, {
  String tab = 'charts',
}) async {
  app.discoverySettingsTab = tab == 'playlists' ? 'playlists' : 'charts';
  if (isDesktopPlatform) {
    app.openDiscoverySettings(tab: tab);
    return;
  }
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      settings: const RouteSettings(name: '/settings/discovery'),
      builder: (_) => _MobileSettingsSubpage(
        pageKey: const ValueKey('settings-subpage-discovery'),
        title: '榜单与歌单',
        externalListenables: [app, app.settingsView],
        builder: (context, errorSink, _) => [
          DiscoverySettingsPanel(app: app, compact: true, errorSink: errorSink),
        ],
      ),
    ),
  );
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.app, required this.actions});

  final AppState app;
  final MusicActions actions;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const List<_SettingsGroup> groups = [
    (
      id: 'bilibili',
      label: 'B站与来源',
      icon: PhosphorIconsRegular.television,
      tier: 0,
    ),
    (
      id: 'discovery',
      label: '榜单与歌单',
      icon: PhosphorIconsRegular.slidersHorizontal,
      tier: 0,
    ),
    (
      id: 'playback',
      label: '播放与音质',
      icon: PhosphorIconsRegular.playCircle,
      tier: 0,
    ),
    (
      id: 'desktop-lyrics',
      label: '歌词设置',
      icon: PhosphorIconsRegular.musicNotes,
      tier: 0,
    ),
    (
      id: 'appearance',
      label: '外观与主题',
      icon: PhosphorIconsRegular.palette,
      tier: 1,
    ),
    (
      id: 'welcome',
      label: '启动欢迎页',
      icon: PhosphorIconsRegular.sparkle,
      tier: 1,
    ),
    (
      id: 'local-data',
      label: '备份与本地资料',
      icon: PhosphorIconsRegular.hardDrives,
      tier: 2,
    ),
    (id: 'about', label: '关于与诊断', icon: PhosphorIconsRegular.info, tier: 2),
  ];

  static const _resumeThresholdPresets = [0, 5, 10, 30, 60, 120, 300];

  static const _artworkStyleLabels = {
    'record': '唱片',
    'square': '方形封面',
    'circle': '圆形封面',
    'wave': '音波',
    'halo': '音环',
  };

  static const _qualityShortLabels = {
    AudioQuality.automatic: '自动',
    AudioQuality.compatible: '兼容',
    AudioQuality.dataSaver: '省流量',
  };

  static const _themeModeShortLabels = {
    'system': '跟随系统',
    'light': '白天',
    'dark': '黑夜',
  };

  static const _tierLabels = {0: '核心服务与听歌', 1: '界面与体验', 2: '数据与系统'};

  static String _normalizeSection(String raw) {
    final mapped = switch (raw) {
      'account' || 'sources' || 'search' => 'bilibili',
      'diagnostics' => 'about',
      _ => raw,
    };
    return groups.any((g) => g.id == mapped) ? mapped : 'bilibili';
  }

  late String section;
  final Map<String, ScrollController> scrolls = {
    for (final group in groups) group.id: ScrollController(),
  };
  final ValueNotifier<double?> _resumeThresholdDraft = ValueNotifier<double?>(
    null,
  );
  final ValueNotifier<String?> _error = ValueNotifier<String?>(null);
  late bool _keepWelcomePanel;

  AppState get app => widget.app;
  MusicActions get actions => widget.actions;

  @override
  void initState() {
    super.initState();
    section = _normalizeSection(app.browseView('settings').tab);
    _keepWelcomePanel = section == 'welcome';
    app.ensureLyricsScriptLoaded();
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final desired = _normalizeSection(app.browseView('settings').tab);
    if (desired != section) {
      section = desired;
      _keepWelcomePanel |= section == 'welcome';
    }
  }

  @override
  void dispose() {
    _resumeThresholdDraft.dispose();
    _error.dispose();
    for (final scroll in scrolls.values) {
      scroll.dispose();
    }
    super.dispose();
  }

  void set(String key, Object? value, {ValueNotifier<String?>? errorSink}) {
    final target = errorSink ?? _error;
    try {
      app.setPreference(key, value);
      target.value = null;
    } catch (issue) {
      target.value = readableError(issue);
    }
  }

  void _setSearchFlag(
    String field,
    bool value, {
    ValueNotifier<String?>? errorSink,
  }) {
    final target = errorSink ?? _error;
    try {
      final json = app.searchConfig.toJson()..[field] = value;
      app.setPreference('searchConfig', SearchConfig.fromJson(json).toJson());
      if (app.searchShowAllOverride != null) {
        app.searchShowAllOverride = null;
        app.searchChanged(modalOnly: true);
      }
      target.value = null;
    } catch (issue) {
      target.value = readableError(issue);
    }
  }

  Future<void> _copyText(String value, String notice) async {
    await Clipboard.setData(ClipboardData(text: value));
    mobileHapticSelection();
    actions.message(notice);
  }

  Future<void> _openMobileCategory(BuildContext context, _SettingsGroup group) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: RouteSettings(name: '/settings/${group.id}'),
        builder: (_) => _MobileSettingsSubpage(
          pageKey: ValueKey('settings-subpage-${group.id}'),
          title: group.label,
          externalListenables: [
            app,
            app.settingsView,
            if (group.id == 'desktop-lyrics') app.lyricsView,
            if (group.id == 'playback') app.playback,
          ],
          builder: (context, errorSink, resumeDraft) => _panelChildren(
            context,
            group.id,
            compact: true,
            errorSink: errorSink,
            resumeDraft: resumeDraft,
          ),
        ),
      ),
    );
  }

  Widget _panelHeader(String title, String description) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(description, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );

  static String _welcomeBackgroundLabel(String background) =>
      switch (background) {
        'custom' => '自定义图片',
        'plain' => '纯色',
        _ => '内置背景',
      };

  static String _resumeThresholdLabel(int seconds) {
    if (seconds == 0) return '0 秒（任意位置）';
    if (seconds < 60) return '$seconds 秒';
    final minutes = seconds ~/ 60;
    final rem = seconds % 60;
    return rem == 0
        ? '$minutes 分钟（$seconds 秒）'
        : '$minutes 分 $rem 秒（$seconds 秒）';
  }

  static String _resumePresetLabel(int seconds) =>
      seconds >= 60 && seconds % 60 == 0 ? '${seconds ~/ 60} 分钟' : '$seconds 秒';

  void _commitResumeThreshold(
    int seconds, {
    bool haptic = false,
    ValueNotifier<String?>? errorSink,
    ValueNotifier<double?>? resumeDraft,
  }) {
    final clamped = seconds.clamp(
      minResumePlaybackThresholdSeconds,
      maxResumePlaybackThresholdSeconds,
    );
    if (haptic) mobileHapticSelection();
    final draft = resumeDraft ?? _resumeThresholdDraft;
    if (draft.value != null) {
      draft.value = null;
    }
    set('resumePlaybackThresholdSeconds', clamped, errorSink: errorSink);
  }

  // ---------------------------------------------------------------------------
  // 顶部 · B站账号 Hero 卡片
  // ---------------------------------------------------------------------------
  Widget _buildAccountCard({
    required List<Map<String, dynamic>> links,
    required bool compact,
  }) {
    final account = app.account;
    return SettingsAccountCard(
      key: const ValueKey('settings-account-card'),
      name: account?.name,
      accountId: account?.id,
      avatarUrl: account?.avatar,
      syncLinkCount: account == null
          ? 0
          : links.where((link) => link['accountId'] == account.id).length,
      error: app.accountError,
      verifying: app.accountVerifying,
      onRetry: app.accountError == null
          ? null
          : () => app.checkAccount(keepAccountOnFailure: account != null),
      compact: compact,
      onTap: actions.account,
    );
  }

  // ---------------------------------------------------------------------------
  // 1. B站与来源（收藏夹、搜索与字段筛选、来源状态）
  // ---------------------------------------------------------------------------
  List<Widget> _buildBilibiliSections(
    BuildContext context, {
    required bool compact,
    ValueNotifier<String?>? errorSink,
  }) {
    final links = app.library.syncLinks();
    final loggedIn = app.account != null;
    final config = app.searchConfig;
    final preferredCount = app.library
        .preference<List<dynamic>>('searchPreferred', [])
        .length;
    final rulesSummary = preferredCount > 0
        ? '排除词 ${config.exclude.length} · 优先 $preferredCount'
        : '排除词 ${config.exclude.length} 项';

    final syncChildren = <Widget>[
      SettingsNavRow(
        key: const ValueKey('settings-sync'),
        icon: PhosphorIconsRegular.arrowsClockwise,
        title: '管理收藏夹关联',
        subtitle: '按确切 BV／cid 关联 B站收藏夹到本地歌单',
        value: links.isEmpty ? '未关联' : '已关联 ${links.length} 个',
        valueHighlighted: links.isNotEmpty,
        onTap: () => showSyncDialog(context, app),
      ),
      for (final link in links)
        SettingsNavRow(
          icon: PhosphorIconsRegular.linkSimple,
          title: '${link['folderTitle'] ?? '待核对的新收藏夹'}',
          subtitle: '账号 ${link['accountId']}',
          value: syncStateLabel(link['state'] as String? ?? 'review'),
          onTap: () => showSyncDialog(context, app),
        ),
      if (loggedIn)
        SettingsNavRow(
          icon: PhosphorIconsRegular.folderOpen,
          title: '浏览 B站收藏夹',
          subtitle: '查看并直接导入当前账号的远端收藏夹内容',
          onTap: actions.remoteFavorites,
        )
      else
        SettingsNavRow(
          icon: PhosphorIconsRegular.qrCode,
          title: '扫码登录以读取远端收藏夹',
          subtitle: '登录后可浏览并同步当前 B站账号的全部收藏夹',
          value: '未登录',
          onTap: actions.account,
        ),
    ];

    final searchChildren = <Widget>[
      SettingsToggleRow(
        key: const ValueKey('settings-search-filter-default'),
        title: '搜索默认开启筛选',
        subtitle: '按分区、版本策略与排除词过滤非音乐视频',
        value: config.filterByDefault,
        onChanged: (v) =>
            _setSearchFlag('filterByDefault', v, errorSink: errorSink),
      ),
      SettingsToggleRow(
        key: const ValueKey('settings-search-strict-match'),
        title: '自动选歌核对歌名和歌手',
        subtitle: '榜单和目录自动匹配时校验曲名、歌手与时长',
        value: config.strictMatch,
        onChanged: (v) =>
            _setSearchFlag('strictMatch', v, errorSink: errorSink),
      ),
      SettingsNavRow(
        key: const ValueKey('settings-tab-search'),
        icon: PhosphorIconsRegular.slidersHorizontal,
        title: '字段筛选与自动选歌规则',
        subtitle: '精细配置音乐分区、版本策略、排除词与优先匹配结果',
        value: rulesSummary,
        onTap: actions.preferences,
      ),
    ];

    final sourceRow = SettingsNavRow(
      key: const ValueKey('settings-bilibili-source'),
      icon: PhosphorIconsRegular.television,
      title: 'B站',
      subtitle: '视频、分 P、作者、合集和收藏夹',
      value: '已启用',
      trailingIcon: PhosphorIconsFill.checkCircle,
      trailingColor: Theme.of(context).colorScheme.secondary,
    );

    return [
      if (!compact)
        _panelHeader('B站与来源', '统一管理 B站收藏夹同步、搜索与字段筛选规则，以及当前启用的音乐来源。'),
      SettingsSection(
        title: '收藏夹与同步',
        subtitle: '远端新增与删除先预览再确认，远端删除会保留独立的本地成员。',
        topSpacing: compact ? 4 : 0,
        children: syncChildren,
      ),
      SettingsSection(
        title: '搜索与字段配置',
        subtitle: '控制搜索筛选、音乐分区、版本策略、排除词与自动选歌核对。',
        children: searchChildren,
      ),
      SettingsSection(title: '音乐来源', children: [sourceRow]),
    ];
  }

  // ---------------------------------------------------------------------------
  // 2. 播放与音质
  // ---------------------------------------------------------------------------
  List<Widget> _buildPlaybackSections(
    BuildContext context, {
    required bool compact,
    ValueNotifier<String?>? errorSink,
    ValueNotifier<double?>? resumeDraft,
  }) {
    final draft = resumeDraft ?? _resumeThresholdDraft;
    final savedCount = app.playback.resumePositionCount;
    final enabled = app.resumePlaybackEnabled;
    final seconds =
        (draft.value ?? app.resumePlaybackThresholdSeconds.toDouble())
            .round()
            .clamp(
              minResumePlaybackThresholdSeconds,
              maxResumePlaybackThresholdSeconds,
            );
    final isDesktop =
        Platform.isWindows || Platform.isMacOS || Platform.isLinux;

    final qualityChoiceRow = SettingsChoiceRow<AudioQuality>(
      icon: PhosphorIconsRegular.waveform,
      title: '默认音质偏好',
      subtitle: '用于后续新播放的曲目，不打断当前正在播的音轨',
      labels: _qualityShortLabels,
      selected: app.playback.quality,
      itemKey: (q) => ValueKey('settings-quality-${q.name}'),
      onSelected: (value) => app.playback.setQuality(value),
    );

    final currentTrackRow = SettingsNavRow(
      key: const ValueKey('settings-quality-entry'),
      icon: PhosphorIconsRegular.sliders,
      title: '音质与当前音轨',
      subtitle: app.playback.committed?.track?.label ?? '查看当前曲可用音轨与解码规格',
      value: compact ? null : (app.playback.committed?.track?.label ?? '兼容音轨'),
      onTap: actions.quality,
    );

    final resumeSwitchRow = SettingsToggleRow(
      key: const ValueKey('settings-resume-playback'),
      title: '开启断点续播',
      subtitle: compact
          ? '切歌或重启后从上次位置继续播放'
          : '切歌或重新打开应用后，从上次停下的位置继续播放；已播完的曲目自动从头开始。',
      value: enabled,
      onChanged: (v) => set('resumePlaybackEnabled', v, errorSink: errorSink),
    );

    final resumeSlider = SettingsSliderBlock(
      title: '断点续播位置阈值',
      valueLabel: _resumeThresholdLabel(seconds),
      valueKey: const ValueKey('settings-resume-threshold-value'),
      sliderKey: const ValueKey('settings-resume-threshold'),
      value: seconds.toDouble(),
      min: minResumePlaybackThresholdSeconds.toDouble(),
      max: maxResumePlaybackThresholdSeconds.toDouble(),
      divisions:
          (maxResumePlaybackThresholdSeconds -
              minResumePlaybackThresholdSeconds) ~/
          5,
      enabled: enabled,
      onChanged: (v) => draft.value = v,
      onChangeEnd: (v) => _commitResumeThreshold(
        v.round(),
        haptic: compact,
        errorSink: errorSink,
        resumeDraft: draft,
      ),
      decrementKey: const ValueKey('settings-resume-threshold-dec'),
      incrementKey: const ValueKey('settings-resume-threshold-inc'),
      decrementTooltip: '减少 1 秒',
      incrementTooltip: '增加 1 秒',
      onDecrement: enabled && seconds > minResumePlaybackThresholdSeconds
          ? () => _commitResumeThreshold(
              seconds - 1,
              haptic: compact,
              errorSink: errorSink,
              resumeDraft: draft,
            )
          : null,
      onIncrement: enabled && seconds < maxResumePlaybackThresholdSeconds
          ? () => _commitResumeThreshold(
              seconds + 1,
              haptic: compact,
              errorSink: errorSink,
              resumeDraft: draft,
            )
          : null,
      presets: [
        for (final preset in _resumeThresholdPresets)
          (
            key: ValueKey('settings-resume-threshold-$preset'),
            label: _resumePresetLabel(preset),
            selected: seconds == preset,
            onTap: () => _commitResumeThreshold(
              preset,
              haptic: compact,
              errorSink: errorSink,
              resumeDraft: draft,
            ),
          ),
      ],
      helperText:
          '曲目已播放时间达到或超过此位置（且未接近结尾）时，下次切回或重启应用将从上次位置继续播放；设为 0 秒时任意已播位置均可续播。',
    );

    final clearResumeRow = SettingsActionRow(
      icon: PhosphorIconsRegular.clockCounterClockwise,
      title: '已保存的播放进度',
      subtitle: savedCount == 0 ? '当前没有已保存的曲目播放进度' : '已记录 $savedCount 首曲目的播放进度',
      actions: [
        SettingsRowButton(
          key: const ValueKey('settings-resume-clear'),
          label: '清除已保存进度',
          onPressed: savedCount == 0
              ? null
              : () {
                  mobileHapticSelection();
                  app.clearResumePositions();
                  actions.message('已清除所有断点续播进度');
                },
        ),
      ],
    );

    final closeToTrayRow = SettingsToggleRow(
      key: const ValueKey('settings-close-to-tray'),
      icon: PhosphorIconsRegular.appWindow,
      title: '关闭窗口后留在托盘',
      subtitle: '关闭窗口默认退出；最小化继续播放。开启后关闭主窗口将继续在托盘后台播放。',
      value: app.closeToTray,
      onChanged: (v) => set('closeToTray', v, errorSink: errorSink),
    );

    return [
      if (!compact) _panelHeader('播放与音质', '控制音质偏好、断点续播恢复以及桌面后台运行行为。'),
      SettingsSection(
        title: '音质与音轨',
        topSpacing: compact ? 4 : 0,
        children: [qualityChoiceRow, currentTrackRow],
      ),
      SettingsSection(
        title: '断点续播',
        children: [resumeSwitchRow, resumeSlider, clearResumeRow],
      ),
      if (isDesktop)
        SettingsSection(title: '后台与窗口', children: [closeToTrayRow]),
    ];
  }

  // ---------------------------------------------------------------------------
  // 3. 歌词设置
  // ---------------------------------------------------------------------------
  List<Widget> _buildLyricsSections(
    BuildContext context, {
    required bool compact,
    ValueNotifier<String?>? errorSink,
  }) {
    final previewBlock = Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: LyricsStylePreviewCard(app: app),
    );

    final translationRow = SettingsToggleRow(
      title: '显示歌词翻译',
      value: app.showTranslation,
      onChanged: (v) => set('showTranslation', v, errorSink: errorSink),
    );

    final fontSizeSlider = SettingsSliderBlock(
      title: '播放页字号',
      valueLabel: '${app.lyricsFontSize.round()} px',
      sliderKey: const ValueKey('settings-lyrics-size'),
      value: app.lyricsFontSize,
      min: 20,
      max: 40,
      divisions: 20,
      onChanged: app.previewFontSize,
      onChangeEnd: (v) {
        mobileHapticSelection();
        set('lyricsFontSize', v, errorSink: errorSink);
      },
    );

    final scriptRow = SettingsChoiceRow<String>(
      title: '简繁转换',
      labels: lyricsScriptLabels,
      selected: app.lyricsScript,
      onSelected: (v) => set('lyricsScript', v, errorSink: errorSink),
    );

    final alignmentRow = SettingsChoiceRow<String>(
      title: '歌词对齐',
      labels: const {'left': '左对齐', 'center': '居中'},
      icons: const {
        'left': PhosphorIconsRegular.textAlignLeft,
        'center': PhosphorIconsRegular.textAlignCenter,
      },
      selected: app.lyricsAlignment,
      onSelected: (v) => set('lyricsAlignment', v, errorSink: errorSink),
    );

    final karaokeRow = SettingsChoiceRow<String>(
      title: '逐字扫色',
      labels: lyricsKaraokeModeLabels,
      selected: app.lyricsKaraokeMode,
      onSelected: (v) => set('lyricsKaraokeMode', v, errorSink: errorSink),
    );

    final highlightRow = SettingsChoiceRow<String>(
      title: '高亮风格',
      labels: lyricsHighlightStyleLabels,
      selected: app.lyricsHighlightStyle,
      onSelected: (v) => set('lyricsHighlightStyle', v, errorSink: errorSink),
    );

    final motionRow = SettingsChoiceRow<String>(
      title: '动效与大小层次',
      labels: lyricsMotionStyleLabels,
      selected: app.lyricsMotionStyle,
      onSelected: (v) => set('lyricsMotionStyle', v, errorSink: errorSink),
    );

    final playerLyricsChildren = <Widget>[
      previewBlock,
      translationRow,
      fontSizeSlider,
      scriptRow,
      alignmentRow,
      karaokeRow,
      highlightRow,
      motionRow,
    ];

    final desktopLyricsChildren = <Widget>[
      SettingsToggleRow(
        title: '显示桌面歌词',
        subtitle: '在其他窗口上方悬浮显示歌词',
        value: app.floatingLyrics,
        onChanged: actions.onFloating == null
            ? null
            : (_) => actions.perform(actions.onFloating!),
      ),
      SettingsToggleRow(
        title: '双行显示',
        subtitle: '同时展示当前句与下一句或翻译',
        value: app.floatingDoubleLine,
        onChanged: (v) => set('floatingDoubleLine', v, errorSink: errorSink),
      ),
      SettingsNavRow(
        icon: PhosphorIconsRegular.palette,
        title: '颜色、字号与位置',
        subtitle: '自定义桌面歌词字号、高亮配色与长句滚动',
        value: '${app.floatingLyricsSize.round()} px',
        onTap: actions.floatingSettings,
      ),
      SettingsActionRow(
        icon: PhosphorIconsRegular.lockOpen,
        title: '锁定与位置维护',
        subtitle: '锁定后可从系统托盘或此处解锁恢复拖动',
        actions: [
          SettingsRowButton(
            label: '解锁桌面歌词',
            onPressed: actions.onUnlock == null
                ? null
                : () => actions.perform(actions.onUnlock!),
          ),
          SettingsRowButton(
            label: '重置位置',
            onPressed: actions.onReset == null
                ? null
                : () => actions.perform(actions.onReset!),
          ),
        ],
      ),
    ];

    return [
      if (!compact)
        _panelHeader(
          '歌词设置',
          Platform.isWindows
              ? '分别调整播放页歌词排版与悬浮桌面歌词显示。'
              : '调整播放页歌词的字号、翻译、特效与对齐方式。',
        ),
      SettingsSection(
        title: '播放页歌词',
        topSpacing: compact ? 4 : 0,
        children: playerLyricsChildren,
      ),
      if (Platform.isWindows)
        SettingsSection(
          title: '桌面歌词',
          subtitle: '悬浮显示在其他窗口上方，锁定后可从托盘或下方解锁。',
          children: desktopLyricsChildren,
        ),
    ];
  }

  // ---------------------------------------------------------------------------
  // 4. 外观与主题
  // ---------------------------------------------------------------------------
  List<Widget> _buildAppearanceSections(
    BuildContext context, {
    required bool compact,
    ValueNotifier<String?>? errorSink,
  }) {
    final mobileIcon = !isDesktopPlatform || compact;
    final currentPalette = musicPalettes.firstWhere(
      (p) => p.id == app.palette,
      orElse: () => musicPalettes.first,
    );
    final defaultArtworkStyle = AppState.normalizeArtworkStyle(
      app.artworkStyle,
    );
    final temporaryArtwork = app.hasTemporaryArtworkStyle;
    final isDesktop =
        Platform.isWindows || Platform.isMacOS || Platform.isLinux;

    final themeModeRow = SettingsChoiceRow<String>(
      title: '明暗模式',
      helperText: '系统使用深色，或本机时间为 18:00–次日 06:00 时，自动使用黑夜模式；其余时间使用白天模式。',
      labels: _themeModeShortLabels,
      icons: {
        'system': mobileIcon
            ? PhosphorIconsRegular.deviceMobile
            : PhosphorIconsRegular.desktop,
        'light': PhosphorIconsRegular.sun,
        'dark': PhosphorIconsRegular.moon,
      },
      selected: app.themeMode,
      itemKey: (value) => ValueKey('settings-theme-$value'),
      onSelected: (value) => set('themeMode', value, errorSink: errorSink),
    );

    final paletteBlock = Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '主题配色',
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  fontSize: compact ? 15 : 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(
                currentPalette.name,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 10),
          SettingsPaletteGrid(
            selectedId: app.palette,
            onSelect: (id) => set('palette', id, errorSink: errorSink),
          ),
        ],
      ),
    );

    final artworkRow = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsDropdownRow<String>(
          icon: PhosphorIconsRegular.disc,
          title: '默认封面样式',
          subtitle: compact
              ? null
              : Platform.isWindows
              ? '启动及新会话使用的样式；播放时点击封面可临时切换，不会改动这里。音波／音环优先实时采样当前进程播放音频，无信号或不可用时自动平滑回退到音乐律动。'
              : '启动及新会话使用的样式；播放时点击封面可临时切换，不会改动这里。支持黑胶唱片、方形/圆形封面以及随播放节奏起伏的音波与音环特效。',
          value: defaultArtworkStyle,
          options: _artworkStyleLabels,
          dropdownKey: ValueKey('settings-artwork-${app.artworkStyle}'),
          onChanged: (value) =>
              set('artworkStyle', value, errorSink: errorSink),
        ),
        if (temporaryArtwork)
          Padding(
            key: const ValueKey('settings-artwork-temporary'),
            padding: EdgeInsets.fromLTRB(compact ? 14 : 48, 0, 14, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Icon(
                  PhosphorIconsRegular.info,
                  size: 14,
                  color: Theme.of(context).colorScheme.secondary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '当前临时使用：${_artworkStyleLabels[app.currentArtworkStyle] ?? app.currentArtworkStyle}（重启后恢复默认）',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.secondary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  key: const ValueKey('settings-artwork-reset'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () {
                    mobileHapticSelection();
                    app.resetArtworkStyle();
                  },
                  child: const Text('恢复默认'),
                ),
              ],
            ),
          ),
      ],
    );

    final bottomRow = SettingsChoiceRow<String>(
      key: ValueKey('settings-bottom-${app.bottomStyle}'),
      icon: PhosphorIconsRegular.layout,
      title: '底部播放器',
      subtitle: '切换悬浮播放岛或贴底长条样式',
      labels: const {'island': '悬浮播放岛', 'bar': '底部长条'},
      selected: app.bottomStyle,
      onSelected: (value) => set('bottomStyle', value, errorSink: errorSink),
    );

    return [
      if (!compact) _panelHeader('外观与主题', '选择适合此刻的色彩基调、明暗模式与播放器视觉样式。'),
      SettingsSection(
        title: '主题与明暗',
        topSpacing: compact ? 4 : 0,
        children: [themeModeRow, paletteBlock],
      ),
      SettingsSection(
        title: '播放器外观',
        children: [artworkRow, if (isDesktop) bottomRow],
      ),
    ];
  }

  // ---------------------------------------------------------------------------
  // 5. 启动欢迎页（直接展开编辑器，零多余弹窗）
  // ---------------------------------------------------------------------------
  List<Widget> _buildWelcomeSections(
    BuildContext context, {
    required bool compact,
  }) {
    return [
      if (!compact) _panelHeader('启动欢迎页', '自定义应用启动时的欢迎背景、焦点构图、遮罩浓度以及欢迎页备份。'),
      WelcomeEditor(app: app, showHeader: false),
    ];
  }

  // ---------------------------------------------------------------------------
  // 6. 备份与本地资料
  // ---------------------------------------------------------------------------
  List<Widget> _buildLocalDataSections(
    BuildContext context, {
    required bool compact,
  }) {
    final backupRow = SettingsNavRow(
      key: const ValueKey('settings-backup'),
      icon: PhosphorIconsRegular.swap,
      title: '歌单 JSON 导入与导出',
      subtitle: compact ? '完整备份或导出旧歌库格式' : '完整备份包含关系、歌词、关注与偏好；也可导出旧歌库格式',
      onTap: actions.backups,
    );

    final songsRow = SettingsNavRow(
      icon: PhosphorIconsRegular.musicNotes,
      title: '歌曲资料整理与失效检查',
      subtitle: compact ? '管理多版本关联与检查失效来源' : '变更前查看收藏、成员、版本、队列及远端关联的影响',
      onTap: () {
        if (compact) Navigator.of(context).pop();
        app.navigate(AppPage.songs);
      },
    );

    final directoryRow = SettingsActionRow(
      icon: PhosphorIconsRegular.folderSimple,
      title: '资料目录',
      subtitle: app.dataDirectory,
      selectableSubtitle: true,
      actions: [
        SettingsRowButton(
          label: '复制路径',
          icon: PhosphorIconsRegular.copy,
          onPressed: () => _copyText(app.dataDirectory, '已复制资料目录路径'),
        ),
      ],
    );

    return [
      if (!compact) _panelHeader('备份与本地资料', '歌库、欢迎图与备份均保存在本机，随时可导入导出或整理校验。'),
      SettingsSection(
        title: '备份与整理',
        topSpacing: compact ? 4 : 0,
        children: [backupRow, songsRow],
      ),
      SettingsSection(title: '本地存储', children: [directoryRow]),
    ];
  }

  // ---------------------------------------------------------------------------
  // 7. 关于与诊断
  // ---------------------------------------------------------------------------
  Widget _diagnosticsContent(BuildContext context) {
    final copyPayload =
        'BiLiMusic $applicationVersion\n平台：${Platform.operatingSystem}\n资料目录：${app.dataDirectory}\n${app.capabilities.entries.map((e) => '${e.key}：${e.value}').join('\n')}';
    return SettingsCard(
      children: [
        const SettingsInfoRow(
          label: '应用版本',
          value: 'BiLiMusic $applicationVersion',
        ),
        const SettingsInfoRow(label: '音频与界面引擎', value: 'Flutter / media_kit'),
        SettingsInfoRow(label: '运行平台', value: Platform.operatingSystem),
        SettingsInfoRow(
          label: '资料目录',
          value: app.dataDirectory,
          selectable: true,
        ),
        for (final fact in app.capabilities.entries)
          SettingsInfoRow(label: fact.key, value: fact.value),
        SettingsActionRow(
          icon: PhosphorIconsRegular.copy,
          title: '诊断信息',
          subtitle: '用于反馈问题时附带本机环境摘要',
          actions: [
            SettingsRowButton(
              label: '复制运行信息',
              icon: PhosphorIconsRegular.copy,
              onPressed: () => _copyText(copyPayload, '已复制运行信息'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _aboutContent(BuildContext context) {
    final theme = Theme.of(context);
    return SettingsCard(
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.asset(
                  'assets/app_icon.png',
                  width: 44,
                  height: 44,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, _, _) => Icon(
                    PhosphorIconsRegular.musicNotes,
                    size: 32,
                    color: theme.colorScheme.secondary,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'BiLiMusic $applicationVersion',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 2),
                    Text('发现音乐，收藏喜欢的版本。', style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('视频与音频来自所选平台，资料和播放由本设备处理。来源的网络、地区和账号限制分别生效。'),
              const SizedBox(height: 10),
              const Text('请遵守来源平台规则与作品使用许可。公开来源可访问不代表拥有作品的分发权。'),
              const SizedBox(height: 12),
              Text(
                'Flutter / Dart · SQLite · media_kit / libmpv · Studio 公共包 · 系统字体 · Phosphor',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
        SettingsNavRow(
          icon: PhosphorIconsRegular.scroll,
          title: '开源许可',
          subtitle: '查看第三方开源组件许可证声明',
          onTap: () => showLicensePage(
            context: context,
            applicationName: 'BiLiMusic',
            applicationVersion: applicationVersion,
          ),
        ),
      ],
    );
  }

  List<Widget> _buildAboutSections(
    BuildContext context, {
    required bool compact,
  }) {
    return [
      if (!compact) _panelHeader('关于与诊断', '查看应用版本、本机运行环境、来源声明与开源许可。'),
      if (compact)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: _aboutContent(context),
        )
      else
        _aboutContent(context),
      const SizedBox(height: 20),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(
          '运行信息与诊断',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
      _diagnosticsContent(context),
    ];
  }

  // ---------------------------------------------------------------------------
  // 移动端一级入口摘要计算
  // ---------------------------------------------------------------------------
  String _discoverySummary() {
    final cfg = app.discoveryConfig;
    final chartPart = !cfg.chartsEnabled
        ? '榜单已关'
        : '榜单 ${cfg.enabledChartPlatforms.length}/${cfg.chartPlatforms.length}';
    final playlistPart = !cfg.playlistSquareEnabled
        ? '歌单已关'
        : '歌单 ${cfg.enabledPlaylistModeCount} 板块';
    return '$chartPart · $playlistPart';
  }

  String _bilibiliSummary(int linkCount) {
    final config = app.searchConfig;
    if (linkCount > 0) {
      return config.exclude.isEmpty
          ? '已关联 $linkCount 个'
          : '已关联 $linkCount 个 · 排除词 ${config.exclude.length}';
    }
    if (config.exclude.isNotEmpty) return '排除词 ${config.exclude.length} 项';
    return config.filterByDefault ? '筛选开启' : '未关联';
  }

  String _playbackSummary() {
    final quality = _qualityShortLabels[app.playback.quality] ?? '自动';
    final resume = app.resumePlaybackEnabled
        ? '续播 ${_resumePresetLabel(app.resumePlaybackThresholdSeconds)}'
        : '关闭续播';
    return '$quality · $resume';
  }

  String _lyricsSummary() {
    final script = lyricsScriptLabels[app.lyricsScript] ?? '原样';
    return '$script · ${app.lyricsFontSize.round()} px';
  }

  String _appearanceSummary() {
    final mode = _themeModeShortLabels[app.themeMode] ?? '跟随系统';
    final palette = musicPalettes.firstWhere(
      (p) => p.id == app.palette,
      orElse: () => musicPalettes.first,
    );
    return '$mode · ${palette.name}';
  }

  String _categorySubtitle(String id) => switch (id) {
    'bilibili' => '收藏夹同步、音乐来源与字段筛选规则',
    'discovery' => '开关与排序各平台榜单、子榜及歌单推荐板块',
    'playback' => '默认音质偏好、音轨规格与断点续播',
    'desktop-lyrics' =>
      Platform.isWindows && isDesktopPlatform
          ? '播放页歌词排版、简繁转换与桌面悬浮歌词'
          : '字号、翻译、简繁转换与对齐方式',
    'appearance' => '明暗模式、主题配色与播放页封面样式',
    'welcome' => '自定义欢迎背景与构图',
    'local-data' => '歌单 JSON 导入导出、资料整理与存储目录',
    'about' => '版本声明、开源许可与本机运行信息',
    _ => '',
  };

  String _categorySummary(String id, int linkCount) => switch (id) {
    'bilibili' => _bilibiliSummary(linkCount),
    'discovery' => _discoverySummary(),
    'playback' => _playbackSummary(),
    'desktop-lyrics' => _lyricsSummary(),
    'appearance' => _appearanceSummary(),
    'welcome' => _welcomeBackgroundLabel(app.welcome.background),
    'local-data' => '导入导出 · 整理',
    'about' => 'v$applicationVersion',
    _ => '',
  };

  // Mobile: a short index with a dedicated route for each category.
  Widget _buildMobileSettings(
    BuildContext context,
    ({double top, double scrollbarGutter}) insets,
    List<Map<String, dynamic>> links,
  ) => SingleChildScrollView(
    key: const PageStorageKey('settings-mobile-list'),
    padding: EdgeInsets.fromLTRB(0, insets.top + 8, insets.scrollbarGutter, 32),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildAccountCard(links: links, compact: true),
        for (final tier in _tierLabels.entries)
          SettingsSection(
            title: tier.value,
            topSpacing: tier.key == 0 ? 20 : 18,
            children: [
              for (final group in groups.where(
                (group) => group.tier == tier.key,
              ))
                SettingsCategoryTile(
                  key: ValueKey('settings-tab-${group.id}'),
                  icon: group.icon,
                  leading: group.id == 'welcome'
                      ? WelcomeMiniPreview(
                          settings: app.welcome,
                          width: 44,
                          height: 36,
                        )
                      : null,
                  title: group.label,
                  subtitle: _categorySubtitle(group.id),
                  summary: _categorySummary(group.id, links.length),
                  summaryHighlighted:
                      group.id == 'bilibili' && links.isNotEmpty,
                  onTap: () => _openMobileCategory(context, group),
                ),
            ],
          ),
      ],
    ),
  );

  // ---------------------------------------------------------------------------
  // Desktop shell (左侧顶部 B站账号卡 + 3 梯队 7 导航项 + 右侧二级面板)
  // ---------------------------------------------------------------------------
  Widget _buildDesktopNavigation(
    BuildContext context, {
    required bool wide,
    required List<Map<String, dynamic>> links,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final items = <Widget>[];
    int? previousTier;
    for (final group in groups) {
      if (wide && previousTier != group.tier) {
        if (previousTier != null) {
          items.add(const SizedBox(height: 10));
        }
        items.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
            child: Text(
              _tierLabels[group.tier] ?? '',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
        );
      }
      previousTier = group.tier;
      final selected = section == group.id;
      items.add(
        Padding(
          padding: EdgeInsets.only(bottom: wide ? 4 : 0, right: wide ? 0 : 6),
          child: Semantics(
            selected: selected,
            inMutuallyExclusiveGroup: true,
            child: TextButton(
              key: ValueKey('settings-tab-${group.id}'),
              style: desktopSelectionStyle(context, selected: selected)
                  .copyWith(
                    alignment: wide ? Alignment.centerLeft : Alignment.center,
                    minimumSize: WidgetStatePropertyAll(
                      Size(wide ? 212 : 0, 40),
                    ),
                    padding: const WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                  ),
              onPressed: () => setState(() {
                section = group.id;
                app.browseView('settings').tab = section;
                _keepWelcomePanel |= section == 'welcome';
                _error.value = null;
              }),
              child: Row(
                mainAxisSize: wide ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  Icon(group.icon, size: 18),
                  const SizedBox(width: 10),
                  if (wide)
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            group.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            _categorySummary(group.id, links.length),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Text(group.label),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (wide) {
      return SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildAccountCard(links: links, compact: false),
            const SizedBox(height: 14),
            ...items,
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildAccountCard(links: links, compact: true),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(mainAxisSize: MainAxisSize.min, children: items),
        ),
      ],
    );
  }

  List<Widget> _buildDiscoverySections(
    BuildContext context, {
    required bool compact,
    ValueNotifier<String?>? errorSink,
  }) => [
    if (!compact)
      _panelHeader('榜单与歌单管理', '自定义音乐榜单与歌单广场的启停状态、平台顺序、各子榜以及推荐热门精品等板块顺序。'),
    DiscoverySettingsPanel(
      app: app,
      compact: compact,
      errorSink: errorSink ?? _error,
    ),
  ];

  List<Widget> _panelChildren(
    BuildContext context,
    String id, {
    required bool compact,
    ValueNotifier<String?>? errorSink,
    ValueNotifier<double?>? resumeDraft,
  }) => switch (id) {
    'bilibili' => _buildBilibiliSections(
      context,
      compact: compact,
      errorSink: errorSink,
    ),
    'discovery' => _buildDiscoverySections(
      context,
      compact: compact,
      errorSink: errorSink,
    ),
    'playback' => _buildPlaybackSections(
      context,
      compact: compact,
      errorSink: errorSink,
      resumeDraft: resumeDraft,
    ),
    'desktop-lyrics' => _buildLyricsSections(
      context,
      compact: compact,
      errorSink: errorSink,
    ),
    'appearance' => _buildAppearanceSections(
      context,
      compact: compact,
      errorSink: errorSink,
    ),
    'welcome' => _buildWelcomeSections(context, compact: compact),
    'local-data' => _buildLocalDataSections(context, compact: compact),
    'about' => _buildAboutSections(context, compact: compact),
    _ => throw StateError('Unknown settings category: $id'),
  };

  @override
  Widget build(BuildContext context) {
    final insets = MusicPageInsets.of(context);
    final mobile = !isDesktopPlatform;

    return ListenableBuilder(
      listenable: Listenable.merge([
        app,
        app.settingsView,
        app.lyricsView,
        app.playback,
        if (!mobile) ...[_resumeThresholdDraft, _error],
      ]),
      builder: (context, _) {
        final links = app.library.syncLinks();
        if (mobile) {
          return _buildMobileSettings(context, insets, links);
        }
        final error = _error.value;
        final activeIndex = groups.indexWhere((g) => g.id == section);
        return Padding(
          padding: EdgeInsets.only(top: insets.top),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (error != null)
                Padding(
                  padding: EdgeInsets.only(right: insets.scrollbarGutter),
                  child: ResourceNotice(busy: false, error: error),
                ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, size) {
                    final wide = size.maxWidth >= 820;
                    final navigation = _buildDesktopNavigation(
                      context,
                      wide: wide,
                      links: links,
                    );
                    final body = IndexedStack(
                      index: activeIndex < 0 ? 0 : activeIndex,
                      children: [
                        for (final group in groups)
                          if (group.id == section ||
                              (group.id == 'welcome' && _keepWelcomePanel))
                            ExcludeFocus(
                              excluding: group.id != section,
                              child: TickerMode(
                                enabled: group.id == section,
                                child: ListView(
                                  key: PageStorageKey(
                                    'settings-panel-${group.id}',
                                  ),
                                  controller: scrolls[group.id],
                                  padding: EdgeInsets.only(
                                    right: insets.scrollbarGutter,
                                    bottom: 40,
                                  ),
                                  children: [
                                    Align(
                                      alignment: Alignment.topLeft,
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 740,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: _panelChildren(
                                            context,
                                            group.id,
                                            compact: false,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          else
                            const SizedBox.shrink(),
                      ],
                    );
                    return Flex(
                      direction: wide ? Axis.horizontal : Axis.vertical,
                      crossAxisAlignment: wide
                          ? CrossAxisAlignment.start
                          : CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: wide ? 224 : null,
                          child: Padding(
                            padding: EdgeInsets.only(
                              right: wide ? 0 : insets.scrollbarGutter,
                            ),
                            child: navigation,
                          ),
                        ),
                        SizedBox(
                          width: wide ? 28 : null,
                          height: wide ? null : 16,
                        ),
                        Expanded(child: body),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MobileSettingsSubpage extends StatefulWidget {
  const _MobileSettingsSubpage({
    required this.pageKey,
    required this.title,
    required this.externalListenables,
    required this.builder,
  });

  final Key pageKey;
  final String title;
  final List<Listenable> externalListenables;
  final List<Widget> Function(
    BuildContext context,
    ValueNotifier<String?> errorSink,
    ValueNotifier<double?> resumeDraft,
  )
  builder;

  @override
  State<_MobileSettingsSubpage> createState() => _MobileSettingsSubpageState();
}

class _MobileSettingsSubpageState extends State<_MobileSettingsSubpage> {
  final ValueNotifier<String?> _error = ValueNotifier<String?>(null);
  final ValueNotifier<double?> _resumeThresholdDraft = ValueNotifier<double?>(
    null,
  );
  late final Listenable _listenable = Listenable.merge([
    ...widget.externalListenables,
    _error,
    _resumeThresholdDraft,
  ]);

  @override
  void dispose() {
    _resumeThresholdDraft.dispose();
    _error.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: widget.pageKey,
      appBar: AppBar(
        leading: IconButton(
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(PhosphorIconsRegular.arrowLeft, size: 22),
        ),
        title: Text(widget.title),
      ),
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: _listenable,
          builder: (context, _) {
            final error = _error.value;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
              children: [
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: ResourceNotice(busy: false, error: error),
                  ),
                ...widget.builder(context, _error, _resumeThresholdDraft),
              ],
            );
          },
        ),
      ),
    );
  }
}
