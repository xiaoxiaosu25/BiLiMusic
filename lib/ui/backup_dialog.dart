import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../app_state.dart';
import '../data/backup.dart';
import '../data/models.dart';
import 'dialogs.dart';
import 'theme.dart';
import 'widgets.dart';
import 'files.dart';
import 'dialog_focus.dart';

// Keep the native PlatformFile and State out of the isolate closure context.
Future<String> _decodeBackupBytes(Uint8List bytes) =>
    Isolate.run(() => utf8.decode(bytes).replaceFirst('\uFEFF', ''));

Future<void> showBackupDialog(BuildContext context, AppState app) =>
    showDialogReturningFocus<void>(context, (_) => _BackupDialog(app: app));

class _BackupDialog extends StatefulWidget {
  const _BackupDialog({required this.app});
  final AppState app;
  @override
  State<_BackupDialog> createState() => _BackupState();
}

class _BackupState extends State<_BackupDialog> {
  String? text;
  String? fileName;
  ImportPreview? preview;
  bool replace = false;
  bool legacyExport = false;
  bool busy = false;
  bool confirming = false;
  String? error;
  String? message;
  Future<void> chooseFile() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (result == null || !mounted) return;
      setState(() {
        text = fileName = null;
        error = null;
        message = null;
        preview = null;
      });
      final bytes = await readPickedFile(result, maxBackupBytes);
      final body = await _decodeBackupBytes(bytes);
      if (!mounted) return;
      setState(() {
        text = body;
        fileName = result.name;
      });
      await makePreview();
    } catch (failure) {
      if (mounted) {
        setState(
          () => error = failure is FormatException
              ? '请选择 UTF-8 编码的 JSON 备份'
              : readableError(failure),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> makePreview() async {
    if (text == null) return;
    setState(() {
      busy = true;
      error = null;
      message = null;
      preview = null;
    });
    try {
      final result = await widget.app.library.previewImport(
        text!,
        replace: replace,
      );
      if (mounted) setState(() => preview = result);
    } catch (failure) {
      if (mounted) setState(() => error = readableError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> commit() async {
    final plan = preview;
    if (busy || confirming || plan == null || !plan.canCommit) return;
    confirming = true;
    if (plan.replace &&
        !await confirmAction(
          context,
          title: '替换现有资料？',
          detail:
              '${plan.document['legacy'] == true ? '将替换本机歌库，现有歌词、关注与偏好保留。' : '将替换本机歌库、歌词、关注和可迁移偏好。'}\n当前队列清空，原本地收藏夹关联解除；备份关联恢复为暂停。\nB站远端资源不会写入。当前账号凭据保留。请先导出需要保留的资料。',
          action: '替换资料',
          danger: true,
        )) {
      confirming = false;
      return;
    }
    confirming = false;
    if (!mounted || preview != plan) return;
    setState(() {
      busy = true;
      error = null;
      message = null;
    });
    try {
      await widget.app.importBackup(plan);
      if (mounted) {
        setState(() {
          preview = null;
          text = null;
          fileName = null;
          message = widget.app.needsImportReload ? null : '资料已成功导入';
        });
      }
    } catch (failure) {
      if (mounted) setState(() => error = readableError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> export() async {
    setState(() {
      busy = true;
      error = null;
      message = null;
    });
    try {
      final body = await widget.app.library.exportBackup(legacy: legacyExport);
      final bytes = Uint8List.fromList(utf8.encode(body));
      final chosen = await FilePicker.saveFile(
        dialogTitle: '导出资料备份',
        fileName:
            'BiLiMusic-${legacyExport ? 'library' : 'backup'}-${DateTime.now().toIso8601String().substring(0, 10)}.json',
        mimeType: 'application/json',
        bytes: bytes,
      );
      if (chosen == null) return;
      if (mounted) setState(() => message = '备份已导出');
    } catch (failure) {
      if (mounted) setState(() => error = readableError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  int? _summaryRevision;
  late Map<String, int> _summary;

  Future<void> reload() async {
    setState(() => busy = true);
    try {
      await widget.app.reloadAfterImport();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Map<String, int> _counts() {
    final library = widget.app.library;
    final revision = library.revision;
    if (_summaryRevision != revision) {
      _summary = library.backupSummary();
      _summaryRevision = revision;
    }
    return _summary;
  }

  @override
  Widget build(BuildContext context) {
    final compact = isCompactScreen(context);
    final touchStyle = compactTouchButtonStyle(context);
    const labels = {
      'songs': '歌曲',
      'versions': '来源版本',
      'favorites': '收藏',
      'playlists': '歌单',
      'entries': '歌单成员',
    };
    return MusicDialog(
      title: '歌单 JSON 导入与导出',
      width: 760,
      height: 720,
      body: ListView(
        children: [
          if (widget.app.needsImportReload) ...[
            const Text('资料已导入，播放器或设置尚未同步。无需再次导入。'),
            FilledButton(
              onPressed: busy ? null : reload,
              child: const Text('重新加载播放器和设置'),
            ),
          ],
          Text('导出资料', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          ListenableBuilder(
            listenable: widget.app,
            builder: (context, _) {
              final counts = _counts();
              return Text(
                '当前有 ${counts['songs']} 首歌曲、${counts['versions']} 个版本、${counts['favorites']} 条收藏、${counts['playlists']} 个歌单、${counts['entries']} 个成员。',
                style: Theme.of(context).textTheme.bodySmall,
              );
            },
          ),
          const SizedBox(height: 12),
          CheckboxListTile(
            contentPadding: compact ? EdgeInsets.zero : null,
            title: const Text('仅导出兼容旧版的歌库'),
            subtitle: Text(
              legacyExport
                  ? '仅包含歌曲、版本、收藏、歌单、成员与歌库映射。'
                  : '含歌库、歌词与偏移、关注、欢迎页、外观、音质、续播及发现偏好等，收藏夹关联恢复后先暂停。',
            ),
            value: legacyExport,
            onChanged: busy
                ? null
                : (value) => setState(() => legacyExport = value ?? false),
          ),
          Text(
            '不含账号凭据、临时播放地址、播放队列与断点、音量与倍速、搜索配置、优先匹配、搜索历史及外部歌单书签。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('backup-export'),
            onPressed: busy ? null : export,
            icon: const Icon(PhosphorIconsRegular.downloadSimple, size: 18),
            label: const Text('导出备份文件'),
          ),
          const SizedBox(height: 28),
          const Divider(),
          const SizedBox(height: 28),
          Text('导入资料', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          MusicSegmentedTabs<bool>(
            scrollable: compact,
            labels: const {false: '追加到现有资料', true: '替换现有资料'},
            selected: replace,
            itemKey: (value) =>
                ValueKey(value ? 'backup-mode-replace' : 'backup-mode-append'),
            onSelected: busy
                ? null
                : (value) {
                    setState(() => replace = value);
                    makePreview();
                  },
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            key: const ValueKey('backup-choose-file'),
            onPressed: busy ? null : chooseFile,
            icon: const Icon(PhosphorIconsRegular.uploadSimple, size: 18),
            label: Text(
              fileName ?? '选择 JSON 备份',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (fileName != null) ...[
            const SizedBox(height: 8),
            Text(
              '已读取文件：$fileName',
              key: const ValueKey('backup-file-feedback'),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.secondary),
            ),
          ],
          const SizedBox(height: 16),
          ResourceNotice(
            busy: busy,
            error: error,
            message: message,
            retry: text == null ? null : makePreview,
          ),
          if (preview != null) ...[
            Text(
              preview!.document['legacy'] == true ? '已识别旧版歌库备份' : '已识别完整资料备份',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            for (final text in preview!.impact)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(text, style: Theme.of(context).textTheme.bodySmall),
              ),
            if (compact)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: context.musicSoftSurface,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Column(
                    children: [
                      for (final entry in labels.entries) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  entry.value,
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Flexible(
                                child: Text(
                                  '当前 ${preview!.before[entry.key]} → 导入后 ${preview!.after[entry.key]}',
                                  textAlign: TextAlign.end,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (entry.key != labels.keys.last) const Divider(),
                      ],
                    ],
                  ),
                ),
              )
            else
              Table(
                columnWidths: const {
                  0: FlexColumnWidth(2),
                  1: FlexColumnWidth(),
                  2: FlexColumnWidth(),
                },
                children: [
                  const TableRow(
                    children: [
                      Padding(padding: EdgeInsets.all(8), child: Text('资料')),
                      Padding(padding: EdgeInsets.all(8), child: Text('当前')),
                      Padding(padding: EdgeInsets.all(8), child: Text('导入后')),
                    ],
                  ),
                  for (final key in labels.keys)
                    TableRow(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(labels[key]!),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text('${preview!.before[key]}'),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text('${preview!.after[key]}'),
                        ),
                      ],
                    ),
                ],
              ),
            if (preview!.conflicts.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                '存在 ${preview!.conflicts.length} 项冲突，整笔资料尚未导入。',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              for (final conflict in preview!.conflicts.take(10))
                Text(conflict, style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
          const SizedBox(height: 12),
          Text(
            '备份不包含账号 Cookie、临时播放地址或队列进度。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: 12,
        runSpacing: 8,
        children: [
          TextButton(
            key: const ValueKey('backup-close'),
            style: touchStyle,
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
          FilledButton(
            key: const ValueKey('backup-commit'),
            onPressed:
                busy ||
                    widget.app.needsImportReload ||
                    preview?.canCommit != true
                ? null
                : commit,
            child: Text(replace ? '替换已预览资料' : '追加已预览资料'),
          ),
        ],
      ),
    );
  }
}
