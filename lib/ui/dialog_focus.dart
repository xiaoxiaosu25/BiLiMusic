import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

Future<T?> showMusicSheetOrDialog<T>(
  BuildContext context,
  WidgetBuilder builder, {
  bool barrierDismissible = true,
  bool returnFocus = false,
  bool blur = true,
  Color? barrierColor,
}) {
  if (isCompactScreen(context)) {
    if (returnFocus) {
      return _showBottomSheetReturningFocus<T>(
        context,
        builder,
        barrierDismissible: barrierDismissible,
        barrierColor: barrierColor,
      );
    }
    return showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      enableDrag: barrierDismissible,
      isDismissible: barrierDismissible,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      barrierColor: barrierColor,
      constraints: const BoxConstraints(maxWidth: double.infinity),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: builder,
    );
  }
  if (returnFocus) {
    return showDialogReturningFocus<T>(
      context,
      builder,
      barrierDismissible: barrierDismissible,
      blur: blur,
      barrierColor: barrierColor,
    );
  }
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
    builder: builder,
  );
}

Future<T?> _showBottomSheetReturningFocus<T>(
  BuildContext context,
  WidgetBuilder builder, {
  bool barrierDismissible = true,
  Color? barrierColor,
}) async {
  if (WidgetsBinding.instance.schedulerPhase !=
      SchedulerPhase.persistentCallbacks) {
    FocusManager.instance.applyFocusChangesIfNeeded();
  }
  final origin = FocusManager.instance.primaryFocus;
  final opener = ModalRoute.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final localizations = MaterialLocalizations.of(context);
  final theme = Theme.of(context);
  final route = ModalBottomSheetRoute<T>(
    builder: builder,
    capturedThemes: InheritedTheme.capture(
      from: context,
      to: navigator.context,
    ),
    isScrollControlled: true,
    enableDrag: barrierDismissible,
    isDismissible: barrierDismissible,
    useSafeArea: true,
    backgroundColor: theme.colorScheme.surface,
    modalBarrierColor: barrierColor ?? theme.bottomSheetTheme.modalBarrierColor,
    constraints: const BoxConstraints(maxWidth: double.infinity),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    clipBehavior: Clip.antiAlias,
    barrierLabel: localizations.scrimLabel,
    barrierOnTapHint: localizations.scrimOnTapHint(
      localizations.bottomSheetLabel,
    ),
  );
  try {
    return await navigator.push(route);
  } finally {
    await route.completed;
    if (opener?.isCurrent != false &&
        origin?.context != null &&
        origin!.canRequestFocus) {
      origin.requestFocus();
    }
  }
}

Future<T?> showDialogReturningFocus<T>(
  BuildContext context,
  WidgetBuilder builder, {
  bool barrierDismissible = true,
  bool blur = true,
  Color? barrierColor,
}) async {
  if (WidgetsBinding.instance.schedulerPhase !=
      SchedulerPhase.persistentCallbacks) {
    FocusManager.instance.applyFocusChangesIfNeeded();
  }
  final origin = FocusManager.instance.primaryFocus;
  final opener = ModalRoute.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<T>(
    context: context,
    builder: blur
        ? (context) => BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
            child: builder(context),
          )
        : builder,
    barrierColor:
        barrierColor ?? DialogTheme.of(context).barrierColor ?? Colors.black54,
    barrierDismissible: barrierDismissible,
    requestFocus: true,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
  );
  try {
    return await navigator.push(route);
  } finally {
    await route.completed;
    if (opener?.isCurrent != false &&
        origin?.context != null &&
        origin!.canRequestFocus) {
      origin.requestFocus();
    }
  }
}
