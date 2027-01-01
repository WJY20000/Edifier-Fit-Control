import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../i18n/l10n.dart';
import '../platform/quit.dart';
import '../state/session.dart';
import 'device_page.dart';
import 'dock_lens.dart';
import 'glass.dart';
import 'glass_render.dart';
import 'lab_page.dart';
import 'scan_page.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

class FitApp extends StatefulWidget {
  const FitApp({super.key});

  @override
  State<FitApp> createState() => _FitAppState();
}

class _FitAppState extends State<FitApp> {
  final Session _session = Session();

  /// 只追踪会影响 MaterialApp 外壳的三个字段，避免 BLE 扫描/心跳每次通知都重建整棵 MaterialApp。
  late String _themeMode = _session.themeMode;
  late String _locale = _session.locale;
  late bool _quitting = _session.quitting;

  /// 关闭窗口（Windows 右上角 ×、Alt+F4）时先断开耳机再退出，
  /// 而不是把进程留在后台占着蓝牙。
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    GlassPaneProgram.warmUp();
    DockLensProgram.warmUp();
    _session.addListener(_onShellMetaChanged);
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        try {
          await quitApp(_session);
        } catch (_) {}
        return AppExitResponse.exit;
      },
    );
    // 偏好加载与 BLE 监听在后台异步完成，不再用启动等待页阻塞主菜单出现。
    _session.init();
  }

  void _onShellMetaChanged() {
    if (!mounted) return;
    if (_themeMode == _session.themeMode &&
        _locale == _session.locale &&
        _quitting == _session.quitting) {
      return;
    }
    setState(() {
      _themeMode = _session.themeMode;
      _locale = _session.locale;
      _quitting = _session.quitting;
    });
  }

  @override
  void dispose() {
    _session.removeListener(_onShellMetaChanged);
    _lifecycle?.dispose();
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = switch (_themeMode) {
      'dark' => ThemeMode.dark,
      'light' => ThemeMode.light,
      _ => ThemeMode.system,
    };
    return MaterialApp(
      title: 'EDIFIER Fit Control',
      debugShowCheckedModeBanner: false,
      theme: FitTheme.light,
      darkTheme: FitTheme.dark,
      themeMode: themeMode,
      scrollBehavior: const FitScrollBehavior(),
      locale: Locale(_locale),
      supportedLocales: const [Locale('zh'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        final base = child ?? const SizedBox.shrink();
        if (!_quitting) return base;
        return Stack(
          textDirection: TextDirection.ltr,
          children: [
            base,
            const Positioned.fill(child: _QuitOverlay()),
          ],
        );
      },
      // 首帧直接渲染 HomeShell：菜单与页面即时呈现，消除启动转圈等待。
      home: HomeShell(session: _session),
    );
  }
}

/// 退出时的遮罩：断开耳机要一两秒，给个明确的反馈。
class _QuitOverlay extends StatelessWidget {
  const _QuitOverlay();

  @override
  Widget build(BuildContext context) {
    return const Directionality(
      textDirection: TextDirection.ltr,
      child: Material(
        color: Color(0xCC0C0F13),
        child: DefaultTextStyle(
          style: TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            decoration: TextDecoration.none,
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Colors.white,
                  ),
                ),
                SizedBox(height: 14),
                Text(
                  '正在断开耳机并退出…',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Disconnecting and quitting…',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.session});

  final Session session;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  String? _lastError;

  Session get session => widget.session;

  @override
  void initState() {
    super.initState();
    session.addListener(_onSessionChanged);
  }

  @override
  void didUpdateWidget(HomeShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      oldWidget.session.removeListener(_onSessionChanged);
      widget.session.addListener(_onSessionChanged);
    }
  }

  @override
  void dispose() {
    session.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    if (mounted) setState(() {});
    final error = session.lastError;
    if (error == null) {
      _lastError = null;
      return;
    }
    if (error == _lastError) return;
    _lastError = error;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error),
          action: SnackBarAction(
            label: session.l10n.t('common.close'),
            onPressed: session.clearNotice,
          ),
        ),
      );
    });
  }

  void _goScan() => setState(() => _index = 1);

  @override
  Widget build(BuildContext context) {
    final l10n = session.l10n;
    final pages = [
      DevicePage(session: session, onGoScan: _goScan),
      ScanPage(session: session, onConnected: () => _select(0)),
      LabPage(session: session),
      SettingsPage(session: session),
    ];
    final titles = [
      l10n.t('tab.device'),
      l10n.t('tab.scan'),
      l10n.t('tab.lab'),
      l10n.t('tab.settings'),
    ];
    final destinations = [
      GlassDestination(
        icon: Icons.headphones_outlined,
        selectedIcon: Icons.headphones_rounded,
        label: l10n.t('tab.device'),
      ),
      GlassDestination(
        icon: Icons.bluetooth_rounded,
        selectedIcon: Icons.bluetooth_searching_rounded,
        label: l10n.t('tab.scan'),
      ),
      GlassDestination(
        icon: Icons.terminal_outlined,
        selectedIcon: Icons.terminal_rounded,
        label: l10n.t('tab.lab'),
      ),
      GlassDestination(
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings_rounded,
        label: l10n.t('tab.settings'),
      ),
    ];

    final body = LiquidPageView(index: _index, children: pages);
    final maxWidth = _index == 0 ? 1180.0 : 900.0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_index != 0) {
          _select(0);
          return;
        }
        quitApp(session);
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 840;
          return GlassBackdrop(
            child: Scaffold(
              backgroundColor: Colors.transparent,
              extendBody: true,
              appBar: wide ? null : _buildPhoneBar(l10n, titles[_index]),
              body: wide
                  ? _buildWideBody(titles[_index], body, maxWidth, destinations)
                  : SafeArea(
                      top: false,
                      bottom: false,
                      // 只截取底部胶囊附近的一条低倍率纹理（<= 1.25x），
                      // 静止时 0 帧重截，大幅降低移动端显存与 GPU 占用。
                      child: GlassCapture(
                        kind: GlassSourceKind.content,
                        interval: 2,
                        maxPixelRatio: 1.25,
                        bottomExtent: 184 + MediaQuery.viewPaddingOf(context).bottom,
                        child: body,
                      ),
                    ),
              bottomNavigationBar: wide
                  ? null
                  : GlassDock(
                      index: _index,
                      onSelected: _select,
                      destinations: destinations,
                    ),
            ),
          );
        },
      ),
    );
  }

  void _select(int value) {
    if (value == _index) return;
    setState(() => _index = value);
  }

  PreferredSizeWidget _buildPhoneBar(L10n l10n, String title) {
    return AppBar(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: 16,
      flexibleSpace: const GlassBarVeil(),
      title: Row(
        children: [
          const _Brand(width: 30),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      actions: [
        if (_index != 0) _StatusAction(session: session),
        if (_index == 0)
          IconButton(
            tooltip: l10n.t('device.refreshHint'),
            onPressed: session.connected ? session.refreshBattery : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        const SizedBox(width: 6),
      ],
    );
  }

  Widget _buildWideBody(
    String title,
    Widget body,
    double maxWidth,
    List<GlassDestination> destinations,
  ) {
    return SafeArea(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 0, 12),
            child: GlassSidebar(
              index: _index,
              onSelected: _select,
              destinations: destinations,
              leading: const _Brand(width: 44),
            ),
          ),
          Expanded(
            child: Column(
              children: [
                _Header(
                  title: title,
                  session: session,
                  showRefresh: _index == 0,
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxWidth),
                      child: body,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand({required this.width});

  final double width;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: width,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [FitColors.accentLight, FitColors.accent, FitColors.accentDeep],
        ),
        borderRadius: BorderRadius.circular(width * 0.3),
        border: Border.all(
          width: 1,
          color: Colors.white.withValues(alpha: 0.35),
        ),
        boxShadow: [
          BoxShadow(
            color: FitColors.accent.withValues(alpha: 0.32),
            blurRadius: 16,
            spreadRadius: -2,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Icon(
        Icons.graphic_eq_rounded,
        size: width * 0.54,
        color: Colors.white,
      ),
    );
  }
}

class _StatusAction extends StatelessWidget {
  const _StatusAction({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    if (session.phase == SessionPhase.connecting) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 12),
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (!session.connected) {
      return const SizedBox.shrink();
    }
    final battery = session.device?.battery;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: StatusChip(
        label: battery == null ? '--' : '$battery%',
        color: battery != null && battery <= 20 ? FitColors.warning : FitColors.success,
        icon: Icons.battery_std_rounded,
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.session,
    required this.showRefresh,
  });

  final String title;
  final Session session;
  final bool showRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = FitTheme.isDark(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 12, 18, 4),
      child: GlassSurface(
        radius: 20,
        blur: GlassBlur.bar,
        optics: GlassOptics.pill(dark),
        tint: dark ? const Color(0xFF131924) : const Color(0xFFFAFAFC),
        tintAlpha: dark ? 0.44 : 0.50,
        padding: const EdgeInsets.fromLTRB(18, 6, 8, 6),
        child: Row(
          children: [
            Text(title, style: theme.textTheme.headlineSmall),
            const Spacer(),
            _StatusAction(session: session),
            if (showRefresh)
              IconButton(
                tooltip: session.l10n.t('device.refreshHint'),
                onPressed: session.connected ? session.refreshBattery : null,
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
          ],
        ),
      ),
    );
  }
}
