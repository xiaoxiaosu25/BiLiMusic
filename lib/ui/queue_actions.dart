import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../playback/controller.dart';
import '../playback/models.dart';
import 'dialog_focus.dart';

enum QueueOperation { play, replace, append, next }

typedef _Range = ({int first, int count, QueueOperation operation});

/// Freeze row order before asking. Only resolve library/catalogue information
/// for the confirmed occurrences. No native action happens while waiting.
Future<bool> submitQueue<T>(
  BuildContext context,
  PlaybackController player,
  List<T> rows,
  PlaybackItem Function(T) resolve, {
  QueueOperation operation = QueueOperation.replace,
  int start = 0,
  int omitted = 0,
  String? groupTitle,
  Future<bool> Function(List<T> rows, int start)? continuePlaylist,
}) async {
  void notify(String message) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  if (rows.isEmpty) {
    notify(omitted == 0 ? '暂无可播放的歌曲' : '所选 $omitted 项目前均不可播放');
    return false;
  }
  if (operation == QueueOperation.play) {
    final item = resolve(rows.single);
    if (player.canPlayOne(item)) return player.playOne(item);
  }
  const limit = PlaybackController.capacity;
  final replacing = operation == QueueOperation.replace;
  final room = replacing
      ? limit
      : operation == QueueOperation.play
      ? 0
      : player.appendCapacity;
  final offset = start.clamp(0, rows.length - 1);
  final snapshot = List<T>.unmodifiable(rows);
  var first = 0;
  var count = snapshot.length;
  if (count > room || omitted > 0) {
    final revision = player.queueRevision;
    final generation = player.preparationRevision;
    final choice = await showDialogReturningFocus<_Range>(
      context,
      (_) => _RangeDialog(
        total: snapshot.length,
        omitted: omitted,
        room: room,
        operation: operation,
        start: offset,
        allowContinuous: replacing && count > room && continuePlaylist != null,
      ),
    );
    if (choice == null || !context.mounted) return false;
    if (player.queueRevision != revision ||
        player.preparationRevision != generation) {
      notify('播放队列已变化，请重新选择范围');
      return false;
    }
    if (choice.count == snapshot.length && choice.count > room && replacing) {
      return continuePlaylist!(snapshot, choice.first);
    }
    first = choice.first;
    count = choice.count;
    operation = choice.operation;
  }
  final items = snapshot.getRange(first, first + count).map(resolve).toList();
  if (operation == QueueOperation.replace) {
    final index = offset >= first && offset < first + count
        ? offset - first
        : 0;
    return player.playItems(items, groupTitle: groupTitle, start: index);
  }
  final next = operation == QueueOperation.next;
  player.addItems(items, next: next, groupTitle: groupTitle);
  notify(
    next
        ? '已设为下一首'
        : count == 1
        ? '已加入播放队列'
        : '已将 $count 项加入队尾',
  );
  return true;
}

class _RangeDialog extends StatefulWidget {
  const _RangeDialog({
    required this.total,
    required this.omitted,
    required this.room,
    required this.operation,
    required this.start,
    required this.allowContinuous,
  });
  final int total, omitted, room, start;
  final QueueOperation operation;
  final bool allowContinuous;
  @override
  State<_RangeDialog> createState() => _RangeDialogState();
}

class _RangeDialogState extends State<_RangeDialog> {
  late bool replace =
      widget.room == 0 || widget.operation == QueueOperation.replace;
  int get maximum => replace ? PlaybackController.capacity : widget.room;
  late final first = TextEditingController(text: '${widget.start + 1}');
  late final count = TextEditingController(
    text: '${(widget.total - widget.start).clamp(1, maximum)}',
  );

  @override
  void dispose() {
    first.dispose();
    count.dispose();
    super.dispose();
  }

  Widget number(String label, TextEditingController controller, String key) =>
      TextField(
        key: ValueKey(key),
        controller: controller,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(8),
        ],
        decoration: InputDecoration(labelText: label),
        onChanged: (_) => setState(() {}),
      );

  @override
  Widget build(BuildContext context) {
    final from = int.tryParse(first.text) ?? 0;
    final size = int.tryParse(count.text) ?? 0;
    final end = from + size - 1;
    final valid =
        from >= 1 && size >= 1 && size <= maximum && end <= widget.total;
    final action = replace
        ? '替换并播放'
        : widget.operation == QueueOperation.next
        ? '下一首播放'
        : '加入队尾';
    return AlertDialog(
      scrollable: true,
      title: Text(widget.room == 0 ? '播放队列已满' : '选择播放范围'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '请求 ${widget.total + widget.omitted} 项，可播放 ${widget.total} 项。队列上限 ${PlaybackController.capacity} 项。',
            ),
            if (widget.omitted > 0)
              Text('${widget.omitted} 项来源不可用，以下按可播放顺序编号。'),
            if (widget.operation != QueueOperation.replace)
              Text('当前剩余 ${widget.room} 项。取消后可在队列中移除歌曲。'),
            if (widget.room > 0 && widget.operation != QueueOperation.replace)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('改为替换队列并播放'),
                value: replace,
                onChanged: (value) => setState(() {
                  replace = value ?? false;
                  count.text = '${(widget.total - from + 1).clamp(1, maximum)}';
                }),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: number('从第几项开始', first, 'queue-range-start')),
                const SizedBox(width: 12),
                Expanded(child: number('本次数量', count, 'queue-range-count')),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              valid
                  ? '第 $from 至 $end 项，共 $size 项。${replace ? "成功播放后替换当前队列。" : ""}'
                  : '范围为 1 至 ${widget.total}，一次最多 $maximum 项。',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('queue-range-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        if (widget.allowContinuous)
          TextButton(
            key: const ValueKey('queue-range-continuous'),
            onPressed: from < 1 || from > widget.total
                ? null
                : () => Navigator.pop(context, (
                    first: from - 1,
                    count: widget.total,
                    operation: QueueOperation.replace,
                  )),
            child: const Text('连续播放整单'),
          ),
        FilledButton(
          key: const ValueKey('queue-range-confirm'),
          onPressed: valid
              ? () => Navigator.pop(context, (
                  first: from - 1,
                  count: size,
                  operation: replace
                      ? QueueOperation.replace
                      : widget.operation,
                ))
              : null,
          child: Text(action),
        ),
      ],
    );
  }
}
