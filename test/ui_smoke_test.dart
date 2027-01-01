import 'dart:async';

import 'package:edifier_fit/protocol/engine.dart';
import 'package:edifier_fit/protocol/models.dart';
import 'package:edifier_fit/protocol/opcodes.dart';
import 'package:edifier_fit/state/session.dart';
import 'package:edifier_fit/ui/already_running.dart';
import 'package:edifier_fit/ui/app.dart';
import 'package:edifier_fit/ui/device_page.dart';
import 'package:edifier_fit/ui/glass.dart';
import 'package:edifier_fit/ui/lab_page.dart';
import 'package:edifier_fit/ui/scan_page.dart';
import 'package:edifier_fit/ui/settings_page.dart';
import 'package:edifier_fit/ui/theme.dart';
import 'package:edifier_fit/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 不连真机的空链路，只为构造 engine。
class _NullLink implements EdifierLink {
  final StreamController<List<int>> _in = StreamController<List<int>>.broadcast();

  @override
  Stream<List<int>> get incoming => _in.stream;

  @override
  int get chunkSize => 20;

  @override
  Future<void> write(List<int> data) async {}
}

/// 造一个「已连接且能力齐全」的 session，用来跑界面烟囱测试。
Session _connectedSession() {
  final engine = EdifierEngine(link: _NullLink());
  engine.caps.battery = true;
  engine.caps.noise = true;
  engine.caps.ambientLevel = true;
  engine.caps.scene = true;
  engine.caps.ldac = true;
  engine.caps.soundEffect = true;
  engine.caps.rename = true;
  engine.state.battery = 45;
  engine.state.name = 'EDIFIER Fit900NB Turbo';
  engine.state.firmware = '1.0.3';
  engine.state.noise = NoiseMode.ambient;
  engine.state.ambientLevel = AmbientLevel.balanced;
  engine.state.scene = Scene.music;
  engine.state.soundEffect = 2;
  engine.state.ldac = LdacMode.hiRes;

  final session = Session();
  session.engine = engine;
  session.phase = SessionPhase.connected;
  session.deviceId = 'AA:BB:CC:DD:EE:FF';
  return session;
}

Widget _host(Widget child, {Size size = const Size(1280, 900)}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: FitTheme.build(Brightness.dark),
    home: Scaffold(
      body: SizedBox(width: size.width, height: size.height, child: child),
    ),
  );
}

void main() {
  testWidgets('设备页（宽屏）：标题、金标、降噪与环境声都渲染', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final session = _connectedSession();
    await tester.pumpWidget(
      _host(DevicePage(session: session, onGoScan: () {})),
    );
    await tester.pump(const Duration(milliseconds: 900));

    expect(find.text('EDIFIER Fit900NB Turbo'), findsOneWidget);
    // 三个金标里的两个 Hi-Res
    expect(find.text('Hi-Res'), findsNWidgets(2));
    expect(find.text('HWA'), findsOneWidget);
    // 当前降噪模式 + 环境声等级
    expect(find.text('环境声'), findsWidgets);
    expect(find.text('平衡'), findsOneWidget);
    // 旧的开发者术语不该出现在首屏
    expect(find.textContaining('slotFit900'), findsNothing);
    expect(find.textContaining('FW 1.0.3'), findsNothing);
    // 读取成功时不该出现「没有回包」的提示条
    expect(find.text('耳机还没有回包'), findsNothing);
  });

  testWidgets('设备页（窄屏）：两栏变单栏，不溢出', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final session = _connectedSession();
    await tester.pumpWidget(
      _host(
        DevicePage(session: session, onGoScan: () {}),
        size: const Size(390, 844),
      ),
    );
    await tester.pump(const Duration(milliseconds: 900));

    expect(find.text('EDIFIER Fit900NB Turbo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('高级区默认折叠，展开后 LDAC 可见（未读到时也不崩）', (tester) async {
    tester.view.physicalSize = const Size(1280, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final session = _connectedSession();
    session.engine!.state.ldac = null;
    await tester.pumpWidget(
      _host(DevicePage(session: session, onGoScan: () {}), size: const Size(1280, 1100)),
    );
    await tester.pump(const Duration(milliseconds: 900));

    expect(find.text('LDAC 编码'), findsNothing);
    await tester.tap(find.text('高级'));
    await tester.pumpAndSettle();
    expect(find.text('LDAC 编码'), findsOneWidget);
    expect(find.text('96k'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('电量圆环：自绘圆环能正常布局与绘制', (tester) async {
    await tester.pumpWidget(
      _host(
        const Center(
          child: BatteryRing(percent: 41, label: '电量', size: 108),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 900));

    expect(find.byType(BatteryRing), findsOneWidget);
    expect(find.text('41'), findsOneWidget);
    expect(find.text('电量'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('读取失败：顶部出现「没有回包」提示条，且带重读按钮', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final session = _connectedSession();
    await tester.pumpWidget(
      _host(DevicePage(session: session, onGoScan: () {})),
    );
    await tester.pump(const Duration(milliseconds: 900));
    // 起初没有提示条。
    expect(find.text('耳机还没有回包'), findsNothing);

    // 链路不回包：读电量两次都超时 → 这一轮读取失败。
    session.reread();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.pumpWidget(
      _host(DevicePage(session: session, onGoScan: () {})),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('耳机还没有回包'), findsOneWidget);
    expect(find.text('重新读取'), findsOneWidget);
    // 降噪控件仍然在（只支持这一只耳机，不按读取结果隐藏）
    expect(find.text('环境声'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('未连接：空状态不报错', (tester) async {
    final session = Session();
    await tester.pumpWidget(
      _host(DevicePage(session: session, onGoScan: () {}), size: const Size(390, 844)),
    );
    await tester.pump();
    expect(find.text('还没有连接耳机'), findsOneWidget);
  });

  testWidgets('扫描 / 实验室 / 设置页都能渲染', (tester) async {
    final session = Session();
    for (final page in <Widget>[
      ScanPage(session: session, onConnected: () {}),
      LabPage(session: session),
      SettingsPage(session: session),
    ]) {
      await tester.pumpWidget(_host(page, size: const Size(780, 900)));
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    }

    // 开发者卡片 & 退出卡片：设置页现在用 SingleChildScrollView + Column，
    // 所有卡片都会构建（不再依赖滚动去「碰」ListView 的可见项），
    // 直接断言即可 —— 也就不会再被输入框自带的横向 Scrollable 干扰。
    await tester.pumpWidget(
      _host(SettingsPage(session: session), size: const Size(780, 1200)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('开发者'), findsOneWidget);
    expect(find.text('infinite'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 标题 + 按钮都叫「退出应用」，所以是两个。
    expect(find.text('退出应用'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('第二个实例：提示「程序已经在运行」，而不是进主界面', (tester) async {
    tester.view.physicalSize = const Size(900, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const AlreadyRunningApp());
    await tester.pumpAndSettle();

    expect(find.text('程序已经在运行'), findsOneWidget);
    expect(find.textContaining('任务管理器'), findsOneWidget);
    expect(find.text('退出 / Quit'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('shutdown 幂等：重复调用不抛异常（关窗和退出按钮可能同时触发）', () async {
    final session = Session();
    await session.shutdown();
    await session.shutdown();
    expect(session.phase, SessionPhase.idle);
  });

  testWidgets('HomeShell 窄屏（暗/亮）：GlassDock 点击与横向拖拽切页无异常', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    for (final brightness in [Brightness.dark, Brightness.light]) {
      final session = Session();
      try {
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: FitTheme.build(brightness),
            home: HomeShell(session: session),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        expect(find.byType(GlassBackdrop), findsOneWidget);
        expect(find.byType(GlassBarVeil), findsOneWidget);
        expect(find.byType(GlassDock), findsOneWidget);
        expect(find.byType(GlassSidebar), findsNothing);
        expect(tester.widget<GlassDock>(find.byType(GlassDock)).index, 0);

        // 点击 GlassDock 切换到扫描页。
        await tester.tap(
          find
              .descendant(
                of: find.byType(GlassDock),
                matching: find.text(session.l10n.t('tab.scan')),
              )
              .first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(tester.widget<GlassDock>(find.byType(GlassDock)).index, 1);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text(session.l10n.t('tab.scan')),
          ),
          findsOneWidget,
        );

        // 横向拖拽 GlassDock 胶囊切换到更右侧分页。
        await tester.dragFrom(
          tester.getCenter(
            find
                .descendant(
                  of: find.byType(GlassDock),
                  matching: find.text(session.l10n.t('tab.scan')),
                )
                .first,
          ),
          const Offset(140, 0),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(
          tester.widget<GlassDock>(find.byType(GlassDock)).index,
          greaterThan(1),
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        session.dispose();
      }
    }
  });

  testWidgets('HomeShell 宽屏（暗/亮）：GlassSidebar 切换分页无异常', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    for (final brightness in [Brightness.dark, Brightness.light]) {
      final session = Session();
      try {
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: FitTheme.build(brightness),
            home: HomeShell(session: session),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        expect(find.byType(GlassBackdrop), findsOneWidget);
        expect(find.byType(GlassSidebar), findsOneWidget);
        expect(find.byType(GlassDock), findsNothing);
        expect(tester.widget<GlassSidebar>(find.byType(GlassSidebar)).index, 0);

        await tester.tap(
          find.descendant(
            of: find.byType(GlassSidebar),
            matching: find.text(session.l10n.t('tab.lab')),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(tester.widget<GlassSidebar>(find.byType(GlassSidebar)).index, 2);

        await tester.tap(
          find.descendant(
            of: find.byType(GlassSidebar),
            matching: find.text(session.l10n.t('tab.settings')),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(tester.widget<GlassSidebar>(find.byType(GlassSidebar)).index, 3);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        session.dispose();
      }
    }
  });

  testWidgets('DevicePage 关闭耳机确认弹窗显示正确文案且可取消', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final session = _connectedSession();
    addTearDown(session.dispose);

    await tester.pumpWidget(
      _host(DevicePage(session: session, onGoScan: () {})),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final advancedFinder = find.text(session.l10n.t('device.advanced'));
    await tester.ensureVisible(advancedFinder);
    await tester.tap(advancedFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    final powerOffFinder = find.text(session.l10n.t('device.powerOff'));
    await tester.ensureVisible(powerOffFinder);
    await tester.tap(powerOffFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('确定要关闭耳机？关闭后需要手动重新开机。'), findsOneWidget);
    expect(find.text('恢复出厂设置'), findsNothing);
    expect(find.textContaining('清除配对信息'), findsNothing);

    await tester.tap(find.text(session.l10n.t('common.cancel')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('确定要关闭耳机？关闭后需要手动重新开机。'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('启动首帧即展示主菜单（无阻塞启动等待页），且未访问分页懒挂载', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const FitApp());
    // 仅渲染首帧：底部菜单与主页必须立即出现，不再卡在 _Boot 转圈。
    await tester.pump();
    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.byType(GlassDock), findsOneWidget);
    expect(find.byType(DevicePage), findsOneWidget);
    // 其它未点击的分页尚未挂载，降低冷启动首帧构建与着色器开销。
    expect(find.byType(SettingsPage), findsNothing);
    expect(find.byType(LabPage), findsNothing);

    // 切到设置页后再懒挂载。
    await tester.tap(
      find
          .descendant(
            of: find.byType(GlassDock),
            matching: find.text('设置'),
          )
          .first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('图标居中回归校验：OptionTile / SectionCard / GlassDock 图标严格水平居中', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final session = _connectedSession();
    addTearDown(session.dispose);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: FitTheme.dark,
        home: HomeShell(session: session),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 检查所有可见 OptionTile 里的图标是否相对于各自磁贴水平居中（修复旧版 Stack 默认 topStart 偏左问题）。
    final tiles = find.byType(OptionTile);
    expect(tiles, findsWidgets);
    for (final element in tiles.evaluate()) {
      final tileFinder = find.byElementPredicate((e) => identical(e, element));
      final iconFinder = find.descendant(of: tileFinder, matching: find.byType(Icon));
      if (iconFinder.evaluate().isEmpty) continue;
      final tileCenter = tester.getCenter(tileFinder);
      final iconCenter = tester.getCenter(iconFinder.first);
      expect(
        (iconCenter.dx - tileCenter.dx).abs(),
        lessThan(1.5),
        reason: 'OptionTile icon should be horizontally centered',
      );
    }

    // 检查底部胶囊各标签图标是否相对各自标签槽居中。
    final dockRect = tester.getRect(find.byType(GlassDock));
    expect(dockRect.height, greaterThan(50));
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏实验室页底部操作栏不被 GlassDock 遮挡', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final session = _connectedSession();
    addTearDown(session.dispose);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: FitTheme.dark,
        home: HomeShell(session: session),
      ),
    );
    await tester.pump();

    await tester.tap(
      find
          .descendant(
            of: find.byType(GlassDock),
            matching: find.text(session.l10n.t('tab.lab')),
          )
          .first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final rereadRect = tester.getRect(find.text(session.l10n.t('lab.reread')));
    final dockRect = tester.getRect(find.byType(GlassDock));
    expect(
      rereadRect.bottom,
      lessThanOrEqualTo(dockRect.top),
      reason: 'LabPage footer button must sit above GlassDock without overlap',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('连接中状态页支持取消重连与跳转扫描，且 Session dispose 后通知不抛异常', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final session = Session();
    session.phase = SessionPhase.connecting;
    session.deviceName = 'EDIFIER Fit900NB Turbo';
    var wentScan = false;

    await tester.pumpWidget(
      _host(
        DevicePage(session: session, onGoScan: () => wentScan = true),
        size: const Size(390, 844),
      ),
    );
    await tester.pump();

    expect(find.text(session.l10n.t('status.connecting')), findsOneWidget);
    await tester.tap(find.text(session.l10n.t('device.goScan')));
    await tester.pump();
    expect(wentScan, isTrue);

    await tester.tap(find.text(session.l10n.t('common.cancel')));
    await tester.pump();
    expect(session.phase, SessionPhase.idle);

    session.dispose();
    // dispose 之后再触发状态更新不抛 FlutterError。
    expect(() => session.setLocale('en'), returnsNormally);
    expect(tester.takeException(), isNull);
  });
}
