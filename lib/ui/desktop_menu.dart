import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'theme.dart';

Future<T?> showDesktopMenu<T>({
  required BuildContext context,
  required List<PopupMenuEntry<T>> items,
  RelativeRect? position,
  PopupMenuPositionBuilder? positionBuilder,
  BoxConstraints? constraints,
}) => showMenu<T>(
  context: context,
  items: [
    for (final item in items)
      if (item is PopupMenuItem<T> && item.enabled)
        _DesktopMenuItem(item)
      else
        item,
  ],
  position: position,
  positionBuilder: positionBuilder,
  constraints: constraints,
  menuPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
  clipBehavior: Clip.antiAlias,
  requestFocus: true,
);

class DesktopPopupMenuButton<T> extends StatefulWidget {
  const DesktopPopupMenuButton({
    super.key,
    required this.itemBuilder,
    required this.onSelected,
    this.tooltip,
    this.icon,
    this.label,
    this.enabled = true,
    this.outlined = false,
    this.style,
    this.constraints,
    this.onOpenChanged,
  });

  final PopupMenuItemBuilder<T> itemBuilder;
  final ValueChanged<T> onSelected;
  final String? tooltip;
  final Widget? icon;
  final Widget? label;
  final bool enabled;
  final bool outlined;
  final ButtonStyle? style;
  final BoxConstraints? constraints;
  final ValueChanged<bool>? onOpenChanged;

  @override
  State<DesktopPopupMenuButton<T>> createState() =>
      _DesktopPopupMenuButtonState<T>();
}

class _DesktopPopupMenuButtonState<T> extends State<DesktopPopupMenuButton<T>> {
  final _focus = FocusNode();
  bool _open = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _show() async {
    if (_open) return;
    final items = widget.itemBuilder(context);
    if (items.isEmpty) return;

    final route = ModalRoute.of(context);
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    RelativeRect position() {
      final anchor = box.localToGlobal(
        Offset(0, box.size.height + 4),
        ancestor: overlay,
      );
      final bounds = Rect.fromLTWH(anchor.dx, anchor.dy, box.size.width, 0);
      return RelativeRect.fromRect(bounds, Offset.zero & overlay.size);
    }

    var lastPosition = position();
    _focus.requestFocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    setState(() => _open = true);
    widget.onOpenChanged?.call(true);
    final selected = await showDesktopMenu<T>(
      context: context,
      items: items,
      constraints: widget.constraints,
      positionBuilder: (_, _) => lastPosition = box.attached && overlay.attached
          ? position()
          : lastPosition,
    );
    if (!mounted) return;
    setState(() => _open = false);
    widget.onOpenChanged?.call(false);
    if (route?.isCurrent != false && _focus.canRequestFocus) {
      _focus.requestFocus();
      FocusManager.instance.applyFocusChangesIfNeeded();
    }
    if (selected != null) widget.onSelected(selected);
  }

  @override
  Widget build(BuildContext context) {
    final tooltip =
        widget.tooltip ?? MaterialLocalizations.of(context).showMenuTooltip;
    final style =
        widget.style ??
        (widget.label == null
            ? desktopIconStyle()
            : desktopButtonStyle(context));
    final effectiveStyle = desktopControlFeedback(
      context,
      _open
          ? style.copyWith(
              backgroundColor: WidgetStatePropertyAll(
                Theme.of(context).colorScheme.musicHover,
              ),
            )
          : style,
      fillOnInteraction: !_open,
    );
    final onPressed = widget.enabled ? _show : null;
    return Semantics(
      expanded: _open,
      child: widget.label == null
          ? IconButton(
              focusNode: _focus,
              tooltip: tooltip,
              onPressed: onPressed,
              style: effectiveStyle,
              icon:
                  widget.icon ??
                  const Icon(PhosphorIconsRegular.dotsThree, size: 20),
            )
          : Tooltip(
              message: tooltip,
              child: widget.outlined
                  ? OutlinedButton(
                      focusNode: _focus,
                      onPressed: onPressed,
                      style: effectiveStyle,
                      child: widget.label,
                    )
                  : TextButton(
                      focusNode: _focus,
                      onPressed: onPressed,
                      style: effectiveStyle,
                      child: widget.label!,
                    ),
            ),
    );
  }
}

class _DesktopMenuItem<T> extends PopupMenuEntry<T> {
  const _DesktopMenuItem(this.item);

  final PopupMenuItem<T> item;

  @override
  double get height => item.height;

  @override
  bool represents(T? value) => item.represents(value);

  @override
  State<_DesktopMenuItem<T>> createState() => _DesktopMenuItemState<T>();
}

class _DesktopMenuItemState<T> extends State<_DesktopMenuItem<T>> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final radius = BorderRadius.circular(6);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: _focused ? Border.all(color: colors.secondary) : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          shape: RoundedRectangleBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          child: Theme(data: desktopMenuTheme(context), child: widget.item),
        ),
      ),
    );
  }
}
