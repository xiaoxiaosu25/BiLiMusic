import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FlutterView;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../app_state.dart';
import '../data/settings.dart';
import '../platform/desktop.dart';
import '../platform/native_window.dart';
import 'actions.dart';
import 'desktop_search.dart';
import 'pages.dart';
import 'lyrics/immersive_lyrics.dart';
import 'player/bottom_player.dart';
import 'player/playing_page.dart';
import 'player_shortcuts.dart';
import 'queue_pane.dart';
import 'theme.dart';
import 'widgets.dart';
import 'welcome_settings.dart';

class MusicApp extends StatefulWidget {
  const MusicApp({super.key, required this.app, this.desktop});
  final AppState app;
  final DesktopIntegration? desktop;
  @override
  State<MusicApp> createState() => _MusicAppState();
}

typedef _RootView = ({
  String palette,
  String themeMode,
  bool starting,
  bool windowVisible,
});

class _MusicAppState extends State<MusicApp> with WidgetsBindingObserver {
  final playbackRoutes = PlaybackRouteObserver();
  bool exiting = false;
  Timer? themeClock;
  int? themeHour;
  (String, bool)? _cachedThemeKey;
  ThemeData? _cachedLightTheme;
  ThemeData? _cachedDarkTheme;
  late _RootView _rootView;

  _RootView _readRootView(AppState app) => (
    palette: app.palette,
    themeMode: app.themeMode,
    starting: app.starting,
    windowVisible: app.windowVisible,
  );

  void _appChanged() {
    final next = _readRootView(widget.app);
    if (next != _rootView) setState(() => _rootView = next);
  }

  @override
  void didUpdateWidget(covariant MusicApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.app, widget.app)) return;
    oldWidget.app.removeListener(_appChanged);
    _rootView = _readRootView(widget.app);
    widget.app.addListener(_appChanged);
  }

  (ThemeData, ThemeData) _themesFor(String palette) {
    final key = (palette, isDesktopPlatform);
    if (_cachedThemeKey != key ||
        _cachedLightTheme == null ||
        _cachedDarkTheme == null) {
      _cachedThemeKey = key;
      _cachedLightTheme = musicTheme(palette, Brightness.light);
      _cachedDarkTheme = musicTheme(palette, Brightness.dark);
    }
    return (_cachedLightTheme!, _cachedDarkTheme!);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _rootView = _readRootView(widget.app);
    widget.app.addListener(_appChanged);
    if (Platform.isAndroid || Platform.isIOS) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    themeHour = DateTime.now().hour;
    themeClock = Timer.periodic(const Duration(minutes: 1), (_) {
      final hour = DateTime.now().hour;
      if (hour != themeHour && mounted) {
        themeHour = hour;
        setState(() {});
      }
    });
    widget.desktop?.beforeExit = () async {
      if (!mounted) return;
      setState(() => exiting = true);
      await WidgetsBinding.instance.endOfFrame;
    };
  }

  @override
  void didChangePlatformBrightness() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.desktop != null) return;
    final app = widget.app;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (!app.closed) {
        app.checkpointQueue();
      }
      if (app.windowVisible) {
        app.windowVisible = false;
        if (mounted) _appChanged();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (Platform.isIOS) unawaited(app.retrySavedAccount());
      if (!app.windowVisible) {
        app.windowVisible = true;
        if (mounted) _appChanged();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.app.removeListener(_appChanged);
    themeClock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (exiting) {
      return const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: Center(child: Text('正在保存并退出…'))),
      );
    }
    final app = widget.app;
    final (lightTheme, darkTheme) = _themesFor(_rootView.palette);
    return MaterialApp(
      title: 'BiLiMusic',
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: switch (_rootView.themeMode) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ =>
          automaticDark(
                DateTime.now(),
                WidgetsBinding.instance.platformDispatcher.platformBrightness ==
                    Brightness.dark,
              )
              ? ThemeMode.dark
              : ThemeMode.light,
      },
      navigatorObservers: [playbackRoutes],
      builder: (context, child) {
        final content = TickerMode(
          enabled: _rootView.windowVisible,
          child: PlaybackKeyboardScope(
            app: app,
            routes: playbackRoutes,
            child: child!,
          ),
        );
        if (isDesktopPlatform) return content;
        final dark = Theme.of(context).brightness == Brightness.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
            statusBarBrightness: dark ? Brightness.dark : Brightness.light,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarDividerColor: Colors.transparent,
            systemNavigationBarIconBrightness: dark
                ? Brightness.light
                : Brightness.dark,
            systemNavigationBarContrastEnforced: false,
          ),
          child: content,
        );
      },
      home: _rootView.starting
          ? WelcomeScene(settings: app.startupWelcome)
          : MusicShell(key: ObjectKey(app), app: app, desktop: widget.desktop),
    );
  }
}

class MusicShell extends StatefulWidget {
  const MusicShell({super.key, required this.app, this.desktop});
  final AppState app;
  final DesktopIntegration? desktop;
  @override
  State<MusicShell> createState() => _MusicShellState();
}

class _MusicShellState extends State<MusicShell> with WidgetsBindingObserver {
  final scaffold = GlobalKey<ScaffoldState>();
  final searchButtonFocus = FocusNode(debugLabel: '搜索音乐入口');
  final searchSession = DesktopSearchSession();
  final dockedQueueFocus = FocusNode(debugLabel: '停靠播放队列');
  final _libraryToolbar = LibraryToolbarController();
  FocusNode? queueReturnFocus;
  bool searchOpen = false;
  bool commandsOpen = false;
  bool dockedQueueOpen = false;
  bool _endDrawerOpen = false;
  FlutterView? _view;
  bool _keyboardOpen = false;
  AppState get app => widget.app;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    app.restoreDesktopSearch = () async {
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) await _openSearch();
    };
    app.openFloatingSettings = () async {
      if (mounted) await _actions(context).floatingSettings();
    };
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _view = View.of(context);
    _keyboardOpen = _view!.viewInsets.bottom > 0;
  }

  @override
  void didChangeMetrics() {
    final keyboardOpen = (_view?.viewInsets.bottom ?? 0) > 0;
    if (_keyboardOpen == keyboardOpen) return;
    // The search route already lays itself out for the IME. Don't rebuild
    // the shell hidden under it; the closing callback refreshes it.
    if (searchOpen) {
      _keyboardOpen = keyboardOpen;
    } else {
      setState(() => _keyboardOpen = keyboardOpen);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    app.restoreDesktopSearch = null;
    app.openFloatingSettings = null;
    searchButtonFocus.dispose();
    dockedQueueFocus.dispose();
    super.dispose();
  }

  void _queue() => _openQueueFrom(context);

  void _openQueueFrom(BuildContext origin) {
    final width = MediaQuery.sizeOf(origin).width;
    if (width > 1050 && app.page != AppPage.player) {
      if (!dockedQueueOpen) {
        queueReturnFocus = FocusManager.instance.primaryFocus;
      }
      setState(() => dockedQueueOpen = !dockedQueueOpen);
      if (dockedQueueOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && dockedQueueOpen && dockedQueueFocus.context != null) {
            dockedQueueFocus.requestFocus();
          }
        });
      } else {
        final target = queueReturnFocus;
        queueReturnFocus = null;
        if (target?.context != null) target!.requestFocus();
      }
    } else if (width <= 760) {
      unawaited(_openMobileQueueSheet(origin));
    } else {
      scaffold.currentState?.openEndDrawer();
    }
  }

  Future<void> _openMobileQueueSheet(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      constraints: const BoxConstraints(maxWidth: double.infinity),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (sheetContext) {
        final size = MediaQuery.sizeOf(sheetContext);
        final short = size.height <= 540;
        return SizedBox(
          height: size.height * (short ? 0.92 : 0.80),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                const SizedBox(height: 8),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Theme.of(sheetContext).colorScheme.onSurfaceVariant
                        .withValues(alpha: .35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Expanded(
                  child: QueuePane(
                    app: app,
                    onClose: () => Navigator.of(sheetContext).pop(),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openSearch() async {
    if (searchOpen) return;
    searchOpen = true;
    try {
      await showDesktopSearch(
        context,
        app,
        searchSession,
        openLyrics: _openLyrics,
        onQueue: _openQueueFrom,
        onPlaying: _openNowPlayingFrom,
      );
    } finally {
      searchOpen = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _openCommands() async {
    if (commandsOpen ||
        searchOpen ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    commandsOpen = true;
    final choice = await showDesktopCommands(
      context,
      discoveryConfig: app.discoveryConfig,
    );
    commandsOpen = false;
    if (!mounted || choice == null) return;
    if (choice == AppPage.search) {
      await _openSearch();
    } else {
      app.navigate(choice);
    }
  }

  Future<void> _openLyrics(BuildContext origin) => showImmersiveLyrics(
    origin,
    app,
    windowControls: widget.desktop == null
        ? null
        : MusicTitleBar(desktop: widget.desktop!, showBrand: false),
  );

  Future<void> _openNowPlaying() => _openNowPlayingFrom(context);

  Future<void> _openNowPlayingFrom(BuildContext origin) {
    final playingScaffold = GlobalKey<ScaffoldState>();
    final compact = isCompactScreen(origin);
    Widget buildPage(BuildContext routeContext) {
      final navigator = Navigator.of(routeContext);
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): navigator.maybePop,
        },
        child: ListenableBuilder(
          listenable: app,
          builder: (context, _) => PopScope(
            canPop: !app.immersive,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop && app.immersive) {
                app.immersive = false;
                app.changed();
              }
            },
            child: Scaffold(
              key: playingScaffold,
              endDrawer: Drawer(
                width: 360,
                child: SafeArea(
                  child: QueuePane(
                    app: app,
                    onClose: () =>
                        playingScaffold.currentState?.closeEndDrawer(),
                  ),
                ),
              ),
              body: Builder(
                builder: (context) => Column(
                  children: [
                    Expanded(
                      child: ListenableBuilder(
                        listenable: Listenable.merge([app, app.playback]),
                        builder: (context, _) => PlayingPage(
                          app: app,
                          actions: _actions(context),
                          onQueue: () {
                            if (isCompactScreen(context)) {
                              unawaited(_openMobileQueueSheet(context));
                            } else {
                              playingScaffold.currentState?.openEndDrawer();
                            }
                          },
                          onClose: navigator.pop,
                          onLyrics: () => _openLyrics(context),
                          windowControls: widget.desktop == null
                              ? null
                              : MusicTitleBar(
                                  desktop: widget.desktop!,
                                  showBrand: false,
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (compact) {
      return Navigator.of(origin).push<void>(
        _NowPlayingRoute(
          settings: const RouteSettings(name: '/playing'),
          builder: buildPage,
        ),
      );
    }

    return Navigator.of(origin).push<void>(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/playing'),
        builder: (routeContext) =>
            RepaintBoundary(child: buildPage(routeContext)),
      ),
    );
  }

  MusicActions _actions(BuildContext context) => MusicActions(
    context,
    app,
    onFloating: widget.desktop?.toggleFloating,
    onUnlock: widget.desktop?.unlockFloating,
    onReset: widget.desktop?.resetFloating,
    onSearch: _openSearch,
  );

  bool _isMobileRootTab(AppPage page) => switch (page) {
    AppPage.discover ||
    AppPage.charts ||
    AppPage.library ||
    AppPage.settings => true,
    _ => false,
  };

  AppPage _mobileParentPage(AppPage page) => switch (page) {
    AppPage.favorites || AppPage.playlist || AppPage.follows => AppPage.library,
    AppPage.songs => AppPage.settings,
    _ => AppPage.discover,
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app,
    builder: (context, _) => _buildShell(context),
  );

  Widget _buildShell(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width > 760;
    final keyboardOpen = (!wide || !isDesktopPlatform) && _keyboardOpen;
    final showMobileNav =
        !wide &&
        app.page != AppPage.player &&
        !keyboardOpen &&
        _isMobileRootTab(app.page);
    final sidebarWidth = switch (width) {
      >= 1600 => 232.0,
      > 1250 => 216.0,
      > 1050 => 190.0,
      _ => 180.0,
    };
    final contentInset = width > 1250 ? 32.0 : 24.0;
    final chrome = Platform.isWindows && widget.desktop != null;
    final playingPage = app.page == AppPage.player;
    final showDockedQueue = width > 1050 && dockedQueueOpen && !playingPage;
    final actions = _actions(context);
    final workspace = Column(
      children: [
        if (chrome && (!wide && !playingPage || playingPage && app.immersive))
          MusicTitleBar(desktop: widget.desktop!),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide && !playingPage) ...[
                SizedBox(
                  key: const ValueKey('desktop-sidebar'),
                  width: sidebarWidth - 1,
                  child: MusicSidebar(
                    app: app,
                    actions: actions,
                    desktopLayout: true,
                  ),
                ),
                const VerticalDivider(width: 1),
              ],
              Expanded(
                child: Column(
                  children: [
                    if (!playingPage)
                      _toolbar(context, actions, wide, contentInset),
                    Expanded(
                      child: playingPage
                          ? ListenableBuilder(
                              listenable: app.playback,
                              builder: (context, _) => PlayingPage(
                                app: app,
                                actions: actions,
                                onQueue: _queue,
                                windowControls: widget.desktop == null
                                    ? null
                                    : MusicTitleBar(
                                        desktop: widget.desktop!,
                                        showBrand: false,
                                      ),
                              ),
                            )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: Center(
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 1600,
                                      ),
                                      child: Builder(
                                        builder: (context) {
                                          final scrollbarGutter = wide
                                              ? 14.0
                                              : 6.0;
                                          final horizontal = wide
                                              ? contentInset
                                              : 16.0;
                                          final top = wide
                                              ? (width > 1250 ? 28.0 : 24.0)
                                              : 12.0;
                                          return Padding(
                                            padding: EdgeInsets.fromLTRB(
                                              horizontal,
                                              0,
                                              math.max(
                                                0.0,
                                                horizontal - scrollbarGutter,
                                              ),
                                              0,
                                            ),
                                            child: MusicPageInsets(
                                              top: top,
                                              scrollbarGutter: scrollbarGutter,
                                              child: MusicPages(
                                                app: app,
                                                actions: actions,
                                                libraryToolbar: _libraryToolbar,
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                                if (showDockedQueue)
                                  SizedBox(
                                    key: const ValueKey('desktop-docked-queue'),
                                    width: width >= 1600
                                        ? 360
                                        : width <= 1250
                                        ? 300
                                        : 340,
                                    child: Material(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .surface,
                                      child: Focus(
                                        focusNode: dockedQueueFocus,
                                        skipTraversal: true,
                                        onKeyEvent: (_, event) {
                                          if (event is KeyDownEvent &&
                                              event.logicalKey ==
                                                  LogicalKeyboardKey.escape) {
                                            _queue();
                                            return KeyEventResult.handled;
                                          }
                                          return KeyEventResult.ignored;
                                        },
                                        child: QueuePane(
                                          app: app,
                                          onClose: _queue,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                    ),
                    _errors(context, actions),
                    if (!playingPage && !wide && !keyboardOpen)
                      SafeArea(
                        top: false,
                        bottom: !showMobileNav,
                        child: BottomPlayer(
                          app: app,
                          actions: actions,
                          onQueue: _queue,
                          onSearch: _openSearch,
                          onPlaying: _openNowPlaying,
                          mobile: true,
                        ),
                      ),
                    if (!playingPage && wide && !keyboardOpen)
                      const SizedBox(height: 104),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
    final body = wide && !playingPage && !keyboardOpen
        ? Stack(
            children: [
              Positioned.fill(child: workspace),
              Positioned(
                bottom: app.bottomStyle == 'bar' ? 0 : 16,
                left: app.bottomStyle == 'bar' ? 0 : 16,
                right: app.bottomStyle == 'bar' ? 0 : 16,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1280),
                    child: BottomPlayer(
                      app: app,
                      actions: actions,
                      onQueue: _queue,
                      queueOpen: showDockedQueue,
                      onSearch: _openSearch,
                      onLyrics: () => _openLyrics(context),
                      onPlaying: _openNowPlaying,
                    ),
                  ),
                ),
              ),
            ],
          )
        : workspace;
    return CallbackShortcuts(
      bindings: {
        if (showDockedQueue)
          const SingleActivator(LogicalKeyboardKey.escape): _queue,
        if (wide)
          const SingleActivator(LogicalKeyboardKey.keyK, control: true):
              _openCommands,
        if (wide)
          const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
              app.back,
        if (wide)
          const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true):
              app.forward,
      },
      child: PopScope(
        canPop:
            !_endDrawerOpen &&
            !app.canBack &&
            !app.immersive &&
            !showDockedQueue &&
            app.page != AppPage.player &&
            (wide || _isMobileRootTab(app.page)),
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) {
            if (_endDrawerOpen) {
              scaffold.currentState?.closeEndDrawer();
            } else if (showDockedQueue) {
              _queue();
            } else if (app.canBack ||
                app.immersive ||
                app.page == AppPage.player) {
              app.back();
            } else if (!wide && !_isMobileRootTab(app.page)) {
              app.navigate(_mobileParentPage(app.page));
            }
          }
        },
        child: Scaffold(
          key: scaffold,
          onEndDrawerChanged: (open) => setState(() => _endDrawerOpen = open),
          endDrawer: Drawer(
            width: math.min(420, width),
            child: SafeArea(
              child: QueuePane(
                app: app,
                onClose: () => scaffold.currentState?.closeEndDrawer(),
              ),
            ),
          ),
          bottomNavigationBar: showMobileNav
              ? _mobileNavigationBar(context)
              : null,
          body: Focus(
            autofocus: wide,
            skipTraversal: true,
            child: SafeArea(
              top: !chrome && !playingPage,
              bottom: false,
              child: chrome ? _resizeFrame(body) : body,
            ),
          ),
        ),
      ),
    );
  }

  Widget _mobileNavigationBar(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final barHeight = (64.0 + math.max(0.0, (textScale - 1) * 24)).clamp(
      64.0,
      88.0,
    );
    final showCharts = app.discoveryConfig.chartsEnabled;
    final pages = [
      AppPage.discover,
      if (showCharts) AppPage.charts,
      AppPage.library,
      AppPage.settings,
    ];
    final currentPage = switch (app.page) {
      AppPage.charts when showCharts => AppPage.charts,
      AppPage.library ||
      AppPage.favorites ||
      AppPage.playlist ||
      AppPage.follows => AppPage.library,
      AppPage.settings || AppPage.songs => AppPage.settings,
      _ => AppPage.discover,
    };
    final selectedIndex = pages.indexOf(currentPage);
    return NavigationBar(
      height: barHeight,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      selectedIndex: selectedIndex < 0 ? 0 : selectedIndex,
      onDestinationSelected: (index) => app.navigate(pages[index]),
      destinations: [
        const NavigationDestination(
          icon: Icon(PhosphorIconsRegular.compass),
          selectedIcon: Icon(PhosphorIconsFill.compass),
          label: '发现',
        ),
        if (showCharts)
          const NavigationDestination(
            icon: Icon(PhosphorIconsRegular.musicNotes),
            selectedIcon: Icon(PhosphorIconsFill.musicNotes),
            label: '榜单',
          ),
        const NavigationDestination(
          icon: Icon(PhosphorIconsRegular.listBullets),
          selectedIcon: Icon(PhosphorIconsFill.listBullets),
          label: '音乐库',
        ),
        const NavigationDestination(
          icon: Icon(PhosphorIconsRegular.gear),
          selectedIcon: Icon(PhosphorIconsFill.gear),
          label: '设置',
        ),
      ],
    );
  }

  Widget _toolbar(
    BuildContext context,
    MusicActions actions,
    bool wide,
    double contentInset,
  ) {
    if (wide) {
      final colors = Theme.of(context).colorScheme;
      return SizedBox(
        height: 72,
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: contentInset),
                child: LayoutBuilder(
                  builder: (context, size) {
                    final captionWidth = widget.desktop == null ? 0 : 148;
                    return Row(
                      children: [
                        SizedBox(
                          width: (size.maxWidth - captionWidth).clamp(
                            0.0,
                            520.0,
                          ),
                          height: 40,
                          child: OutlinedButton(
                            key: const ValueKey('global-search'),
                            focusNode: searchButtonFocus,
                            onPressed: () async {
                              searchButtonFocus.requestFocus();
                              await _openSearch();
                              if (context.mounted &&
                                  ModalRoute.of(context)?.isCurrent == true) {
                                searchButtonFocus.requestFocus();
                              }
                            },
                            style: OutlinedButton.styleFrom(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              side: BorderSide(color: colors.outline),
                              backgroundColor: colors.surface,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              foregroundColor: colors.onSurfaceVariant,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  PhosphorIconsRegular.magnifyingGlass,
                                  size: 18,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    searchSession.draft?.trim().isNotEmpty ==
                                            true
                                        ? searchSession.draft!
                                        : app.query.isEmpty
                                        ? '搜索歌曲或视频'
                                        : app.query,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.bodyLarge
                                        ?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                  ),
                                ),
                                const Icon(
                                  PhosphorIconsRegular.arrowRight,
                                  size: 18,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (widget.desktop != null)
                          Expanded(
                            child: Align(
                              alignment: Alignment.topCenter,
                              child: MusicTitleBar(
                                desktop: widget.desktop!,
                                showBrand: false,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
            const Divider(),
          ],
        ),
      );
    }
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final subpageTitle = switch (app.page) {
      AppPage.favorites => '我的收藏',
      AppPage.playlist =>
        app.library
                .playlists()
                .where((p) => p.id == app.playlistId)
                .firstOrNull
                ?.name ??
            '歌单',
      AppPage.songs => '歌曲管理',
      AppPage.follows => '我的关注',
      AppPage.creator => app.creator?.name ?? '作者内容',
      AppPage.collection => app.collection?.title ?? '合集详情',
      AppPage.playlistSquare => '歌单广场',
      AppPage.externalPlaylist =>
        app.externalPlaylist.data?.summary.title ??
            app.externalPlaylistPreview?.title ??
            '外部歌单',
      AppPage.search => app.query.isEmpty ? '搜索' : '搜索 · ${app.query}',
      _ => null,
    };
    if (subpageTitle != null) {
      final isCollectionSubpage =
          app.page == AppPage.favorites || app.page == AppPage.playlist;
      return Container(
        height: 54,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.outlineVariant)),
        ),
        child: Row(
          children: [
            IconButton(
              tooltip: '返回',
              style: desktopIconStyle(size: 48),
              onPressed: app.canBack
                  ? app.back
                  : () => app.navigate(_mobileParentPage(app.page)),
              icon: const Icon(PhosphorIconsRegular.arrowLeft, size: 22),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                subpageTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(fontSize: 18),
              ),
            ),
            if (isCollectionSubpage) ...[
              IconButton(
                key: const ValueKey('library-toolbar-search'),
                tooltip: '页内搜索',
                style: desktopIconStyle(size: 48),
                onPressed: () => _libraryToolbar.toggleSearch?.call(),
                icon: const Icon(
                  PhosphorIconsRegular.magnifyingGlass,
                  size: 20,
                ),
              ),
              IconButton(
                key: const ValueKey('library-toolbar-manage'),
                tooltip: '歌单管理',
                style: desktopIconStyle(size: 48),
                onPressed: () => _libraryToolbar.openManage?.call(),
                icon: const Icon(
                  PhosphorIconsRegular.dotsThreeVertical,
                  size: 20,
                ),
              ),
            ] else ...[
              if (app.page != AppPage.search)
                IconButton(
                  key: const ValueKey('global-search'),
                  tooltip: '搜索音乐',
                  style: desktopIconStyle(size: 48),
                  onPressed: _openSearch,
                  icon: const Icon(
                    PhosphorIconsRegular.magnifyingGlass,
                    size: 20,
                  ),
                ),
              if (app.page == AppPage.follows)
                IconButton(
                  key: const ValueKey('add-follow-toolbar'),
                  tooltip: '添加关注',
                  style: desktopIconStyle(size: 48),
                  onPressed: () {
                    app.userSearch = true;
                    actions.searchMusic();
                  },
                  icon: const Icon(PhosphorIconsRegular.userPlus, size: 20),
                ),
              if (app.page == AppPage.search)
                IconButton(
                  tooltip: '粘贴 B站链接',
                  style: desktopIconStyle(size: 48),
                  onPressed: actions.linkInput,
                  icon: const Icon(PhosphorIconsRegular.link, size: 20),
                ),
            ],
          ],
        ),
      );
    }
    final rootTitle = switch (app.page) {
      AppPage.charts => '榜单',
      AppPage.library => '音乐库',
      AppPage.settings => '设置',
      _ => '发现',
    };
    return Container(
      height: 54,
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              rootTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                fontSize: 21,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (app.page != AppPage.settings)
            IconButton(
              key: const ValueKey('global-search'),
              tooltip: '搜索音乐',
              style: desktopIconStyle(size: 48),
              onPressed: _openSearch,
              icon: const Icon(PhosphorIconsRegular.magnifyingGlass, size: 21),
            ),
          if (app.page == AppPage.discover)
            IconButton(
              tooltip: '粘贴 B站链接',
              style: desktopIconStyle(size: 48),
              onPressed: actions.linkInput,
              icon: const Icon(PhosphorIconsRegular.link, size: 20),
            ),
        ],
      ),
    );
  }

  Widget _errors(
    BuildContext context,
    MusicActions actions,
  ) => ListenableBuilder(
    listenable: app.playback,
    builder: (context, _) {
      final error = app.globalError ?? app.playback.error;
      if (error == null && app.playback.preparing) {
        return Row(
          children: [
            const SizedBox(width: 24),
            Expanded(child: Text('正在${app.playback.preparationLabel}…')),
            TextButton(
              onPressed: app.playback.cancelPreparation,
              child: const Text('取消准备'),
            ),
            const SizedBox(width: 16),
          ],
        );
      }
      if (error == null &&
          app.playback.committed?.inferred == true &&
          !app.playback.auditioning) {
        return Row(
          children: [
            const SizedBox(width: 24),
            const Expanded(child: Text('当前版本由自动匹配选出')),
            TextButton(
              onPressed: actions.correctChart,
              child: const Text('选错了，换版本'),
            ),
            const SizedBox(width: 16),
          ],
        );
      }
      if (error == null) return const SizedBox.shrink();
      final compact = isCompactScreen(context);
      return Padding(
        padding: EdgeInsets.fromLTRB(compact ? 16 : 24, 8, compact ? 8 : 16, 0),
        child: Row(
          children: [
            Icon(
              PhosphorIconsRegular.info,
              size: 18,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(error, style: Theme.of(context).textTheme.bodySmall),
            ),
            if (app.globalError == null &&
                app.playback.canRetry &&
                app.playback.errorKind == 'needs-selection' &&
                app.playback.failedItem?.catalogue != null)
              TextButton(
                onPressed: () => actions.correctChart(failed: true),
                child: const Text('选择版本'),
              )
            else if (app.globalError == null && app.playback.canRetry)
              TextButton(
                onPressed: () => actions.perform(app.playback.retryFailed),
                child: const Text('重试'),
              ),
            IconButton(
              tooltip: '关闭提示',
              onPressed: () {
                app.globalError = null;
                app.playback.clearError();
                app.changed();
              },
              icon: const Icon(PhosphorIconsRegular.x, size: 18),
            ),
          ],
        ),
      );
    },
  );
  Widget _resizeFrame(Widget child) {
    Widget edge(
      Alignment alignment,
      int hit,
      MouseCursor cursor, {
      double? width,
      double? height,
    }) => Align(
      alignment: alignment,
      child: MouseRegion(
        cursor: cursor,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => NativeWindow.resize(hit),
          child: SizedBox(width: width, height: height),
        ),
      ),
    );
    return Stack(
      children: [
        Positioned.fill(child: child),
        edge(
          Alignment.centerLeft,
          10,
          SystemMouseCursors.resizeLeftRight,
          width: 4,
          height: double.infinity,
        ),
        edge(
          Alignment.centerRight,
          11,
          SystemMouseCursors.resizeLeftRight,
          width: 4,
          height: double.infinity,
        ),
        edge(
          Alignment.topCenter,
          12,
          SystemMouseCursors.resizeUpDown,
          width: double.infinity,
          height: 4,
        ),
        edge(
          Alignment.bottomCenter,
          15,
          SystemMouseCursors.resizeUpDown,
          width: double.infinity,
          height: 4,
        ),
        edge(
          Alignment.topLeft,
          13,
          SystemMouseCursors.resizeUpLeftDownRight,
          width: 8,
          height: 8,
        ),
        edge(
          Alignment.topRight,
          14,
          SystemMouseCursors.resizeUpRightDownLeft,
          width: 8,
          height: 8,
        ),
        edge(
          Alignment.bottomLeft,
          16,
          SystemMouseCursors.resizeUpRightDownLeft,
          width: 8,
          height: 8,
        ),
        edge(
          Alignment.bottomRight,
          17,
          SystemMouseCursors.resizeUpLeftDownRight,
          width: 8,
          height: 8,
        ),
      ],
    );
  }
}

class MusicSidebar extends StatelessWidget {
  const MusicSidebar({
    super.key,
    required this.app,
    required this.actions,
    this.onNavigate,
    this.desktopLayout = false,
  });
  final AppState app;
  final MusicActions actions;
  final VoidCallback? onNavigate;
  final bool desktopLayout;
  Widget _item(
    BuildContext context,
    String label,
    IconData icon,
    AppPage? page, {
    String? playlist,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    final selected =
        app.page == page && (playlist == null || app.playlistId == playlist);
    final color = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Semantics(
        selected: selected,
        button: true,
        child: TextButton(
          style: desktopSelectionStyle(context, selected: selected).copyWith(
            alignment: AlignmentDirectional.centerStart,
            minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
          ),
          onPressed: () {
            if (onTap != null) {
              onTap();
            } else if (page != null) {
              app.navigate(page, playlist: playlist);
            }
            onNavigate?.call();
          },
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? color.secondary : color.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? color.secondary : color.onSurfaceVariant,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final playlists = app.library.playlists();
    if (desktopLayout) return _desktop(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 20),
            children: [
              _item(
                context,
                '发现音乐',
                PhosphorIconsRegular.compass,
                AppPage.discover,
              ),
              if (app.discoveryConfig.chartsEnabled)
                _item(
                  context,
                  '排行榜',
                  PhosphorIconsRegular.chartBar,
                  AppPage.charts,
                ),
              if (app.discoveryConfig.playlistSquareEnabled)
                _item(
                  context,
                  '歌单广场',
                  PhosphorIconsRegular.squaresFour,
                  AppPage.playlistSquare,
                ),
              _item(
                context,
                '我的关注',
                PhosphorIconsRegular.users,
                AppPage.follows,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 28, 16, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '我的音乐',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    IconButton(
                      tooltip: '导入外部歌单链接',
                      onPressed: actions.openExternalPlaylistLink,
                      icon: const Icon(PhosphorIconsRegular.link, size: 17),
                    ),
                    IconButton(
                      key: const ValueKey('new-playlist'),
                      tooltip: '新建歌单',
                      onPressed: actions.addPlaylist,
                      icon: const Icon(PhosphorIconsRegular.plus, size: 19),
                    ),
                  ],
                ),
              ),
              _item(
                context,
                '我的收藏',
                PhosphorIconsRegular.heart,
                AppPage.favorites,
              ),
              for (final playlist in playlists)
                _item(
                  context,
                  playlist.name,
                  PhosphorIconsRegular.queue,
                  AppPage.playlist,
                  playlist: playlist.id,
                ),
              _item(
                context,
                '歌曲管理',
                PhosphorIconsRegular.musicNotes,
                AppPage.songs,
              ),
            ],
          ),
        ),
        _item(
          context,
          '导入与导出',
          PhosphorIconsRegular.arrowsDownUp,
          null,
          onTap: actions.backups,
          trailing: IconButton(
            tooltip: '打开资料导入与导出',
            onPressed: actions.backups,
            icon: const Icon(PhosphorIconsRegular.arrowSquareOut, size: 16),
          ),
        ),
        _item(context, '设置', PhosphorIconsRegular.gear, AppPage.settings),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 20),
          child: InkWell(
            mouseCursor: SystemMouseCursors.click,
            onTap: actions.account,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                children: [
                  Artwork(
                    app.account?.avatar,
                    size: 32,
                    radius: 16,
                    label: '账号头像',
                    placeholder: PhosphorIconsRegular.userCircle,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      app.account?.name ?? '登录 B站',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  const Icon(PhosphorIconsRegular.caretRight, size: 18),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _desktop(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final size = MediaQuery.sizeOf(context);
    final short = size.height < 700;
    final playlists = app.library.playlists();
    final playlistIndex = playlists.indexWhere(
      (list) => list.id == app.playlistId,
    );
    final selectedPlaylist = switch (app.page) {
      AppPage.favorites => 0,
      AppPage.playlist when playlistIndex >= 0 => playlistIndex + 1,
      _ => null,
    };
    final discovery = app.discoveryConfig;
    final navigation = [
      const (
        AppPage.discover,
        '发现',
        PhosphorIconsRegular.compass,
        PhosphorIconsFill.compass,
      ),
      if (discovery.chartsEnabled)
        const (
          AppPage.charts,
          '音乐榜单',
          PhosphorIconsRegular.musicNotes,
          PhosphorIconsFill.musicNotes,
        ),
      if (discovery.playlistSquareEnabled)
        const (
          AppPage.playlistSquare,
          '歌单广场',
          PhosphorIconsRegular.squaresFour,
          PhosphorIconsFill.squaresFour,
        ),
      const (
        AppPage.follows,
        '关注',
        PhosphorIconsRegular.users,
        PhosphorIconsFill.users,
      ),
      const (
        AppPage.favorites,
        '歌单',
        PhosphorIconsRegular.listBullets,
        PhosphorIconsFill.listBullets,
      ),
    ];
    final current = navigation.indexWhere(
      (item) =>
          item.$1 == app.page ||
          item.$1 == AppPage.playlistSquare &&
              app.page == AppPage.externalPlaylist ||
          item.$1 == AppPage.follows &&
              [AppPage.creator, AppPage.collection].contains(app.page) ||
          item.$1 == AppPage.favorites &&
              [AppPage.playlist, AppPage.songs].contains(app.page),
    );
    final collectionSelected = selectedPlaylist != null;
    void navigate(AppPage page, {String? playlist}) {
      app.navigate(page, playlist: playlist);
      onNavigate?.call();
    }

    Widget destination(int index, (AppPage, String, IconData, IconData) item) {
      final (page, title, icon, activeIcon) = item;
      final active = index == current;
      final selected = active && !collectionSelected;
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Semantics(
          selected: selected,
          child: TextButton(
            style: desktopSelectionStyle(context, selected: selected).copyWith(
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 16),
              ),
              minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
            ),
            onPressed: () => navigate(page),
            child: Row(
              children: [
                Icon(
                  selected ? activeIcon : icon,
                  size: 22,
                  color: active ? colors.secondary : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: selected
                          ? colors.secondary
                          : active
                          ? colors.onSurface
                          : colors.onSurfaceVariant,
                      fontWeight: selected
                          ? FontWeight.w600
                          : active
                          ? FontWeight.w500
                          : FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final playlistChildren = [
      _playlistTile(
        context,
        '我的收藏',
        app.library.favoriteCount,
        cover:
            app.library.preference<String?>('desktopFavoritesCover', null) ??
            app.library.firstFavoriteArtwork,
        onTap: () => navigate(AppPage.favorites),
        favorite: true,
        selected: app.page == AppPage.favorites,
      ),
      for (final list in playlists)
        _playlistTile(
          context,
          list.name,
          list.count,
          cover:
              list.cover ??
              app.library
                  .members(list.id)
                  .map((member) => app.library.song(member.songId)?.artwork)
                  .whereType<String>()
                  .firstOrNull,
          selected: app.page == AppPage.playlist && app.playlistId == list.id,
          onTap: () => navigate(AppPage.playlist, playlist: list.id),
        ),
      if (playlists.isEmpty)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text('把喜欢的音乐整理成歌单', style: theme.textTheme.bodySmall),
        ),
    ];
    final footerRow = Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        IconButton(
          tooltip: '粘贴 B站链接',
          style: desktopIconStyle(size: 40),
          onPressed: actions.linkInput,
          icon: const Icon(PhosphorIconsRegular.link, size: 20),
        ),
        IconButton(
          tooltip: theme.brightness == Brightness.dark ? '切换到白天' : '切换到黑夜',
          style: desktopIconStyle(size: 40),
          onPressed: () => app.setPreference(
            'themeMode',
            theme.brightness == Brightness.dark ? 'light' : 'dark',
          ),
          icon: Icon(
            theme.brightness == Brightness.dark
                ? PhosphorIconsRegular.sun
                : PhosphorIconsRegular.moon,
            size: 20,
          ),
        ),
        Semantics(
          selected: app.page == AppPage.settings,
          child: IconButton(
            tooltip: '设置',
            style: desktopControlFeedback(
              context,
              desktopIconStyle(size: 40),
              selected: app.page == AppPage.settings,
            ),
            color: app.page == AppPage.settings
                ? colors.secondary
                : colors.onSurfaceVariant,
            onPressed: () => navigate(AppPage.settings),
            icon: Icon(
              app.page == AppPage.settings
                  ? PhosphorIconsFill.gear
                  : PhosphorIconsRegular.gear,
              size: 20,
            ),
          ),
        ),
      ],
    );
    return ColoredBox(
      color: context.musicSidebar,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
          final bottomPad = keyboardOpen
              ? 12.0
              : (size.width <= 1775 || app.bottomStyle == 'bar' ? 116.0 : 12.0);
          if (constraints.maxHeight < 480) {
            return ListView(
              padding: EdgeInsets.fromLTRB(12, 12, 12, bottomPad),
              children: [
                _desktopBrand(context, () => navigate(AppPage.discover)),
                const SizedBox(height: 12),
                for (final (index, item) in navigation.indexed)
                  destination(index, item),
                const SizedBox(height: 8),
                const Divider(),
                Padding(
                  padding: const EdgeInsets.only(top: 6, left: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('我的歌单', style: theme.textTheme.bodySmall),
                      ),
                      IconButton(
                        key: const ValueKey('import-external-playlist'),
                        tooltip: '导入外部歌单链接',
                        style: desktopIconStyle(),
                        onPressed: actions.openExternalPlaylistLink,
                        icon: const Icon(PhosphorIconsRegular.link, size: 17),
                      ),
                      IconButton(
                        key: const ValueKey('new-playlist'),
                        tooltip: '新建歌单',
                        style: desktopIconStyle(),
                        onPressed: actions.addPlaylist,
                        icon: const Icon(PhosphorIconsRegular.plus, size: 19),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                ...playlistChildren,
                const Divider(),
                const SizedBox(height: 8),
                footerRow,
              ],
            );
          }
          return Padding(
            padding: EdgeInsets.fromLTRB(12, 24, 12, bottomPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _desktopBrand(context, () => navigate(AppPage.discover)),
                SizedBox(height: short ? 24 : 32),
                Column(
                  children: [
                    for (final (index, item) in navigation.indexed)
                      destination(index, item),
                  ],
                ),
                SizedBox(height: short ? 12 : 20),
                const Divider(),
                Padding(
                  padding: EdgeInsets.only(top: short ? 8 : 16, left: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('我的歌单', style: theme.textTheme.bodySmall),
                      ),
                      IconButton(
                        key: const ValueKey('import-external-playlist'),
                        tooltip: '导入外部歌单链接',
                        style: desktopIconStyle(),
                        onPressed: actions.openExternalPlaylistLink,
                        icon: const Icon(PhosphorIconsRegular.link, size: 17),
                      ),
                      IconButton(
                        key: const ValueKey('new-playlist'),
                        tooltip: '新建歌单',
                        style: desktopIconStyle(),
                        onPressed: actions.addPlaylist,
                        icon: const Icon(PhosphorIconsRegular.plus, size: 19),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: short ? 4 : 8),
                Expanded(
                  child: _SidebarPlaylists(
                    selectedIndex: selectedPlaylist,
                    children: playlistChildren,
                  ),
                ),
                const Divider(),
                const SizedBox(height: 12),
                footerRow,
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _desktopBrand(BuildContext context, VoidCallback onTap) {
    const name = 'BiLiMusic';
    const iconSize = 32.0;
    const gap = 10.0;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.titleLarge?.copyWith(
      fontSize: MediaQuery.sizeOf(context).width <= 1250 ? 22 : 25,
      height: 1.2,
      fontWeight: FontWeight.w700,
    );
    return Tooltip(
      message: 'BiLiMusic · 返回发现',
      excludeFromSemantics: true,
      child: TextButton(
        key: const ValueKey('desktop-brand'),
        style: desktopSelectionStyle(context, selected: false).copyWith(
          minimumSize: const WidgetStatePropertyAll(Size(0, iconSize)),
        ),
        onPressed: onTap,
        child: Semantics(
          label: 'BiLiMusic，返回发现',
          excludeSemantics: true,
          child: LayoutBuilder(
            builder: (context, size) {
              final labelWidth = TextPainter.computeWidth(
                text: TextSpan(text: name, style: style),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: 1,
              ).ceilToDouble();
              return Row(
                children: [
                  Container(
                    width: iconSize,
                    height: iconSize,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      PhosphorIconsBold.headphones,
                      color: colors.onPrimary,
                      size: 21,
                    ),
                  ),
                  if (size.maxWidth >= iconSize + gap + labelWidth) ...[
                    const SizedBox(width: gap),
                    Text(name, style: style, maxLines: 1, softWrap: false),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _playlistTile(
    BuildContext context,
    String title,
    int count, {
    required VoidCallback onTap,
    String? cover,
    bool favorite = false,
    required bool selected,
  }) {
    final theme = Theme.of(context);
    return Semantics(
      selected: selected,
      child: TextButton(
        style: desktopSelectionStyle(context, selected: selected).copyWith(
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          ),
        ),
        onPressed: onTap,
        child: Row(
          children: [
            if (favorite && cover == null)
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: selected
                      ? Colors.transparent
                      : context.musicSoftSurface,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  PhosphorIconsFill.heart,
                  color: theme.colorScheme.secondary,
                  size: 20,
                ),
              )
            else
              Artwork(cover, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: selected ? theme.colorScheme.secondary : null,
                      fontWeight: selected ? FontWeight.w600 : null,
                    ),
                  ),
                  Text('$count 首', style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarPlaylists extends StatefulWidget {
  const _SidebarPlaylists({
    required this.selectedIndex,
    required this.children,
  });

  final int? selectedIndex;
  final List<Widget> children;

  @override
  State<_SidebarPlaylists> createState() => _SidebarPlaylistsState();
}

class _SidebarPlaylistsState extends State<_SidebarPlaylists> {
  final controller = ItemScrollController();
  final positions = ItemPositionsListener.create();
  int? lastIndex;
  Size? viewport;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final index = widget.selectedIndex;
      final size = constraints.biggest;
      if (lastIndex != index || viewport != size) {
        lastIndex = index;
        viewport = size;
        if (index != null && size.height > 0) {
          unawaited(
            WidgetsBinding.instance.endOfFrame.then((_) {
              if (!mounted ||
                  lastIndex != index ||
                  viewport != size ||
                  !controller.isAttached) {
                return;
              }
              final visible = positions.itemPositions.value.any(
                (item) =>
                    item.index == index &&
                    item.itemLeadingEdge >= -.001 &&
                    item.itemTrailingEdge <= 1.001,
              );
              if (!visible) controller.jumpTo(index: index);
            }),
          );
        }
      }
      return ScrollablePositionedList.builder(
        itemScrollController: controller,
        itemPositionsListener: positions,
        itemCount: widget.children.length,
        itemBuilder: (_, index) => widget.children[index],
      );
    },
  );
}

class MusicTitleBar extends StatefulWidget {
  const MusicTitleBar({
    super.key,
    required this.desktop,
    this.showBrand = true,
  });
  final DesktopIntegration desktop;
  final bool showBrand;
  @override
  State<MusicTitleBar> createState() => _TitleBarState();
}

class _TitleBarState extends State<MusicTitleBar> with WidgetsBindingObserver {
  bool maximized = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    try {
      final values = await NativeWindow.metrics();
      if (mounted && maximized != (values['maximized'] == true)) {
        setState(() => maximized = values['maximized'] == true);
      }
    } catch (_) {}
  }

  Future<void> _maximize() async {
    await widget.desktop.maximize();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 40,
    child: Row(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => widget.desktop.drag(),
            onDoubleTap: _maximize,
            child: widget.showBrand
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        Image.asset(
                          'assets/app_icon.png',
                          width: 20,
                          height: 20,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'BiLiMusic',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  )
                : const SizedBox.expand(),
          ),
        ),
        IconButton(
          tooltip: '最小化',
          onPressed: widget.desktop.minimize,
          icon: const Icon(PhosphorIconsRegular.minus, size: 18),
        ),
        IconButton(
          tooltip: maximized ? '还原窗口' : '最大化',
          onPressed: _maximize,
          icon: Icon(
            maximized
                ? PhosphorIconsRegular.browsers
                : PhosphorIconsRegular.square,
            size: 16,
          ),
        ),
        IconButton(
          tooltip: '关闭窗口',
          onPressed: widget.desktop.requestClose,
          icon: const Icon(PhosphorIconsRegular.x, size: 19),
        ),
        const SizedBox(width: 4),
      ],
    ),
  );
}

class _NowPlayingRoute extends PageRoute<void> {
  _NowPlayingRoute({required this.builder, super.settings});

  final WidgetBuilder builder;
  CurvedAnimation? _curved;
  Animation<Offset>? _slide;

  static final _slideTween = Tween<Offset>(
    begin: const Offset(0, 1),
    end: Offset.zero,
  );

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 280);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 240);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => RepaintBoundary(child: builder(context));

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (_curved == null || _curved!.parent != animation) {
      _curved?.dispose();
      _curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      _slide = _slideTween.animate(_curved!);
    }
    return SlideTransition(position: _slide!, child: child);
  }

  @override
  void dispose() {
    _curved?.dispose();
    _curved = null;
    _slide = null;
    super.dispose();
  }
}
