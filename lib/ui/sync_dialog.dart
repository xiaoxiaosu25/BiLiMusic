import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/favorite_sync.dart';
import '../data/library_store.dart';
import '../data/models.dart';
import '../data/sync_models.dart';
import 'dialogs.dart';
import 'desktop_dropdown.dart';
import 'theme.dart';
import 'widgets.dart';
import 'dialog_focus.dart';

String syncStateLabel(String value) => switch (value) {
  'ready' => '已核对',
  'paused' => '已暂停',
  'running' => '正在同步',
  'unknown' => '写入结果待核对',
  'conflict' => '需要处理冲突',
  _ => '等待预览与确认',
};
Future<void> showSyncDialog(
  BuildContext context,
  AppState app, {
  FavoriteSync? service,
}) => showDialogReturningFocus<void>(
  context,
  (_) => SyncDialog(app: app, service: service ?? app.favoriteSync),
);

class SyncDialog extends StatefulWidget {
  const SyncDialog({super.key, required this.app, required this.service});
  final AppState app;
  final FavoriteSync service;
  @override
  State<SyncDialog> createState() => _SyncDialogState();
}

class _SyncDialogState extends State<SyncDialog> {
  final title = TextEditingController();
  List<FavoriteFolder> folders = [];
  String? folderId;
  String targetId = 'system:favorites', direction = 'twoWay';
  bool private = true, busy = false;
  String? error, message;
  CancelToken? reading;
  AppState get app => widget.app;
  FavoriteSync get service => widget.service;
  @override
  void initState() {
    super.initState();
    service.monitoringSuspended++;
  }

  @override
  void dispose() {
    title.dispose();
    reading?.cancel();
    service.cancel();
    service.monitoringSuspended--;
    super.dispose();
  }

  Future<void> run(Future<void> Function() work) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      message = null;
    });
    try {
      await work();
    } catch (failure) {
      if (mounted) setState(() => error = readableError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> readFolders() => run(() async {
    final account = service.remote.accountId;
    if (account == null) {
      throw const SourceException('authentication', '请先使用账号入口扫码登录 B站');
    }
    final epoch = service.remote.generation, token = reading = CancelToken();
    await service.remote.verify(account, token);
    final next = await service.remote.folders(token);
    if (token.isCancelled || service.remote.generation != epoch || !mounted) {
      return;
    }
    setState(() {
      folders = next;
      if (!folders.any((f) => f.id == folderId)) {
        folderId = folders.firstOrNull?.id;
      }
    });
  });
  Future<void> preview(Map<String, dynamic> link) => run(() async {
    final plan = await service.preview(link);
    if (!mounted) return;
    await showDialogReturningFocus<void>(
      context,
      (_) => SyncPreviewDialog(app: app, service: service, initial: plan),
    );
    if (mounted) setState(() {});
  });
  Future<void> create() => run(() async {
    final name = title.text.trim();
    final account = service.remote.accountId;
    final accountGeneration = service.remote.generation;
    if (name.isEmpty || name.runes.length > 20) {
      throw const LibraryException('收藏夹名称应为 1–20 个字符');
    }
    final target = switch (targetId) {
      'system:favorites' => '关联本地「我的收藏」',
      'new' => '在本地新建空歌单「$name」并建立待核对关联',
      _ =>
        '关联本地歌单「${app.library.playlists().where((p) => p.id == targetId).firstOrNull?.name ?? targetId}」',
    };
    if (!await confirmAction(
      context,
      title: '在 B站新建这个收藏夹？',
      detail:
          '账号 $account\n名称「$name」 · ${private ? '私密' : '公开'}\n$target。B站仅新建一个空收藏夹，成员写入另行预览。',
      action: '新建收藏夹',
    )) {
      return;
    }
    if (account != service.remote.accountId ||
        accountGeneration != service.remote.generation) {
      throw const LibraryException('B站账号会话已变化，请重新预览新建操作');
    }
    final result = await service.createFolder(
      title: name,
      private: private,
      targetId: targetId,
      direction: direction,
    );
    if (mounted) setState(() => message = result.message);
  });
  Widget _mobileBadge(
    BuildContext context, {
    required IconData icon,
    required String label,
    Color? color,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = color ?? colors.onSurfaceVariant;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: accent.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: accent.withValues(alpha: .28)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: accent),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepsCard(BuildContext context, {required bool compact}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const steps = [
      ('1', '读取账号收藏夹', '拉取当前登录 B站账号的自建收藏夹列表'),
      ('2', '选定目标与方向', '指定本地歌单，并选择双向合并、仅拉取或仅推送'),
      ('3', '预览后再写入', '每次同步先展示具体增删差异，确认后才会生效'),
    ];
    Widget stepItem((String, String, String) step) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.secondary.withValues(alpha: .16),
            shape: BoxShape.circle,
          ),
          child: Text(
            step.$1,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.secondary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                step.$2,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(step.$3, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
    return Container(
      key: const ValueKey('sync-mobile-steps'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.musicSoftSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, step) in steps.indexed) ...[
                  stepItem(step),
                  if (index < steps.length - 1) const SizedBox(height: 10),
                ],
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, step) in steps.indexed) ...[
                  if (index > 0) const SizedBox(width: 16),
                  Expanded(child: stepItem(step)),
                ],
              ],
            ),
    );
  }

  Color _stateAccent(BuildContext context, String state) {
    final colors = Theme.of(context).colorScheme;
    return switch (state) {
      'ready' || 'running' => colors.secondary,
      'conflict' || 'unknown' => colors.error,
      _ => colors.onSurfaceVariant,
    };
  }

  @override
  Widget build(BuildContext context) {
    final links = app.library.syncLinks();
    final compact = isCompactScreen(context);
    final touchStyle = compactTouchButtonStyle(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final loggedIn = service.remote.accountId != null;
    final directionDescriptions = const {
      'twoWay': '首次合并两端内容，后续按预览结果双向同步。',
      'pull': '仅将 B站收藏夹内容同步到本地，不改写远端。',
      'push': '按本地歌单成员更新 B站收藏夹，写入前先预览。',
    };
    return MusicDialog(
      title: '收藏夹与本地歌单关联',
      width: 960,
      height: 780,
      body: ListView(
        children: [
          Wrap(
            key: const ValueKey('sync-mobile-status'),
            spacing: 8,
            runSpacing: 8,
            children: [
              _mobileBadge(
                context,
                icon: loggedIn
                    ? PhosphorIconsFill.checkCircle
                    : PhosphorIconsRegular.warningCircle,
                label: loggedIn
                    ? '已登录 · ${app.account?.name ?? 'B站账号'}'
                    : '未登录 B站',
                color: loggedIn ? colors.secondary : colors.error,
              ),
              _mobileBadge(
                context,
                icon: PhosphorIconsRegular.link,
                label: '${links.length} 个已关联',
              ),
            ],
          ),
          const SizedBox(height: 12),
          _stepsCard(context, compact: compact),
          if (!compact) ...[
            const SizedBox(height: 12),
            Text(
              '歌曲、版本、成员与远端资源分别保留身份。重复成员或多个 cid 可共同关联同一个 BV；固定版本和默认版本各自生效。',
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 16),
          ResourceNotice(
            busy: busy,
            error: error,
            message: message,
            cancel: () {
              reading?.cancel();
              service.cancel();
            },
          ),
          for (final link in links) ...[
            if (compact)
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                link['folderTitle'] as String? ?? '待核对的新收藏夹',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '账号 ${link['accountId']} · FID ${link['folderId'] ?? '待确认'}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        _mobileBadge(
                          context,
                          icon: PhosphorIconsRegular.arrowsClockwise,
                          label: syncStateLabel(
                            link['state'] as String? ?? 'review',
                          ),
                          color: _stateAccent(
                            context,
                            link['state'] as String? ?? 'review',
                          ),
                        ),
                      ],
                    ),
                    if (link['message'] != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        link['message'] as String,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                    if (service.observations[link['id']]
                        case final observed?) ...[
                      const SizedBox(height: 6),
                      Text(
                        '${syncStateLabel(observed['state'] as String)} · ${observed['message']} · 待确认远端变更 ${observed['remoteWrites'] ?? 0} 个',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (link['pending'] != null)
                          OutlinedButton(
                            key: ValueKey('sync-reconcile-${link['id']}'),
                            style: mobilePillButtonStyle(context),
                            onPressed: busy
                                ? null
                                : () => run(() async {
                                    final result = await service.reconcile(
                                      link['id'] as String,
                                    );
                                    if (mounted) {
                                      setState(() => message = result.message);
                                    }
                                  }),
                            child: const Text('核对上次写入'),
                          ),
                        if (link['creation'] != null)
                          OutlinedButton(
                            style: mobilePillButtonStyle(context),
                            onPressed: busy
                                ? null
                                : () => run(() async {
                                    final result = await service
                                        .recoverCreation(link['id'] as String);
                                    if (mounted) {
                                      setState(() => message = result.message);
                                    }
                                  }),
                            child: const Text('核对新建结果'),
                          ),
                        if (link['pending'] == null && link['creation'] == null)
                          FilledButton(
                            key: ValueKey('sync-preview-${link['id']}'),
                            style: mobilePillButtonStyle(context, filled: true),
                            onPressed: busy || link['state'] == 'paused'
                                ? null
                                : () => preview(link),
                            child: const Text('预览差异'),
                          ),
                        OutlinedButton(
                          style: mobilePillButtonStyle(context),
                          onPressed: busy
                              ? null
                              : () => run(() async {
                                  service.setPaused(
                                    link['id'] as String,
                                    link['state'] != 'paused',
                                  );
                                }),
                          child: Text(
                            link['state'] == 'paused' ? '恢复关联' : '暂停关联',
                          ),
                        ),
                        TextButton(
                          style: touchStyle,
                          onPressed: busy
                              ? null
                              : () => run(() async {
                                  if (!await confirmAction(
                                    context,
                                    title: '解除这个关联？',
                                    detail:
                                        '「${link['folderTitle']}」与本地歌单的关联将移除。本地成员、歌曲和 B站收藏夹原样保留。',
                                    action: '解除关联',
                                  )) {
                                    return;
                                  }
                                  service.unlink(link['id'] as String);
                                }),
                          child: const Text('解除关联'),
                        ),
                      ],
                    ),
                    for (final candidate
                        in ((link['creation'] as Map?)?['candidates']
                                    as List? ??
                                [])
                            .cast<Map>())
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              candidate['title'] as String? ?? '候选收藏夹',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              'FID ${candidate['id']}',
                              style: theme.textTheme.bodySmall,
                            ),
                            const SizedBox(height: 6),
                            OutlinedButton(
                              style: mobilePillButtonStyle(context),
                              onPressed: () => run(() async {
                                final result = await service.recoverCreation(
                                  link['id'] as String,
                                  selectedFolderId: candidate['id'] as String,
                                );
                                if (mounted) {
                                  setState(() => message = result.message);
                                }
                              }),
                              child: const Text('采用此结果'),
                            ),
                          ],
                        ),
                      ),
                    if (link['lastWrite'] != null)
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: const Text('最近一次真实结果核对'),
                        children: [
                          for (final outcome
                              in (((link['lastWrite'] as Map)['outcomes'])
                                      as List)
                                  .cast<Map>())
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '${outcome['add'] == true ? '新增' : '移除'} · ${outcome['title']}',
                              ),
                              subtitle: Text(
                                '${outcome['applied'] == true ? '已确认完成' : '已确认未完成'} · ${outcome['bvid']}',
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              )
            else ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(link['folderTitle'] as String? ?? '待核对的新收藏夹'),
                subtitle: Text(
                  '${syncStateLabel(link['state'] as String? ?? 'review')} · 账号 ${link['accountId']} · fid ${link['folderId'] ?? '待确认'}',
                ),
                trailing: _mobileBadge(
                  context,
                  icon: PhosphorIconsRegular.arrowsClockwise,
                  label: syncStateLabel(link['state'] as String? ?? 'review'),
                  color: _stateAccent(
                    context,
                    link['state'] as String? ?? 'review',
                  ),
                ),
              ),
              if (link['message'] != null)
                Text(
                  link['message'] as String,
                  style: theme.textTheme.bodySmall,
                ),
              if (service.observations[link['id']] case final observed?)
                Text(
                  '${syncStateLabel(observed['state'] as String)} · ${observed['message']} · 待确认远端变更 ${observed['remoteWrites'] ?? 0} 个',
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (link['pending'] != null)
                    OutlinedButton(
                      key: ValueKey('sync-reconcile-${link['id']}'),
                      onPressed: busy
                          ? null
                          : () => run(() async {
                              final result = await service.reconcile(
                                link['id'] as String,
                              );
                              if (mounted) {
                                setState(() => message = result.message);
                              }
                            }),
                      child: const Text('核对上次写入'),
                    ),
                  if (link['creation'] != null)
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => run(() async {
                              final result = await service.recoverCreation(
                                link['id'] as String,
                              );
                              if (mounted) {
                                setState(() => message = result.message);
                              }
                            }),
                      child: const Text('核对新建结果'),
                    ),
                  if (link['pending'] == null && link['creation'] == null)
                    FilledButton(
                      key: ValueKey('sync-preview-${link['id']}'),
                      onPressed: busy || link['state'] == 'paused'
                          ? null
                          : () => preview(link),
                      child: const Text('预览差异'),
                    ),
                  OutlinedButton(
                    onPressed: busy
                        ? null
                        : () => run(() async {
                            service.setPaused(
                              link['id'] as String,
                              link['state'] != 'paused',
                            );
                          }),
                    child: Text(link['state'] == 'paused' ? '恢复关联' : '暂停关联'),
                  ),
                  TextButton(
                    style: touchStyle,
                    onPressed: busy
                        ? null
                        : () => run(() async {
                            if (!await confirmAction(
                              context,
                              title: '解除这个关联？',
                              detail:
                                  '「${link['folderTitle']}」与本地歌单的关联将移除。本地成员、歌曲和 B站收藏夹原样保留。',
                              action: '解除关联',
                            )) {
                              return;
                            }
                            service.unlink(link['id'] as String);
                          }),
                    child: const Text('解除关联'),
                  ),
                ],
              ),
              for (final candidate
                  in ((link['creation'] as Map?)?['candidates'] as List? ?? [])
                      .cast<Map>())
                ListTile(
                  title: Text('${candidate['title']} · fid ${candidate['id']}'),
                  trailing: TextButton(
                    onPressed: () => run(() async {
                      final result = await service.recoverCreation(
                        link['id'] as String,
                        selectedFolderId: candidate['id'] as String,
                      );
                      if (mounted) setState(() => message = result.message);
                    }),
                    child: const Text('采用此结果'),
                  ),
                ),
              if (link['lastWrite'] != null)
                ExpansionTile(
                  title: const Text('最近一次真实结果核对'),
                  children: [
                    for (final outcome
                        in (((link['lastWrite'] as Map)['outcomes']) as List)
                            .cast<Map>())
                      ListTile(
                        title: Text(
                          '${outcome['add'] == true ? '新增' : '移除'} · ${outcome['title']}',
                        ),
                        subtitle: Text(
                          '${outcome['bvid']} · aid ${outcome['aid']} · ${outcome['applied'] == true ? '已确认完成' : '已确认未完成'}',
                        ),
                      ),
                  ],
                ),
              const Divider(),
              const SizedBox(height: 16),
            ],
          ],
          Text('建立新关联', style: theme.textTheme.titleLarge),
          const SizedBox(height: 12),
          if (!loggedIn)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                compact
                    ? '请先在设置中扫码登录 B站账号，再读取收藏夹。'
                    : '尚未登录。关闭此窗口后可从设置的 B站账号入口扫码；此处不会读取其它程序的凭据。',
                style: compact ? theme.textTheme.bodySmall : null,
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey('sync-read-folders'),
              style: compact ? mobilePillButtonStyle(context) : null,
              onPressed: busy ? null : readFolders,
              icon: const Icon(PhosphorIconsRegular.folder, size: 18),
              label: const Text('读取当前账号收藏夹'),
            ),
          ),
          const SizedBox(height: 16),
          if (compact) ...[
            Text('远端收藏夹', style: theme.textTheme.bodySmall),
            const SizedBox(height: 6),
            MobilePickerButton<String?>(
              key: ValueKey('sync-folder-$folderId'),
              title: '选择远端收藏夹',
              value: folderId,
              expand: true,
              enabled: !busy && folders.isNotEmpty,
              placeholder: folders.isEmpty ? '请先点击上方按钮读取收藏夹' : '选择远端收藏夹',
              options: [
                for (final f in folders)
                  (
                    value: f.id,
                    label: '${f.title} · ${f.count} 个视频',
                    subtitle: '${f.private ? '私密' : '公开'} · FID ${f.id}',
                  ),
              ],
              onSelected: (v) => setState(() => folderId = v),
            ),
            const SizedBox(height: 16),
            Text('本地目标', style: theme.textTheme.bodySmall),
            const SizedBox(height: 6),
            MobilePickerButton<String>(
              key: ValueKey('sync-target-$targetId'),
              title: '选择本地目标',
              value: targetId,
              expand: true,
              enabled: !busy,
              options: [
                (
                  value: 'system:favorites',
                  label: '我的收藏',
                  subtitle: '同步到本地收藏列表',
                ),
                for (final playlist in app.library.playlists())
                  (
                    value: playlist.id,
                    label: playlist.name,
                    subtitle: '${playlist.count} 首歌曲',
                  ),
                (
                  value: 'new',
                  label: '按收藏夹名称新建本地歌单',
                  subtitle: '自动创建同名本地歌单并关联',
                ),
              ],
              onSelected: (v) => setState(() => targetId = v),
            ),
            const SizedBox(height: 16),
            Text('同步方向', style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            MusicSegmentedTabs<String>(
              key: const ValueKey('sync-direction-group'),
              scrollable: isCompactScreen(context),
              labels: const {
                'twoWay': '双向合并',
                'pull': '仅拉取到本地',
                'push': '仅推送到 B站',
              },
              selected: direction,
              itemKey: (value) => ValueKey('sync-direction-$value'),
              onSelected: busy ? null : (value) => setState(() => direction = value),
            ),
            const SizedBox(height: 6),
            Text(
              directionDescriptions[direction]!,
              style: theme.textTheme.bodySmall,
            ),
          ] else ...[
            DesktopDropdownFormField<String>(
              key: ValueKey('sync-folder-$folderId'),
              initialValue: folderId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '远端收藏夹'),
              items: folders
                  .map(
                    (f) => DropdownMenuItem(
                      value: f.id,
                      child: Text(
                        '${f.title} · ${f.count} 个资源 · ${f.private ? '私密' : '公开'}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: busy ? null : (v) => setState(() => folderId = v),
            ),
            const SizedBox(height: 16),
            DesktopDropdownFormField<String>(
              key: ValueKey('sync-target-$targetId'),
              initialValue: targetId,
              decoration: const InputDecoration(labelText: '本地目标'),
              items: [
                const DropdownMenuItem(
                  value: 'system:favorites',
                  child: Text('我的收藏'),
                ),
                for (final playlist in app.library.playlists())
                  DropdownMenuItem(
                    value: playlist.id,
                    child: Text(playlist.name),
                  ),
                const DropdownMenuItem(
                  value: 'new',
                  child: Text('按收藏夹名称新建本地歌单'),
                ),
              ],
              onChanged: busy
                  ? null
                  : (v) => setState(() => targetId = v ?? targetId),
            ),
            const SizedBox(height: 16),
            DesktopDropdownFormField<String>(
              initialValue: direction,
              decoration: const InputDecoration(labelText: '同步方向'),
              items: const [
                DropdownMenuItem(value: 'twoWay', child: Text('双向关联 · 首次合并两端')),
                DropdownMenuItem(value: 'pull', child: Text('从 B站读取到本地')),
                DropdownMenuItem(value: 'push', child: Text('按本地成员更新 B站')),
              ],
              onChanged: busy
                  ? null
                  : (v) => setState(() => direction = v ?? direction),
            ),
          ],
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              key: const ValueKey('sync-new-preview'),
              style: compact
                  ? mobilePillButtonStyle(context, filled: true)
                  : null,
              onPressed: busy || folderId == null
                  ? null
                  : () {
                      try {
                        preview(
                          service.draft(
                            folders.firstWhere((f) => f.id == folderId),
                            targetId,
                            direction: direction,
                          ),
                        );
                      } catch (failure) {
                        setState(() => error = readableError(failure));
                      }
                    },
              child: const Text('预览新关联'),
            ),
          ),
          const SizedBox(height: 20),
          ExpansionTile(
            title: const Text('新建 B站收藏夹'),
            children: [
              TextField(
                key: const ValueKey('sync-create-title'),
                controller: title,
                maxLength: 20,
                decoration: const InputDecoration(labelText: '收藏夹名称'),
              ),
              SwitchListTile(
                contentPadding: compact ? EdgeInsets.zero : null,
                title: const Text('私密收藏夹'),
                value: private,
                onChanged: busy ? null : (v) => setState(() => private = v),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: busy || service.remote.accountId == null
                      ? null
                      : create,
                  child: const Text('预览并新建收藏夹'),
                ),
              ),
            ],
          ),
        ],
      ),
      footer: TextButton(
        style: touchStyle,
        onPressed: () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    );
  }
}

class SyncPreviewDialog extends StatefulWidget {
  const SyncPreviewDialog({
    super.key,
    required this.app,
    required this.service,
    required this.initial,
  });
  final AppState app;
  final FavoriteSync service;
  final SyncPreview initial;
  @override
  State<SyncPreviewDialog> createState() => _SyncPreviewDialogState();
}

class _SyncPreviewDialogState extends State<SyncPreviewDialog> {
  late SyncPreview preview = widget.initial;
  final choices = <String, String>{},
      parts = <String, String>{},
      resolutions = <String, String>{};
  bool busy = false, dirty = false;
  String? error, message;
  Future<void> run(Future<void> Function() work) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await work();
    } catch (failure) {
      if (mounted) setState(() => error = readableError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> update() => run(() async {
    final next = await widget.service.preview(
      widget.app.library.syncLink(
            (preview.plan['link'] as Map)['id'] as String,
          ) ??
          Map<String, dynamic>.from(preview.plan['link'] as Map),
      versionChoices: choices,
      remoteParts: parts,
      resolutions: resolutions,
    );
    if (mounted) {
      setState(() {
        preview = next;
        dirty = false;
        message = '影响预览已更新。';
      });
    }
  });
  Future<void> commit() => run(() async {
    final link = preview.plan['link'] as Map, operations = preview.operations;
    if (operations.isNotEmpty &&
        !await confirmAction(
          context,
          title: '确认写入 B站收藏夹？',
          detail:
              '账号 ${link['accountId']} · 收藏夹「${link['folderTitle']}」 · fid ${link['folderId']}\n新增 ${operations.where((o) => o['add'] == true).length}、移除 ${operations.where((o) => o['add'] == false).length} 个 BV 资源。\n${operations.take(8).map((o) => '${o['add'] == true ? '新增' : '移除'}「${o['title']}」 ${o['bvid']}（aid ${o['aid']}）').join('\n')}',
          action: '确认远端写入',
          danger: operations.any((o) => o['add'] == false),
        )) {
      return;
    }
    final result = await widget.service.commit(preview);
    if (mounted) {
      setState(() {
        message = result.message;
        dirty = true;
      });
    }
    widget.app.changed();
  });
  @override
  Widget build(BuildContext context) {
    final compact = isCompactScreen(context);
    final touchStyle = compactTouchButtonStyle(context);
    final plan = preview.plan, link = plan['link'] as Map;
    final projections = (plan['mappings'] as List).cast<Map>();
    final localMembers = (plan['localMembers'] as List? ?? []).cast<Map>();
    final byMember = {for (final m in projections) m['memberId']: m};
    return MusicDialog(
      title: '关联影响预览',
      width: 980,
      height: 780,
      body: ListView(
        children: [
          if (compact) ...[
            Text(
              '「${link['folderTitle']}」',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 2),
            Text(
              '账号 ${link['accountId']} · FID ${link['folderId']}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ] else
            Text(
              '账号 ${link['accountId']} · 「${link['folderTitle']}」 · fid ${link['folderId']}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          const SizedBox(height: 12),
          Text(
            '本地新增 ${preview.localAdds} 个成员，移除 ${preview.localRemoves} 个同步创建的成员；${preview.preservedMembers} 个独立成员保留并解除远端贡献。当前队列、人工歌名、默认版本与歌词原样保留。',
          ),
          const SizedBox(height: 20),
          Text(
            '远端资源变更 · ${preview.operations.length}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (preview.operations.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('本次没有远端写入。'),
            ),
          for (final op in preview.operations)
            ListTile(
              contentPadding: compact ? EdgeInsets.zero : null,
              leading: Icon(
                op['add'] == true
                    ? PhosphorIconsRegular.plus
                    : PhosphorIconsRegular.minus,
              ),
              title: Text(
                '${op['add'] == true ? '新增' : '移除'} · ${op['title']}',
              ),
              subtitle: Text('${op['bvid']} · aid ${op['aid']}'),
            ),
          for (final warning in preview.warnings)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                warning,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (preview.conflicts.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text('两端冲突', style: Theme.of(context).textTheme.titleMedium),
            for (final conflict in preview.conflicts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('${conflict['title']} · ${conflict['bvid']}'),
                    Text(
                      conflict['reason'] as String,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    if (compact)
                      MobilePickerButton<String?>(
                        key: ValueKey('sync-conflict-${conflict['bvid']}'),
                        title: '选择贡献处理方式',
                        value: resolutions[conflict['bvid']],
                        expand: true,
                        enabled: !busy,
                        placeholder: '选择贡献处理方式',
                        options: const [
                          (value: 'local', label: '保留本地并更新远端', subtitle: null),
                          (value: 'remote', label: '按远端结果解除贡献', subtitle: null),
                          (value: 'keep', label: '保留两端贡献', subtitle: null),
                        ],
                        onSelected: (v) {
                          if (v == null) return;
                          setState(() {
                            resolutions[conflict['bvid'] as String] = v;
                            dirty = true;
                          });
                        },
                      )
                    else
                      DesktopDropdownFormField<String>(
                        key: ValueKey('sync-conflict-${conflict['bvid']}'),
                        initialValue: resolutions[conflict['bvid']],
                        hint: const Text('选择贡献处理方式'),
                        items: const [
                          DropdownMenuItem(
                            value: 'local',
                            child: Text('保留本地并更新远端'),
                          ),
                          DropdownMenuItem(
                            value: 'remote',
                            child: Text('按远端结果解除贡献'),
                          ),
                          DropdownMenuItem(
                            value: 'keep',
                            child: Text('保留两端贡献'),
                          ),
                        ],
                        onChanged: busy
                            ? null
                            : (v) => setState(() {
                                resolutions[conflict['bvid'] as String] = v!;
                                dirty = true;
                              }),
                      ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 20),
          ExpansionTile(
            initiallyExpanded: localMembers.length <= 5,
            title: Text(
              '成员与确切播放版本映射 · ${projections.length} / ${localMembers.length}',
            ),
            children: [
              for (final m in localMembers)
                if (compact)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          widget.app.library
                                  .song(m['songId'] as String)
                                  ?.title ??
                              m['songId'] as String,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '成员 ${m['memberId']} · ${byMember[m['memberId']] == null ? '仅保留本地资料' : '${byMember[m['memberId']]!['bvid']} · cid ${byMember[m['memberId']]!['cid']}'}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        MobilePickerButton<String>(
                          key: ValueKey('sync-member-version-${m['memberId']}'),
                          title: '选择播放版本映射',
                          value:
                              choices[m['memberId']] ??
                              byMember[m['memberId']]?['versionId']
                                  as String? ??
                              '',
                          expand: true,
                          enabled: !busy,
                          options: [
                            (value: '', label: '不建立映射', subtitle: null),
                            for (final v
                                in widget.app.library
                                    .versions(m['songId'] as String)
                                    .where((v) => v.ref.provider == 'bilibili'))
                              (
                                value: v.id,
                                label: v.label.isEmpty
                                    ? (v.ref.cid ?? v.ref.bvid)
                                    : v.label,
                                subtitle: v.ref.cid == null
                                    ? v.ref.bvid
                                    : '${v.ref.bvid} · cid ${v.ref.cid}',
                              ),
                          ],
                          onSelected: (v) => setState(() {
                            choices[m['memberId'] as String] = v;
                            dirty = true;
                          }),
                        ),
                      ],
                    ),
                  )
                else
                  ListTile(
                    title: Text(
                      widget.app.library.song(m['songId'] as String)?.title ??
                          m['songId'] as String,
                    ),
                    subtitle: Text(
                      '成员 ${m['memberId']}\n${byMember[m['memberId']] == null ? '仅保留本地资料' : '${byMember[m['memberId']]!['bvid']} · cid ${byMember[m['memberId']]!['cid']}'}',
                    ),
                    trailing: SizedBox(
                      width: 180,
                      child: DesktopDropdownFormField<String>(
                        key: ValueKey('sync-member-version-${m['memberId']}'),
                        initialValue:
                            choices[m['memberId']] ??
                            byMember[m['memberId']]?['versionId'] as String? ??
                            '',
                        isExpanded: true,
                        items: [
                          const DropdownMenuItem(
                            value: '',
                            child: Text('不建立映射'),
                          ),
                          ...widget.app.library
                              .versions(m['songId'] as String)
                              .where((v) => v.ref.provider == 'bilibili')
                              .map(
                                (v) => DropdownMenuItem(
                                  value: v.id,
                                  child: Text(
                                    v.label.isEmpty
                                        ? (v.ref.cid ?? v.ref.bvid)
                                        : v.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                        ],
                        onChanged: busy
                            ? null
                            : (v) => setState(() {
                                choices[m['memberId'] as String] = v!;
                                dirty = true;
                              }),
                      ),
                    ),
                  ),
            ],
          ),
          for (final addition in (plan['imports'] as List).cast<Map>())
            if (compact)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      (addition['entry'] as Map)['title'] as String,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '新增本地固定成员 · ${addition['bvid']} · cid ${((addition['entry'] as Map)['ref'] as Map)['part']}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if ((addition['parts'] as List? ?? []).length > 1) ...[
                      const SizedBox(height: 8),
                      MobilePickerButton<String>(
                        key: ValueKey(
                          'sync-remote-part-${addition['bvid']}-${((addition['entry'] as Map)['ref'] as Map)['part']}',
                        ),
                        title: '选择远端视频分 P',
                        prefix: '分 P',
                        value:
                            parts[addition['bvid']] ??
                            ((addition['entry'] as Map)['ref'] as Map)['part']
                                as String,
                        expand: true,
                        enabled: !busy,
                        options: [
                          for (final p
                              in (addition['parts'] as List).cast<Map>())
                            (
                              value: (p['ref'] as Map)['part'] as String,
                              label: p['title'] as String,
                              subtitle: null,
                            ),
                        ],
                        onSelected: (v) => setState(() {
                          parts[addition['bvid'] as String] = v;
                          dirty = true;
                        }),
                      ),
                    ],
                  ],
                ),
              )
            else
              ListTile(
                title: Text((addition['entry'] as Map)['title'] as String),
                subtitle: Text(
                  '新增本地固定成员 · ${addition['bvid']} · cid ${((addition['entry'] as Map)['ref'] as Map)['part']}',
                ),
                trailing: (addition['parts'] as List? ?? []).length <= 1
                    ? null
                    : SizedBox(
                        width: 220,
                        child: DesktopDropdownFormField<String>(
                          key: ValueKey(
                            'sync-remote-part-${addition['bvid']}-${((addition['entry'] as Map)['ref'] as Map)['part']}',
                          ),
                          initialValue:
                              parts[addition['bvid']] ??
                              ((addition['entry'] as Map)['ref'] as Map)['part']
                                  as String,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: '远端视频的确切分 P',
                          ),
                          items: [
                            for (final p
                                in (addition['parts'] as List).cast<Map>())
                              DropdownMenuItem(
                                value: (p['ref'] as Map)['part'] as String,
                                child: Text(
                                  p['title'] as String,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: busy
                              ? null
                              : (v) => setState(() {
                                  parts[addition['bvid'] as String] = v!;
                                  dirty = true;
                                }),
                        ),
                      ),
              ),
          ResourceNotice(
            busy: busy,
            error: error,
            message: message,
            cancel: widget.service.cancel,
          ),
          if (dirty) const Text('选择或资料已变化，请更新影响预览后继续。'),
        ],
      ),
      footer: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        children: [
          TextButton(
            style: touchStyle,
            onPressed: () => Navigator.pop(context),
            child: const Text('取消／关闭'),
          ),
          OutlinedButton(
            key: const ValueKey('sync-update-preview'),
            onPressed: busy ? null : update,
            child: const Text('更新预览'),
          ),
          FilledButton(
            key: const ValueKey('sync-commit-preview'),
            onPressed: busy || dirty || !preview.canCommit ? null : commit,
            child: const Text('应用已预览变更'),
          ),
        ],
      ),
    );
  }
}
