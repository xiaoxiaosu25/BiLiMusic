import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'theme.dart';

enum DialogTriggerStyle { outlined, filled, text }

class DialogTriggerButton extends StatefulWidget {
  const DialogTriggerButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.icon,
    this.style,
    this.variant = DialogTriggerStyle.outlined,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final Widget? icon;
  final ButtonStyle? style;
  final DialogTriggerStyle variant;

  @override
  State<DialogTriggerButton> createState() => _DialogTriggerButtonState();
}

class _DialogTriggerButtonState extends State<DialogTriggerButton> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.onPressed;
    void activate() {
      _focus.requestFocus();
      FocusManager.instance.applyFocusChangesIfNeeded();
      action?.call();
    }

    final icon = widget.icon;
    final child = icon == null
        ? widget.child
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [icon, const SizedBox(width: 8), widget.child],
          );
    final onPressed = action == null ? null : activate;
    final base = widget.variant == DialogTriggerStyle.filled
        ? FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.primary,
          )
        : const ButtonStyle();
    final style = desktopControlFeedback(
      context,
      widget.style?.merge(base) ?? base,
    );
    return switch (widget.variant) {
      DialogTriggerStyle.outlined => OutlinedButton(
        focusNode: _focus,
        style: style,
        onPressed: onPressed,
        child: child,
      ),
      DialogTriggerStyle.filled => FilledButton(
        focusNode: _focus,
        style: style,
        onPressed: onPressed,
        child: child,
      ),
      DialogTriggerStyle.text => TextButton(
        focusNode: _focus,
        style: style,
        onPressed: onPressed,
        child: child,
      ),
    };
  }
}

class DesktopChoiceDialog extends StatefulWidget {
  const DesktopChoiceDialog({
    super.key,
    required this.title,
    required this.options,
    required this.emptyLabel,
    this.action,
  });

  final String title;
  final List<Widget> options;
  final String emptyLabel;
  final Widget? action;

  @override
  State<DesktopChoiceDialog> createState() => _DesktopChoiceDialogState();
}

class _DesktopChoiceDialogState extends State<DesktopChoiceDialog> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inBottomSheet = ModalRoute.of(context) is ModalBottomSheetRoute;
    if (inBottomSheet || isCompactScreen(context)) {
      final size = MediaQuery.sizeOf(context);
      final safeTop = MediaQuery.viewPaddingOf(context).top;
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      final availableHeight = math.max(
        0.0,
        size.height - (inBottomSheet ? safeTop : 0.0) - keyboard,
      );
      final maxSheetHeight = keyboard > 0
          ? availableHeight
          : availableHeight * 0.78;
      final sheetColumn = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.onSurfaceVariant
                    .withValues(alpha: .35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontSize: 16),
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  style: desktopControlFeedback(
                    context,
                    desktopIconStyle(size: 48),
                  ),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(PhosphorIconsRegular.x, size: 20),
                ),
              ],
            ),
          ),
          const Divider(),
          Flexible(
            child: widget.options.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 20,
                    ),
                    child: Text(widget.emptyLabel),
                  )
                : SingleChildScrollView(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: widget.options,
                    ),
                  ),
          ),
          if (widget.action != null) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Align(
                alignment: Alignment.centerRight,
                child: widget.action!,
              ),
            ),
          ],
        ],
      );
      final content = ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: size.width,
          maxHeight: maxSheetHeight,
        ),
        child: SafeArea(
          top: false,
          bottom: keyboard == 0,
          child: maxSheetHeight < 180
              ? SingleChildScrollView(
                  child: SizedBox(height: 200, child: sheetColumn),
                )
              : sheetColumn,
        ),
      );
      if (inBottomSheet) {
        return Padding(
          padding: EdgeInsets.only(bottom: keyboard),
          child: content,
        );
      }
      return Dialog(
        alignment: Alignment.bottomCenter,
        insetPadding: EdgeInsets.zero,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        clipBehavior: Clip.antiAlias,
        child: content,
      );
    }
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 12, 12, 4),
      title: Row(
        children: [
          Expanded(child: Text(widget.title)),
          IconButton(
            tooltip: '关闭',
            style: desktopControlFeedback(context, desktopIconStyle()),
            onPressed: () => Navigator.pop(context),
            icon: const Icon(PhosphorIconsRegular.x, size: 20),
          ),
        ],
      ),
      insetPadding: const EdgeInsets.all(20),
      contentPadding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 360),
        child: SizedBox(
          width: 384,
          child: widget.options.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Text(widget.emptyLabel),
                )
              : Scrollbar(
                  controller: _scroll,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: widget.options,
                      ),
                    ),
                  ),
                ),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(12, 0, 16, 12),
      actions: widget.action == null ? null : [widget.action!],
    );
  }
}

class DesktopChoiceOption<T> extends StatelessWidget {
  const DesktopChoiceOption({
    super.key,
    required this.value,
    required this.label,
    this.selected = false,
  });

  final T value;
  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return TextButton(
      style:
          desktopControlFeedback(
            context,
            desktopButtonStyle(context),
            selected: selected,
          ).copyWith(
            alignment: AlignmentDirectional.centerStart,
            minimumSize: WidgetStatePropertyAll(
              Size(0, isCompactScreen(context) ? 48 : 40),
            ),
            textStyle: WidgetStatePropertyAll(
              theme.textTheme.bodyMedium?.copyWith(
                fontWeight: selected ? FontWeight.w600 : null,
              ),
            ),
            foregroundColor: WidgetStatePropertyAll(
              selected ? colors.secondary : colors.onSurface,
            ),
          ),
      onPressed: () => Navigator.pop(context, value),
      child: Row(
        children: [
          Expanded(
            child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          if (selected) ...[
            const SizedBox(width: 8),
            Icon(PhosphorIconsBold.check, size: 18, color: colors.secondary),
          ],
        ],
      ),
    );
  }
}
