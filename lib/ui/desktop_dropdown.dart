import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'theme.dart';

class DesktopDropdown<T> extends StatefulWidget {
  const DesktopDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.style,
    this.isDense = false,
    this.isExpanded = false,
  });

  final T? value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final TextStyle? style;
  final bool isDense;
  final bool isExpanded;

  @override
  State<DesktopDropdown<T>> createState() => _DesktopDropdownState<T>();
}

class _DesktopDropdownState<T> extends State<DesktopDropdown<T>> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _focus,
      builder: (context, child) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: _focus.hasPrimaryFocus
              ? Border.all(color: colors.secondary)
              : null,
        ),
        child: child,
      ),
      child: Theme(
        data: desktopMenuTheme(context),
        child: DropdownButton<T>(
          focusNode: _focus,
          value: widget.value,
          items: _styledOptions(widget.items, () => widget.value),
          selectedItemBuilder: (_) => _triggerLabels(widget.items),
          onChanged: widget.onChanged,
          isDense: widget.isDense,
          isExpanded: widget.isExpanded,
          style: widget.style,
          itemHeight: _optionHeight(context, widget.style),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          underline: const SizedBox.shrink(),
          icon: _dropdownCaret,
          iconSize: 16,
          mouseCursor: WidgetStateMouseCursor.clickable,
          dropdownMenuItemMouseCursor: SystemMouseCursors.click,
          dropdownColor: colors.surface,
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }
}

class DesktopDropdownFormField<T> extends StatefulWidget {
  const DesktopDropdownFormField({
    super.key,
    required this.items,
    required this.onChanged,
    this.initialValue,
    this.decoration,
    this.hint,
    this.style,
    this.isExpanded = true,
  });

  final T? initialValue;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final InputDecoration? decoration;
  final Widget? hint;
  final TextStyle? style;
  final bool isExpanded;

  @override
  State<DesktopDropdownFormField<T>> createState() =>
      _DesktopDropdownFormFieldState<T>();
}

class _DesktopDropdownFormFieldState<T>
    extends State<DesktopDropdownFormField<T>> {
  final _field = GlobalKey<FormFieldState<T>>();

  T? get _value {
    final field = _field.currentState;
    return field == null ? widget.initialValue : field.value;
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: desktopMenuTheme(context),
    child: DropdownButtonFormField<T>(
      key: _field,
      initialValue: widget.initialValue,
      items: _styledOptions(widget.items, () => _value),
      selectedItemBuilder: (_) => _triggerLabels(widget.items),
      onChanged: widget.onChanged,
      decoration: widget.decoration,
      hint: widget.hint,
      style: widget.style,
      itemHeight: _optionHeight(context, widget.style),
      isExpanded: widget.isExpanded,
      icon: _dropdownCaret,
      iconSize: 16,
      mouseCursor: WidgetStateMouseCursor.clickable,
      dropdownMenuItemMouseCursor: SystemMouseCursors.click,
      dropdownColor: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(12),
    ),
  );
}

const _dropdownCaret = Icon(PhosphorIconsRegular.caretDown, size: 16);

double _optionHeight(BuildContext context, TextStyle? style) {
  final text = Theme.of(context).textTheme.titleMedium!.merge(style);
  final line =
      MediaQuery.textScalerOf(context).scale(text.fontSize ?? 16) *
      (text.height ?? 1.25);
  // The dropdown uses the row height to scroll to the current value on open.
  return math.max(kMinInteractiveDimension, (line + 12).ceilToDouble());
}

List<Widget> _triggerLabels<T>(List<DropdownMenuItem<T>> items) => [
  for (final item in items)
    Align(
      alignment: item.alignment,
      widthFactor: 1,
      child: DefaultTextStyle.merge(
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        child: item.child,
      ),
    ),
];

List<DropdownMenuItem<T>> _styledOptions<T>(
  List<DropdownMenuItem<T>> items,
  ValueGetter<T?> currentValue,
) => [
  for (final item in items)
    DropdownMenuItem<T>(
      key: item.key,
      value: item.value,
      enabled: item.enabled,
      onTap: item.onTap,
      alignment: item.alignment,
      child: Builder(
        builder: (context) {
          final colors = Theme.of(context).colorScheme;
          final focused =
              item.enabled &&
              (Focus.maybeOf(context)?.hasPrimaryFocus ?? false);
          final selected =
              item.value == currentValue() &&
              (item.value != null || item.enabled);
          return Semantics(
            enabled: item.enabled,
            selected: selected,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                border: focused ? Border.all(color: colors.secondary) : null,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 16,
                      child: selected
                          ? Icon(
                              PhosphorIconsBold.check,
                              size: 16,
                              color: colors.secondary,
                            )
                          : null,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DefaultTextStyle.merge(
                        style: TextStyle(
                          color: !item.enabled
                              ? Theme.of(context).disabledColor
                              : selected
                              ? colors.secondary
                              : null,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        child: item.child,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
];
