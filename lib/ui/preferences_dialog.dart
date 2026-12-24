import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/search_policy.dart';
import 'dialog_focus.dart';
import 'dialogs.dart';
import 'desktop_dropdown.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> showBrowsePreferences(BuildContext context, AppState app) =>
    isCompactScreen(context)
    ? Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _MobileBrowsePreferencesPage(app: app),
        ),
      )
    : showDialog<void>(
        context: context,
        builder: (_) => BrowsePreferencesDialog(app: app),
      );

List<String> _terms(String text) => text
    .split(RegExp(r'[\n,，、]'))
    .map((term) => term.trim())
    .where((term) => term.isNotEmpty)
    .toList();

const _searchRuleLabels = {
  SearchRule.allow: '允许自动匹配',
  SearchRule.requested: '明确搜索该版本时允许',
  SearchRule.manual: '仅手动选择',
};

const _searchRuleShortLabels = {
  SearchRule.allow: '自动匹配',
  SearchRule.requested: '搜索时允许',
  SearchRule.manual: '仅手动',
};

const _searchRuleSubtitles = {
  SearchRule.allow: '默认保留在搜索与自动选歌结果中',
  SearchRule.requested: '仅在搜索词包含该版本或分区时自动保留',
  SearchRule.manual: '默认过滤，需要时手动展开或选择',
};

class _MobileBrowsePreferencesPage extends StatefulWidget {
  const _MobileBrowsePreferencesPage({required this.app});

  final AppState app;

  @override
  State<_MobileBrowsePreferencesPage> createState() =>
      _MobileBrowsePreferencesPageState();
}

class _MobileBrowsePreferencesPageState
    extends State<_MobileBrowsePreferencesPage> {
  AppState get app => widget.app;
  late SearchConfig _config = app.searchConfig;
  final TextEditingController _excludeInput = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _excludeInput.dispose();
    super.dispose();
  }

  bool _persist(SearchConfig next) {
    try {
      if (next.exclude.length > 100) {
        throw const SourceException('invalid-input', '排除词最多 100 项');
      }
      app.setPreference('searchConfig', next.toJson());
      app.searchShowAllOverride = null;
      app.changed();
      setState(() {
        _config = next;
        _error = null;
      });
      return true;
    } catch (failure) {
      setState(() => _error = readableError(failure));
      return false;
    }
  }

  void _updateFlag(String field, bool value) {
    mobileHapticSelection();
    final json = _config.toJson()..[field] = value;
    _persist(SearchConfig.fromJson(json));
  }

  Future<void> _pickRule(
    String field,
    String key,
    String title,
    SearchRule current,
  ) async {
    final picked = await showMobilePickerSheet<SearchRule>(
      context,
      title: title,
      current: current,
      options: [
        for (final rule in SearchRule.values)
          (
            value: rule,
            label: _searchRuleLabels[rule]!,
            subtitle: _searchRuleSubtitles[rule],
          ),
      ],
    );
    if (picked == null || picked == current) return;
    mobileHapticSelection();
    final json = _config.toJson();
    (json[field] as Map)[key] = picked.name;
    _persist(SearchConfig.fromJson(json));
  }

  bool _addExcludeTerms() {
    final incoming = _terms(_excludeInput.text);
    if (incoming.isEmpty) {
      _excludeInput.clear();
      setState(() {});
      return true;
    }
    final merged = <String>[..._config.exclude];
    for (final term in incoming) {
      if (!merged.contains(term)) {
        merged.add(term);
      }
    }
    if (merged.length > 100) {
      setState(() => _error = '排除词最多 100 项');
      return false;
    }
    final ok = _persist(
      SearchConfig.fromJson(_config.toJson()..['exclude'] = merged),
    );
    if (ok) {
      mobileHapticSelection();
      _excludeInput.clear();
      setState(() {});
    }
    return ok;
  }

  void _removeExcludeTerm(String term) {
    mobileHapticSelection();
    final remaining = _config.exclude.where((item) => item != term).toList();
    _persist(SearchConfig.fromJson(_config.toJson()..['exclude'] = remaining));
  }

  Future<void> _handleBackWithPendingInput() async {
    final pending = _terms(_excludeInput.text);
    if (pending.isEmpty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final decision = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('有未添加的排除词'),
        content: Text('输入框中的「${pending.join('、')}」尚未添加到排除词列表。其他开关与策略已自动保存。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'discard'),
            child: const Text('直接返回'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, 'add'),
            child: const Text('添加并返回'),
          ),
        ],
      ),
    );
    if (!mounted || decision == null) return;
    if (decision == 'add') {
      if (!_addExcludeTerms()) return;
    } else {
      _excludeInput.clear();
    }
    if (mounted) Navigator.of(context).pop();
  }

  Widget _sectionCard(
    BuildContext context, {
    required String title,
    String? subtitle,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(subtitle, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
        Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: colors.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      ],
    );
  }

  Widget _ruleList(
    BuildContext context, {
    required Map<String, String> labels,
    required Map<String, SearchRule> selected,
    required String field,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final entries = labels.entries.toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, entry) in entries.indexed) ...[
          if (index > 0) const Divider(height: 1),
          Builder(
            builder: (context) {
              final current = selected[entry.key] ?? SearchRule.manual;
              return ListTile(
                key: ValueKey('search-rule-$field-${entry.key}-$current'),
                minTileHeight: 48,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 2,
                ),
                title: Text(entry.value),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: current == SearchRule.allow
                            ? colors.secondaryContainer
                            : context.musicSoftSurface,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: current == SearchRule.allow
                              ? colors.secondary.withValues(alpha: .4)
                              : colors.outlineVariant,
                        ),
                      ),
                      child: Text(
                        _searchRuleShortLabels[current]!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: current == SearchRule.allow
                              ? colors.secondary
                              : colors.onSurfaceVariant,
                          fontWeight: current == SearchRule.allow
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      PhosphorIconsRegular.caretRight,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
                onTap: () => _pickRule(field, entry.key, entry.value, current),
              );
            },
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final preferred = app.library.preference<List<dynamic>>(
      'searchPreferred',
      [],
    );
    final hasPendingInput = _excludeInput.text.trim().isNotEmpty;

    return PopScope<void>(
      canPop: !hasPendingInput,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBackWithPendingInput();
      },
      child: Scaffold(
        key: const ValueKey('mobile-preferences-page'),
        appBar: AppBar(
          title: const Text('搜索与自动选歌'),
          leading: IconButton(
            tooltip: '返回',
            style: desktopIconStyle(size: 48),
            onPressed: () {
              if (hasPendingInput) {
                _handleBackWithPendingInput();
              } else {
                Navigator.of(context).pop();
              }
            },
            icon: const Icon(PhosphorIconsRegular.arrowLeft, size: 22),
          ),
        ),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              Text(
                '保留 B站搜索顺序，只筛选结果。歌曲默认、歌单固定和本次明确版本优先；所有修改即时生效。',
                style: theme.textTheme.bodySmall,
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                ResourceNotice(busy: false, error: _error),
              ],
              _sectionCard(
                context,
                title: '基础筛选',
                child: Column(
                  children: [
                    SwitchListTile(
                      key: const ValueKey('search-filter-default'),
                      title: const Text('搜索默认开启筛选'),
                      subtitle: const Text('按下方分区、版本与排除词过滤杂项视频'),
                      value: _config.filterByDefault,
                      onChanged: (value) =>
                          _updateFlag('filterByDefault', value),
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      key: const ValueKey('search-strict-match'),
                      title: const Text('自动选歌核对歌名和歌手'),
                      subtitle: const Text('榜单和目录自动匹配时校验曲名、歌手与时长'),
                      value: _config.strictMatch,
                      onChanged: (value) => _updateFlag('strictMatch', value),
                    ),
                  ],
                ),
              ),
              _sectionCard(
                context,
                title: '搜索排除词（${_config.exclude.length}/100）',
                subtitle: '标题包含以下关键词的结果将被过滤，支持逗号一次添加多个',
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('search-exclude-input'),
                              controller: _excludeInput,
                              textInputAction: TextInputAction.done,
                              onChanged: (_) => setState(() => _error = null),
                              onSubmitted: (_) => _addExcludeTerms(),
                              decoration: const InputDecoration(
                                hintText: '输入排除词，例如：教程、翻唱',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            key: const ValueKey('search-exclude-add'),
                            style: mobilePillButtonStyle(
                              context,
                              filled: true,
                              height: 48,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                            ),
                            onPressed: _addExcludeTerms,
                            icon: const Icon(
                              PhosphorIconsRegular.plus,
                              size: 16,
                            ),
                            label: const Text('添加'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_config.exclude.isEmpty)
                        Text(
                          '暂无排除词',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final term in _config.exclude)
                              InputChip(
                                key: ValueKey('search-exclude-chip-$term'),
                                label: Text(term),
                                deleteButtonTooltipMessage: '删除 $term',
                                deleteIcon: const Icon(
                                  PhosphorIconsRegular.x,
                                  size: 15,
                                ),
                                onDeleted: () => _removeExcludeTerm(term),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              ExpansionTile(
                key: const ValueKey('search-partitions-tile'),
                title: const Text('音乐分区策略'),
                subtitle: Text(
                  '共 ${partitionLabels.length} 个分区 · 点击条目选择规则',
                  style: theme.textTheme.bodySmall,
                ),
                initiallyExpanded: true,
                childrenPadding: EdgeInsets.zero,
                children: [
                  const Divider(height: 1),
                  _ruleList(
                    context,
                    labels: partitionLabels,
                    selected: _config.partitions,
                    field: 'partitions',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ExpansionTile(
                key: const ValueKey('search-versions-tile'),
                title: const Text('版本策略'),
                subtitle: Text(
                  '共 ${versionLabels.length} 类版本 · 控制翻唱、现场与伴奏等',
                  style: theme.textTheme.bodySmall,
                ),
                childrenPadding: EdgeInsets.zero,
                children: [
                  const Divider(height: 1),
                  _ruleList(
                    context,
                    labels: versionLabels,
                    selected: _config.versions,
                    field: 'versions',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ExpansionTile(
                key: const ValueKey('search-preferred-tile'),
                title: const Text('自动匹配的优先结果'),
                subtitle: Text(
                  preferred.isEmpty
                      ? '暂无手动指定的优先结果'
                      : '已指定 ${preferred.length} 条优先结果',
                  style: theme.textTheme.bodySmall,
                ),
                childrenPadding: EdgeInsets.zero,
                children: [
                  const Divider(height: 1),
                  if (preferred.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        '在搜索结果中选择「优先匹配此结果」后，会显示在这里。',
                        style: theme.textTheme.bodySmall,
                      ),
                    )
                  else
                    for (final (index, raw) in preferred.indexed) ...[
                      if (index > 0) const Divider(height: 1),
                      ListTile(
                        minTileHeight: 52,
                        title: Text((raw as Map)['title'] as String),
                        subtitle: Text(
                          (raw['entry'] as Map)['title'] as String,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          tooltip: '取消指定版本',
                          style: desktopIconStyle(size: 48),
                          icon: const Icon(
                            PhosphorIconsRegular.trash,
                            size: 18,
                          ),
                          onPressed: () {
                            mobileHapticSelection();
                            app.clearPreferred(raw['key'] as String);
                            setState(() {});
                          },
                        ),
                      ),
                    ],
                ],
              ),
              const SizedBox(height: 16),
              Text(
                '「显示全部」只改变展示；批量播放与加入歌单始终采用已读且符合筛选的结果。',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class BrowsePreferencesDialog extends StatefulWidget {
  const BrowsePreferencesDialog({super.key, required this.app});
  final AppState app;
  @override
  State<BrowsePreferencesDialog> createState() =>
      _BrowsePreferencesDialogState();
}

class _BrowsePreferencesDialogState extends State<BrowsePreferencesDialog> {
  AppState get app => widget.app;
  late final searchExclude = TextEditingController(
    text: app.searchConfig.exclude.join('\n'),
  );
  late SearchConfig searchConfig = app.searchConfig;
  String? error, status;

  @override
  void dispose() {
    searchExclude.dispose();
    super.dispose();
  }

  void save() {
    try {
      final exclude = _terms(searchExclude.text);
      if (exclude.length > 100) {
        throw const SourceException('invalid-input', '排除词最多 100 项');
      }
      app.setPreference(
        'searchConfig',
        searchConfig.toJson()..['exclude'] = exclude,
      );
      app.searchShowAllOverride = null;
      app.changed();
      setState(() {
        status = '搜索偏好已保存。';
        error = null;
      });
    } catch (failure) {
      setState(() => error = readableError(failure));
    }
  }

  Widget textInput(
    String label,
    TextEditingController controller,
    String key, {
    int lines = 3,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextField(
      key: ValueKey(key),
      controller: controller,
      minLines: lines,
      maxLines: lines,
      onChanged: (_) => setState(() => status = error = null),
      decoration: InputDecoration(labelText: label, alignLabelWithHint: true),
    ),
  );
  Widget ruleGroup(
    Map<String, String> labels,
    Map<String, SearchRule> selected,
    String field,
  ) => LayoutBuilder(
    builder: (context, box) => Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        for (final entry in labels.entries)
          SizedBox(
            width: box.maxWidth < 600 ? box.maxWidth : (box.maxWidth - 12) / 2,
            child: DesktopDropdownFormField<SearchRule>(
              key: ValueKey(
                'search-rule-$field-${entry.key}-${selected[entry.key]}',
              ),
              initialValue: selected[entry.key],
              isExpanded: true,
              decoration: InputDecoration(
                labelText: entry.value,
                isDense: true,
              ),
              items: const [
                DropdownMenuItem(
                  value: SearchRule.allow,
                  child: Text('允许自动匹配'),
                ),
                DropdownMenuItem(
                  value: SearchRule.requested,
                  child: Text('明确搜索该版本时允许'),
                ),
                DropdownMenuItem(
                  value: SearchRule.manual,
                  child: Text('仅手动选择'),
                ),
              ],
              onChanged: (value) {
                final json = searchConfig.toJson();
                (json[field] as Map)[entry.key] = value!.name;
                setState(() {
                  searchConfig = SearchConfig.fromJson(json);
                  status = null;
                });
              },
            ),
          ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final compact = isCompactScreen(context);
    final touchStyle = compactTouchButtonStyle(context);
    final excludeCount = _terms(searchExclude.text).length;
    final preferred = app.library.preference<List<dynamic>>(
      'searchPreferred',
      [],
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: MusicDialog(
        title: '搜索与自动选歌',
        width: 960,
        height: 790,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView(
                children: [
                  const Text('保留 B站搜索顺序，只筛选结果。歌曲默认、歌单固定和本次明确版本优先。'),
                  CheckboxListTile(
                    contentPadding: compact ? EdgeInsets.zero : null,
                    title: const Text('搜索默认开启筛选'),
                    value: searchConfig.filterByDefault,
                    controlAffinity: ListTileControlAffinity.leading,
                    onChanged: (value) => setState(
                      () => searchConfig = SearchConfig.fromJson(
                        searchConfig.toJson()..['filterByDefault'] = value,
                      ),
                    ),
                  ),
                  CheckboxListTile(
                    contentPadding: compact ? EdgeInsets.zero : null,
                    title: const Text('自动选歌核对歌名和歌手'),
                    value: searchConfig.strictMatch,
                    controlAffinity: ListTileControlAffinity.leading,
                    onChanged: (value) => setState(
                      () => searchConfig = SearchConfig.fromJson(
                        searchConfig.toJson()..['strictMatch'] = value,
                      ),
                    ),
                  ),
                  ExpansionTile(
                    title: const Text('音乐分区策略'),
                    subtitle: Text('共 ${partitionLabels.length} 个分区'),
                    initiallyExpanded: true,
                    children: [
                      ruleGroup(
                        partitionLabels,
                        searchConfig.partitions,
                        'partitions',
                      ),
                    ],
                  ),
                  ExpansionTile(
                    title: const Text('版本策略'),
                    subtitle: Text('共 ${versionLabels.length} 类版本'),
                    children: [
                      ruleGroup(
                        versionLabels,
                        searchConfig.versions,
                        'versions',
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  textInput(
                    '搜索排除词（每行一个 · $excludeCount/100）',
                    searchExclude,
                    'search-exclude',
                  ),
                  const Text('「显示全部」只改变展示；批量播放与加入歌单始终采用已读且符合筛选的结果。'),
                  ExpansionTile(
                    title: const Text('自动匹配的优先结果'),
                    subtitle: Text(
                      preferred.isEmpty
                          ? '暂无手动指定'
                          : '已指定 ${preferred.length} 项',
                    ),
                    children: [
                      if (preferred.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '暂无手动指定的优先结果。在搜索结果中选择「优先匹配此结果」后，会显示在这里。',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        )
                      else
                        for (final raw in preferred)
                          ListTile(
                            title: Text((raw as Map)['title'] as String),
                            subtitle: Text(
                              (raw['entry'] as Map)['title'] as String,
                            ),
                            trailing: IconButton(
                              tooltip: '取消指定版本',
                              icon: const Icon(
                                PhosphorIconsRegular.trash,
                                size: 18,
                              ),
                              onPressed: () {
                                app.clearPreferred(raw['key'] as String);
                                setState(() {});
                              },
                            ),
                          ),
                    ],
                  ),
                ],
              ),
            ),
            ResourceNotice(busy: false, error: error, message: status),
          ],
        ),
        footer: Wrap(
          alignment: WrapAlignment.end,
          spacing: 12,
          runSpacing: 8,
          children: [
            TextButton(
              style: touchStyle,
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('完成'),
            ),
            FilledButton(
              key: const ValueKey('preference-save'),
              onPressed: save,
              child: const Text('保存搜索偏好'),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showPreferResult(
  BuildContext context,
  AppState app,
  MediaEntry entry, {
  String? title,
}) => showMusicSheetOrDialog<void>(
  context,
  (_) => _PreferResultDialog(app: app, entry: entry, title: title ?? app.query),
);

class _PreferResultDialog extends StatefulWidget {
  const _PreferResultDialog({
    required this.app,
    required this.entry,
    required this.title,
  });
  final AppState app;
  final MediaEntry entry;
  final String title;
  @override
  State<_PreferResultDialog> createState() => _PreferResultDialogState();
}

class _PreferResultDialogState extends State<_PreferResultDialog> {
  late final title = TextEditingController(text: widget.title);
  final artists = TextEditingController(), work = CancelToken();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    work.cancel();
    title.dispose();
    artists.dispose();
    super.dispose();
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.app.preferSearchResult(
        widget.entry,
        title.text,
        artists: _terms(artists.text),
        cancelToken: work,
      );
      if (mounted && !work.isCancelled) Navigator.of(context).pop();
    } catch (failure) {
      if (mounted) setState(() => error = readableError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => MusicDialog(
    title: '优先匹配此结果',
    width: 600,
    height: 440,
    mobileSheet: true,
    body: ListView(
      shrinkWrap: true,
      children: [
        Text(
          widget.entry.title,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 20),
        TextField(
          key: const ValueKey('preferred-title'),
          readOnly: busy,
          controller: title,
          decoration: const InputDecoration(labelText: '适用歌名／搜索词'),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: artists,
          readOnly: busy,
          decoration: const InputDecoration(labelText: '歌手（可选，以逗号分隔）'),
        ),
        const SizedBox(height: 20),
        Text(
          '${widget.entry.ref.cid == null ? '多 P 视频采用第一 P。' : '保存 cid ${widget.entry.ref.cid}。'}只填歌名会影响不同歌手的同名歌曲。填写歌手可缩小范围。歌曲默认和歌单固定版本继续优先，可在搜索设置中取消指定。',
        ),
        ResourceNotice(busy: busy, error: error),
      ],
    ),
    footer: FilledButton(
      key: const ValueKey('preferred-save'),
      onPressed: busy ? null : save,
      child: const Text('保存匹配偏好'),
    ),
  );
}
