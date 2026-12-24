import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../platform/native_window.dart';
import 'theme.dart';

class StartupFailureApp extends StatefulWidget {
  const StartupFailureApp({
    super.key,
    required this.directory,
    required this.reason,
    required this.logWritten,
    required this.retry,
  });
  final String? directory;
  final String reason;
  final bool logWritten;
  final Future<void> Function() retry;

  @override
  State<StartupFailureApp> createState() => _StartupFailureAppState();
}

class _StartupFailureAppState extends State<StartupFailureApp> {
  bool busy = false;
  String? actionError;

  Future<void> retry() async {
    if (busy) return;
    setState(() => busy = true);
    await widget.retry();
    if (mounted) setState(() => busy = false);
  }

  Future<void> openLogs() async {
    try {
      await NativeWindow.openLogs(widget.directory!);
    } catch (_) {
      if (mounted) setState(() => actionError = '日志目录暂时无法打开');
    }
  }

  Future<void> quit() async {
    if (Platform.isWindows) {
      await NativeWindow.destroy();
    } else {
      exit(1);
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'BiLiMusic',
    debugShowCheckedModeBanner: false,
    theme: musicTheme('paper', Brightness.light),
    home: Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'BiLiMusic 启动未完成',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 16),
                Text(widget.reason),
                if (widget.directory != null) ...[
                  const SizedBox(height: 12),
                  const Text('资料目录'),
                  SelectableText(widget.directory!),
                ],
                const SizedBox(height: 12),
                Text(
                  widget.logWritten
                      ? '诊断已保存。调整权限或使用创建此歌库的客户端版本后，可在这里重试。'
                      : '诊断未能写入。请检查资料目录的读写权限，再重试。',
                ),
                if (actionError != null) ...[
                  const SizedBox(height: 8),
                  Text(actionError!, style: const TextStyle(color: Colors.red)),
                ],
                const SizedBox(height: 24),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    FilledButton(
                      onPressed: busy ? null : retry,
                      child: Text(busy ? '正在重试…' : '重试启动'),
                    ),
                    if (Platform.isWindows)
                      OutlinedButton(
                        onPressed: widget.directory == null ? null : openLogs,
                        child: const Text('打开日志'),
                      ),
                    TextButton(onPressed: quit, child: const Text('退出')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
