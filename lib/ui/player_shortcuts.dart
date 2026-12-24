import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';

class PlaybackRouteObserver extends NavigatorObserver {
  Route<dynamic>? current;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    current = route;
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    current = previousRoute;
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (current == oldRoute) current = newRoute;
  }
}

/// Bubbles after the focused control has had its own native keyboard handling.
class PlaybackKeyboardScope extends StatelessWidget {
  const PlaybackKeyboardScope({
    super.key,
    required this.app,
    required this.routes,
    required this.child,
  });
  final AppState app;
  final PlaybackRouteObserver routes;
  final Widget child;

  bool _control(BuildContext? context, {required bool space}) {
    if (context == null) return false;
    var found = false;
    bool check(Widget widget) =>
        widget is EditableText ||
        widget is TextField ||
        widget is Slider ||
        widget is RangeSlider ||
        widget is DropdownButton ||
        widget is DropdownButtonFormField ||
        space &&
            (widget is ButtonStyleButton ||
                widget is IconButton ||
                widget is InkWell ||
                widget is PopupMenuButton ||
                widget is MenuItemButton);
    if (check(context.widget)) return true;
    context.visitAncestorElements((element) {
      if (check(element.widget)) {
        found = true;
        return false;
      }
      return true;
    });
    return found;
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        routes.current is PopupRoute) {
      return KeyEventResult.ignored;
    }
    final context = FocusManager.instance.primaryFocus?.context;
    final scaffold = context == null ? null : Scaffold.maybeOf(context);
    if (scaffold?.isDrawerOpen == true || scaffold?.isEndDrawerOpen == true) {
      return KeyEventResult.ignored;
    }
    final space = event.logicalKey == LogicalKeyboardKey.space;
    if (_control(context, space: space)) return KeyEventResult.ignored;
    final player = app.playback;
    if (space && event is KeyDownEvent && player.queue.items.isNotEmpty) {
      if (player.preparing) {
        player.cancelPreparation();
      } else {
        unawaited(player.toggle());
      }
      return KeyEventResult.handled;
    }
    final playingPage =
        app.page == AppPage.player ||
        ['/playing', '/lyrics'].contains(routes.current?.settings.name);
    if (!playingPage ||
        player.committed == null ||
        player.duration <= Duration.zero) {
      return KeyEventResult.ignored;
    }
    final seconds = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -5,
      LogicalKeyboardKey.arrowRight => 5,
      _ => switch (event.physicalKey) {
        PhysicalKeyboardKey.keyJ => -10,
        PhysicalKeyboardKey.keyL => 10,
        // Virtual Windows input can have a logical key but no scan code.
        _ when (event.physicalKey.usbHidUsage & 0xffff) == 0 =>
          switch (event.logicalKey) {
            LogicalKeyboardKey.keyJ => -10,
            LogicalKeyboardKey.keyL => 10,
            _ => 0,
          },
        _ => 0,
      },
    };
    if (seconds == 0) return KeyEventResult.ignored;
    unawaited(player.seek(player.position + Duration(seconds: seconds)));
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    skipTraversal: true,
    onKeyEvent: _key,
    child: child,
  );
}
