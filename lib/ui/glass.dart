import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

import 'dock_lens.dart';
import 'glass_render.dart';
import 'theme.dart';

/// 液态玻璃的公共数值。
///
/// 参考 FlClash 的「极致液态玻璃」：玻璃不是一块半透明色块，而是
/// **一块有厚度的透镜**：边缘斜面把背后的画面折进来（带色散），
/// 中间轻磨砂 + 提饱和 + 染色，最外一圈镜面高光和 0.67 dp 暗线。
///
/// 0.9 起磨砂半径整体调小：模糊太重时，折射和色散都会被糊掉，
/// 玻璃又退回成「一块灰卡片」。可读性改由着色器里的染色来保证。
class GlassBlur {
  /// 卡片：轻磨砂，背后色光的形状还能隐约看出来。
  static const double card = 6;

  /// 顶栏 / 底部胶囊：几乎透明，主要靠折射和色散出效果。
  static const double bar = 4;

  /// 主卡（设备信息）：背景里的一团蓝光需要被「折」进来。
  static const double hero = 7;
}

class GlassMotion {
  static const Duration fast = Duration(milliseconds: 180);
  static const Duration page = Duration(milliseconds: 300);
  static const Duration dock = Duration(milliseconds: 360);
  static const Duration fade = Duration(milliseconds: 220);

  /// `MediaQuery.disableAnimations`（Android 的「移除动画」/ iOS 的减弱动态效果）。
  static bool reduce(BuildContext context) =>
      MediaQuery.maybeOf(context)?.disableAnimations ?? false;
}

/// 玻璃面板：从共享纹理里采样（折射 + 色散 + 磨砂 + 染色 + 镜面）。
///
/// 结构（从外到内）：
/// 1. 外阴影（浅色主题是一层很淡的落影，深色主题等于给玻璃一个落点）；
/// 2. [CustomPaint] + [GlassPanePainter]：按面板自己的屏幕位置，
///    从 [GlassTextures] 的纹理里采样。0.9 起**染色也在着色器里做**，
///    所以镜面高光和色散边压在染色上面，玻璃不再像蒙了一层雾；
/// 3. 一层很淡的斜向光泽（着色器可用时）或完整的染色渐变（不可用时的兜底）；
/// 4. [Material]：让 [InkWell] 的水波画在染色层**之上**，不会被玻璃盖住；
/// 5. [CustomPaint]：细镜面圈 + 一道光谱色的折射边（色散的「余晖」）。
class GlassSurface extends StatefulWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = FitRadius.card,
    this.blur = GlassBlur.card,
    this.tint,
    this.tintAlpha,
    this.gradient,
    this.padding,
    this.rim = true,
    this.shadow = true,
    this.ink = true,
    this.refraction,
    this.optics,
    this.source = GlassSourceKind.backdrop,
  });

  final Widget child;
  final double radius;

  /// 磨砂半径：纹理是清晰的，模糊由着色器做，这里给的是采样半径（dp）。
  final double blur;

  /// 玻璃底色。默认深色 `#151C26`、浅色纯白。
  final Color? tint;

  /// 底色透明度（着色器里的染色）。默认深色 0.50、浅色 0.46。
  final double? tintAlpha;

  /// 自定义染色渐变：着色器可用时只保留它的一小部分当光泽，
  /// 不可用时按原样铺满（兜底）。
  final Gradient? gradient;

  final EdgeInsetsGeometry? padding;

  /// 是否画镜面描边。
  final bool rim;

  /// 是否画外阴影。
  final bool shadow;

  /// 是否插入一层透明 [Material]（给水波、[InkWell] 用）。
  final bool ink;

  /// 折射深度（dp）。空时用 [optics] 的值；传 0 表示只要磨砂、不要弯折。
  final double? refraction;

  /// 光学参数。空时用 [GlassOptics.card]。
  final GlassOptics? optics;

  /// 从哪张纹理里取背景：
  /// * [GlassSourceKind.backdrop] —— 卡片、面板（背后是背景色光）；
  /// * [GlassSourceKind.content] —— 底部胶囊（背后是滚动的内容 + 色光）。
  final GlassSourceKind source;

  @override
  State<GlassSurface> createState() => _GlassSurfaceState();
}

class _GlassSurfaceState extends State<GlassSurface> {
  /// 面板自己的 render object：绘制时用它把「全局坐标」换算成纹理坐标。
  final GlobalKey _paneKey = GlobalKey();

  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    if (_shader != null) return;
    GlassPaneProgram.warmUp();
    // 先同步取一次：着色器已经预热好时，这里直接就拿到了，
    // 不需要在 initState 里 setState（那会多排一次构建）。
    _shader = GlassPaneProgram.create();
    if (_shader != null) return;
    GlassPaneProgram.whenReady(() {
      if (!mounted) return;
      setState(() => _shader = GlassPaneProgram.create());
    });
  }

  @override
  void dispose() {
    try {
      _shader?.dispose();
    } catch (_) {
      // 引擎已经回收时忽略。
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = FitTheme.isDark(context);
    final shape = BorderRadius.circular(widget.radius);
    final base = widget.tint ?? (dark ? const Color(0xFF151C26) : Colors.white);
    final alpha = widget.tintAlpha ?? (dark ? 0.50 : 0.46);

    var optics = widget.optics ?? GlassOptics.card(dark);
    if (widget.refraction != null) {
      optics = optics.copyWith(
        refraction: widget.refraction,
        // 不弯折时色散也没有意义（没有折射就没有分光）。
        dispersion: widget.refraction == 0 ? 0 : null,
      );
    }
    // 磨砂和折射都是 0：没有东西要采样，玻璃层就是一层「清晰的背景拷贝」，
    // 既多一次纹理采样又没有观感收益 —— 直接省掉（扫描页列表项就是这种）。
    final realGlass = widget.blur > 0 || optics.refraction != 0;
    // 着色器在场时，染色已经在玻璃里了；外层只留一层淡淡的光泽。
    final shaded = realGlass && _shader != null;

    final Gradient fill;
    if (widget.gradient != null) {
      fill = shaded ? widget.gradient!.scale(0.30) : widget.gradient!;
    } else if (shaded) {
      fill = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0, 0.45, 1],
        colors: [
          Colors.white.withValues(alpha: dark ? 0.045 : 0.16),
          Colors.white.withValues(alpha: 0),
          base.withValues(alpha: dark ? 0.06 : 0.04),
        ],
      );
    } else {
      final a = realGlass ? (alpha + 0.14).clamp(0.0, 0.92) : alpha;
      fill = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          base.withValues(alpha: math.min(1.0, a + 0.08)),
          base.withValues(alpha: math.max(0.0, a - 0.10)),
        ],
      );
    }

    // padding 必须在染色层**里面**：否则内边距那一条不会被玻璃盖住。
    final body = widget.padding == null
        ? widget.child
        : Padding(padding: widget.padding!, child: widget.child);
    final content = DecoratedBox(
      decoration: BoxDecoration(gradient: fill),
      child: widget.ink
          ? Material(type: MaterialType.transparency, child: body)
          : body,
    );

    Widget surface = Stack(
      key: _paneKey,
      children: [
        // 1. 玻璃：从共享纹理里采样，永远在内容下面。
        if (realGlass)
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRRect(
                borderRadius: shape,
                child: GlassPaneMotionRepaint(
                  child: CustomPaint(
                    painter: GlassPanePainter(
                      target: _paneKey,
                      source: widget.source,
                      radius: widget.radius,
                      frost: widget.blur,
                      tint: base,
                      tintAlpha: alpha,
                      dark: dark,
                      optics: optics,
                      shaderProvider: () => _shader,
                      screenDpr: (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0)
                          .clamp(1.0, 2.0)
                          .toDouble(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        // 2. 光泽 / 兜底染色 + 内容
        ClipRRect(
          borderRadius: shape,
          clipBehavior: Clip.antiAlias,
          child: content,
        ),
      ],
    );

    if (widget.rim) {
      surface = CustomPaint(
        foregroundPainter: _GlassRimPainter(
          radius: widget.radius,
          dark: dark,
          // 着色器已经画了定向高光和暗线，这里只补一圈细边和光谱余晖。
          strength: shaded ? 0.5 : 1.0,
          spectral: optics.dispersion > 0 ? (shaded ? 1.0 : 0.6) : 0.0,
        ),
        child: surface,
      );
    }

    if (widget.shadow) {
      surface = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: shape,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.34 : 0.08),
              blurRadius: 36,
              spreadRadius: -12,
              offset: const Offset(0, 16),
            ),
            // 贴地的一圈窄影：玻璃「落」在背景上，而不是飘着。
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.18 : 0.035),
              blurRadius: 6,
              spreadRadius: -2,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: surface,
      );
    }
    return surface;
  }
}

/// 光谱色：色散边、透镜边用的那一圈彩虹（低饱和、低透明度）。
const List<Color> kGlassSpectrum = [
  Color(0xFF6EE7FF), // 青
  Color(0xFF8B7CFF), // 蓝紫
  Color(0xFFFF7AD9), // 品红
  Color(0xFFFFC46B), // 琥珀
  Color(0xFF7CFFB2), // 薄荷
  Color(0xFF6EE7FF), // 回到青，首尾相接
];

const List<double> kGlassSpectrumStops = [0.0, 0.2, 0.4, 0.6, 0.8, 1.0];

/// 小号玻璃片：降噪 / 场景 / 音效的选项按钮、实验室快捷指令都用它。
///
/// 和 [GlassSurface] 不同，这里**不做纹理采样**：这些块本来就叠在玻璃卡片上，
/// 一屏几十个采样面板在手机上很贵。液态感来自这几层：
/// 半透明渐变 + 顶部弧形高光 + 定向镜面圈 + 选中时的品牌色辉光和光谱色散边。
class GlassChipSurface extends StatelessWidget {
  const GlassChipSurface({
    super.key,
    required this.child,
    this.radius = FitRadius.tile,
    this.selected = false,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final double radius;
  final bool selected;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final dark = FitTheme.isDark(context);
    final accent = FitTheme.accentOf(context);
    final fill = selected
        ? [
            // 选中：品牌色被「折」进玻璃里，上亮下暗。
            accent.withValues(alpha: dark ? 0.36 : 0.22),
            accent.withValues(alpha: dark ? 0.12 : 0.06),
          ]
        : dark
            ? [
                Colors.white.withValues(alpha: 0.10),
                Colors.white.withValues(alpha: 0.025),
              ]
            : [
                Colors.white.withValues(alpha: 0.80),
                Colors.white.withValues(alpha: 0.42),
              ];
    final shape = BorderRadius.circular(radius);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        borderRadius: shape,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: fill,
        ),
        boxShadow: [
          if (selected) ...[
            BoxShadow(
              color: accent.withValues(alpha: dark ? 0.34 : 0.22),
              blurRadius: 18,
              spreadRadius: -6,
              offset: const Offset(0, 6),
            ),
            // 很淡的一圈彩色余晖：选中的玻璃把光散开了。
            BoxShadow(
              color: const Color(0xFF8B7CFF).withValues(alpha: dark ? 0.12 : 0.08),
              blurRadius: 22,
              spreadRadius: -8,
              offset: const Offset(4, 2),
            ),
          ] else
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.20 : 0.05),
              blurRadius: 12,
              spreadRadius: -6,
              offset: const Offset(0, 5),
            ),
        ],
      ),
      child: CustomPaint(
        foregroundPainter: _ChipRimPainter(
          radius: radius,
          dark: dark,
          selected: selected,
          accent: accent,
        ),
        child: ClipRRect(
          borderRadius: shape,
          child: Stack(
            children: [
              // 顶部弧形高光：像玻璃表面反射的天光。
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(-0.4, -1.35),
                        radius: 1.25,
                        colors: [
                          Colors.white.withValues(alpha: dark ? 0.16 : 0.62),
                          Colors.white.withValues(alpha: 0),
                        ],
                        stops: const [0, 0.7],
                      ),
                    ),
                  ),
                ),
              ),
              // 底部压一点暗：玻璃有厚度。
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.6, 1],
                        colors: [
                          Colors.black.withValues(alpha: 0),
                          Colors.black.withValues(alpha: dark ? 0.12 : 0.03),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(padding: padding, child: child),
            ],
          ),
        ),
      ),
    );
  }
}

/// 玻璃片的边：左上亮、右下有一道弱透射光；选中时加一圈光谱色散边。
class _ChipRimPainter extends CustomPainter {
  const _ChipRimPainter({
    required this.radius,
    required this.dark,
    required this.selected,
    required this.accent,
  });

  final double radius;
  final bool dark;
  final bool selected;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular(math.max(0.0, radius - 0.5)),
    );

    // 1. 定向镜面圈。
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          selected
              ? [
                  Colors.white.withValues(alpha: dark ? 0.55 : 0.95),
                  accent.withValues(alpha: dark ? 0.40 : 0.32),
                  Colors.white.withValues(alpha: dark ? 0.28 : 0.60),
                ]
              : dark
                  ? [
                      Colors.white.withValues(alpha: 0.30),
                      Colors.white.withValues(alpha: 0.05),
                      Colors.white.withValues(alpha: 0.14),
                    ]
                  : [
                      Colors.white.withValues(alpha: 1.0),
                      Colors.black.withValues(alpha: 0.05),
                      Colors.white.withValues(alpha: 0.70),
                    ],
          const [0, 0.55, 1],
        ),
    );

    // 2. 选中：一圈光谱色散边（沿边旋转的彩虹，透明度很低）。
    if (selected) {
      canvas.drawRRect(
        rrect.deflate(1.2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..shader = SweepGradient(
            colors: [
              for (final c in kGlassSpectrum)
                c.withValues(alpha: dark ? 0.42 : 0.50),
            ],
            stops: kGlassSpectrumStops,
            transform: const GradientRotation(-math.pi * 0.75),
          ).createShader(rect),
      );
    }
  }

  @override
  bool shouldRepaint(_ChipRimPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.dark != dark ||
      oldDelegate.selected != selected ||
      oldDelegate.accent != accent;
}

/// 按下去轻微缩小：玻璃被手指压下去的那一下。
///
/// 用 [Listener] 而不是 [GestureDetector]：后者会和内部的 [InkWell] 抢手势，
/// 导致偶发的「点一下没反应」。
class GlassPressScale extends StatefulWidget {
  const GlassPressScale({super.key, required this.child, this.scale = 0.97});

  final Widget child;
  final double scale;

  @override
  State<GlassPressScale> createState() => _GlassPressScaleState();
}

class _GlassPressScaleState extends State<GlassPressScale> {
  bool _down = false;

  void _set(bool value) {
    if (_down == value) return;
    setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: const Duration(milliseconds: 130),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// 顶栏的磨砂底：和 [GlassSurface] 同源，但没有圆角和阴影，
/// 用来铺满 [AppBar.flexibleSpace]。
///
/// 采样的是 `backdrop` 纹理：body 在 AppBar **下面**（Scaffold 没有
/// `extendBodyBehindAppBar`），顶栏背后只有背景，采内容纹理只会钳到第一行像素。
/// 纹理没准备好时退化成半透明纯色，**不是** `BackdropFilter`：
/// 0.8.11–0.8.17 的闪屏，根源就是 `BackdropFilter` 的图层在重建。
class GlassBarVeil extends StatelessWidget {
  const GlassBarVeil({
    super.key,
    this.blur = 10,
    this.source = GlassSourceKind.backdrop,
  });

  final double blur;
  final GlassSourceKind source;

  @override
  Widget build(BuildContext context) {
    final dark = FitTheme.isDark(context);
    final tint = dark ? const Color(0xFF0B0F14) : const Color(0xFFF7F8FB);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            width: 0.67,
            color: dark
                ? Colors.white.withValues(alpha: 0.12)
                : Colors.black.withValues(alpha: 0.08),
          ),
        ),
      ),
      child: GlassSurface(
        radius: 0,
        blur: blur,
        tint: tint,
        tintAlpha: dark ? 0.46 : 0.50,
        // 铺满的顶栏没有边可折：只要磨砂 + 鲜艳度，不画高光和暗线。
        optics: GlassOptics.flat(dark),
        source: source,
        rim: false,
        shadow: false,
        ink: false,
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// 背景：深色/珠光渐变 + 五团缓慢漂移的极光色光 + 极淡棱镜焦散带。
///
/// 玻璃要「有东西可以折」才像玻璃。静止的纯色背景上，模糊和半透明
/// 看起来和一块灰卡片没有区别。色光很慢（36 秒一圈）、幅度很小，
/// 不抢内容，但让玻璃边缘一直在轻轻变化。
class GlassBackdrop extends StatefulWidget {
  const GlassBackdrop({super.key, required this.child});

  final Widget child;

  /// 需要完全静止时置 true（截图、测试、省电模式）。
  static bool freezeMotion = false;

  /// `flutter test` 会在子进程环境里写 `FLUTTER_TEST=true`。
  static final bool _inTest = _detectTest();

  static bool _detectTest() {
    try {
      return Platform.environment['FLUTTER_TEST'] == 'true';
    } catch (_) {
      // 拿不到环境变量（受限的嵌入式运行时）就当不是测试。
      return false;
    }
  }

  /// 背板是 36 秒一圈、永不停止的动画。`pumpAndSettle()` 等的就是
  /// 「没有待处理的帧」，只要它还在跑就一定会超时，所以测试里不启动。
  static bool motionFrozen() => freezeMotion || _inTest;

  @override
  State<GlassBackdrop> createState() => _GlassBackdropState();
}

class _GlassBackdropState extends State<GlassBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 36),
  )..addListener(_onTick);

  /// 上一次真正重画的时间点（毫秒）。
  int _lastPaint = -1000;

  /// 重画间隔。36 秒走完一圈，200 ms 一次的位移只有零点几像素。
  /// 背景一变，玻璃采样到的纹理就要重新截一次（8 帧一次），
  /// 所以这里不能太快：5 fps 已经看不出顿，再快只是白烧电。
  static const int _paintIntervalMs = 200;

  int get _nowMs => (_controller.value * 36000).round();

  void _onTick() {
    final now = _nowMs;
    if ((now - _lastPaint).abs() < _paintIntervalMs) return;
    _lastPaint = now;
    if (mounted) setState(() {});
  }

  bool get _frozen =>
      GlassBackdrop.motionFrozen() || GlassMotion.reduce(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 系统开了「移除动画」就停在静止状态：省电，也不给前庭敏感的人添麻烦。
    if (_frozen) {
      if (_controller.isAnimating) _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTick);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = FitTheme.isDark(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        // 整个背景层被截成一张纹理，所有卡片从这里采样。
        // 只包背景（不含页面内容）—— 所以卡片永远不会采样到卡片，没有反馈。
        // 背景只有平滑渐变，0.5 倍纹理肉眼看不出差别，显存约为原来的 1/9～1/16；
        // interval: 1 能在背景重画的同一帧截图，不再硬撑出额外几帧。
        GlassCapture(
          kind: GlassSourceKind.backdrop,
          interval: 1,
          pixelRatio: 0.5,
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: dark
                        ? const [Color(0xFF070B12), Color(0xFF0B121D), Color(0xFF080C14)]
                        : const [Color(0xFFF3F6FC), Color(0xFFEAF0FA), Color(0xFFF6F2FA)],
                  ),
                ),
              ),
              LayoutBuilder(
                builder: (context, constraints) {
                  final t = _controller.value;
                  final w = constraints.maxWidth;
                  final h = constraints.maxHeight;
                  double drift(double phase) =>
                      math.sin((t + phase) * 2 * math.pi);
                  // 色光、棱镜带、反光和暗角合成一个 CustomPaint：原来是多个全屏图层，
                  // 每层都要单独合成一次；合成后减少层数与重绘调度。
                  // 这里**不能**再套 RepaintBoundary：
                  // 采集边界（GlassCapture）要靠子树重绘来知道「背景变了」，
                  // 中间隔一层边界，外面就永远收不到通知，纹理停在第 1 帧。
                  return CustomPaint(
                    painter: _BackdropPainter(
                      progress: t,
                      dark: dark,
                      glows: [
                        // 右上：品牌蓝主光
                        (
                          center: Offset(
                            w * 0.46 + drift(0.0) * w * 0.06 + w * 0.475,
                            -h * 0.18 + drift(0.25) * h * 0.05 + w * 0.475,
                          ),
                          radius: w * 0.52,
                          color: FitColors.accent,
                          alpha: dark ? 0.42 : 0.30,
                        ),
                        // 左中：青蓝
                        (
                          center: Offset(
                            -w * 0.40 + drift(0.5) * w * 0.06 + w * 0.44,
                            h * 0.30 + drift(0.75) * h * 0.05 + w * 0.44,
                          ),
                          radius: w * 0.48,
                          color: FitColors.auroraCyan,
                          alpha: dark ? 0.26 : 0.24,
                        ),
                        // 中右：蓝紫
                        (
                          center: Offset(
                            w * 0.78 + drift(0.35) * w * 0.07,
                            h * 0.52 + drift(0.1) * h * 0.05,
                          ),
                          radius: w * 0.42,
                          color: FitColors.auroraViolet,
                          alpha: dark ? 0.30 : 0.20,
                        ),
                        // 左下：品红（很淡，只给色散一点暖色可分）
                        (
                          center: Offset(
                            w * 0.10 + drift(0.65) * w * 0.06,
                            h * 0.86 + drift(0.9) * h * 0.04,
                          ),
                          radius: w * 0.40,
                          color: FitColors.auroraMagenta,
                          alpha: dark ? 0.16 : 0.13,
                        ),
                        // 底部：香槟金
                        (
                          center: Offset(
                            w * 0.08 + drift(0.2) * w * 0.05 + w * 0.36,
                            h * 0.70 + drift(0.6) * h * 0.05 + w * 0.36,
                          ),
                          radius: w * 0.36,
                          color: FitColors.gold,
                          alpha: dark ? 0.12 : 0.16,
                        ),
                      ],
                    ),
                    child: const SizedBox.expand(),
                  );
                },
              ),
            ],
          ),
        ),
        widget.child,
      ],
    );
  }
}

/// 一团背景色光。
typedef _Glow = ({Offset center, double radius, Color color, double alpha});

/// 背景：极光色光 + 极淡棱镜焦散带 + 斜向反光 + 暗角，一个 painter 画完。
///
/// 合成一层是为了省重绘：背景每 200 ms 变一次，纹理在重画当帧以 0.5 倍率重截，
/// 图层越少、合成越轻。
class _BackdropPainter extends CustomPainter {
  const _BackdropPainter({
    required this.progress,
    required this.dark,
    required this.glows,
  });

  /// 0..1 的循环进度。
  final double progress;
  final bool dark;
  final List<_Glow> glows;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;

    // 先画几团色光：越靠边越淡，形成「有东西可折」的底色。
    for (final glow in glows) {
      if (glow.alpha <= 0 || glow.radius <= 0) continue;
      canvas.drawCircle(
        glow.center,
        glow.radius,
        Paint()
          ..shader = ui.Gradient.radial(
            glow.center,
            glow.radius,
            [
              glow.color.withValues(alpha: glow.alpha),
              glow.color.withValues(alpha: glow.alpha * 0.45),
              glow.color.withValues(alpha: 0),
            ],
            const [0.0, 0.42, 1.0],
          ),
      );
    }

    // 极淡的斜向棱镜焦散带（青 → 紫 → 玫红 → 金）：玻璃在折动时始终有彩色流动。
    final causticShift = math.sin(progress * 2 * math.pi) * 0.18;
    final ribbonAlpha = dark ? 0.045 : 0.075;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(size.width * (-0.1 + causticShift), size.height * 0.05),
          Offset(size.width * (1.1 + causticShift), size.height * 0.95),
          [
            Colors.transparent,
            FitColors.auroraCyan.withValues(alpha: ribbonAlpha),
            FitColors.auroraViolet.withValues(alpha: ribbonAlpha * 0.95),
            FitColors.auroraMagenta.withValues(alpha: ribbonAlpha * 0.72),
            FitColors.gold.withValues(alpha: ribbonAlpha * 0.60),
            Colors.transparent,
          ],
          const [0.0, 0.24, 0.44, 0.64, 0.80, 1.0],
        ),
    );

    // 斜向高光带：从左上到右下扫过，位置随进度移动。
    final travel = (progress * 2) % 1.0;
    final center = -0.45 + travel * 1.9;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(size.width * (center - 0.5), -size.height * 0.2),
          Offset(size.width * (center + 0.5), size.height * 1.2),
          [
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: dark ? 0.032 : 0.22),
            Colors.white.withValues(alpha: 0),
          ],
          const [0.0, 0.5, 1.0],
        ),
    );

    // 暗角：四角沉下去，中间的玻璃才「浮」起来。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          rect.center,
          size.longestSide * 0.72,
          [
            Colors.transparent,
            (dark ? Colors.black : const Color(0xFF8C96A8))
                .withValues(alpha: dark ? 0.26 : 0.10),
          ],
          const [0.55, 1.0],
        ),
    );
  }

  @override
  bool shouldRepaint(_BackdropPainter oldDelegate) {
    if (oldDelegate.progress != progress || oldDelegate.dark != dark) return true;
    // 记录类型（record）自带结构化相等，但 `List.==` 比的是引用，
    // 每次 build 都新建一个列表，直接比列表会永远为 true。
    if (oldDelegate.glows.length != glows.length) return true;
    for (var i = 0; i < glows.length; i++) {
      if (oldDelegate.glows[i] != glows[i]) return true;
    }
    return false;
  }
}

/// 一页一个入口，底部胶囊和侧边栏共用。
class GlassDestination {
  const GlassDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// 底部玻璃胶囊。
///
/// 对齐 FlClash 的「液态玻璃」导航条：
/// 1. 选中块（透镜）宽度刚好一个格子，图标和文字都严丝合缝地居中；
/// 2. 透镜用**弹簧**驱动，可以手指左右拖着走，松开吸附到最近的格子；
/// 3. 拖动时按速度横向拉伸、纵向压扁（jelly），并有一道跟着走的高光；
/// 4. 透镜里是同一排内容的**放大**版本（1.16 倍），像一块真的放大镜；
/// 5. 玻璃本身是「外发光 + 亮边 + 内亮线 + 顶部反光 + 底部暗边」几层叠出来的。
class GlassDock extends StatefulWidget {
  const GlassDock({
    super.key,
    required this.index,
    required this.onSelected,
    required this.destinations,
  });

  final int index;
  final ValueChanged<int> onSelected;
  final List<GlassDestination> destinations;

  /// 和 FlClash 的 `_barHeight` 一致。
  static const double _height = 62;

  /// 透镜比胶囊上下各让出这么多，看起来是「浮在里面」。
  /// 不能太大：透镜里是 1.12 倍的放大内容，让太多会把文字裁掉。
  static const double _lensInset = 3;

  @override
  State<GlassDock> createState() => _GlassDockState();
}

class _GlassDockState extends State<GlassDock>
    with TickerProviderStateMixin {
  /// 指尖位置（相对胶囊左上角，dp）。
  final ValueNotifier<Offset?> _glowAt = ValueNotifier<Offset?>(null);

  late final AnimationController _glow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    reverseDuration: const Duration(milliseconds: 460),
  );

  /// 被透镜采样的那一层（胶囊里的一排图标 + 一层底色）。
  final GlobalKey _rowKey = GlobalKey();

  /// 透镜的连续位置（单位是「第几个格子」）。
  late final AnimationController _slide = AnimationController.unbounded(
    vsync: this,
    value: widget.index.toDouble(),
  );

  static final SpringDescription _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 320,
    ratio: 0.86,
  );

  @override
  void initState() {
    super.initState();
    // 预热：第一帧就开始加载，免得第一次滑动时透镜还是静态的。
    DockLensProgram.warmUp();
  }

  @override
  void didUpdateWidget(GlassDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index == oldWidget.index) return;
    _settle(widget.index.toDouble());
  }

  void _settle(double target) => _settleWith(target, _slide.velocity);

  void _settleWith(double target, double velocity) {
    // 甩得越快，起点速度越大：弹簧会顺势多冲一点，再回来。
    _slide.animateWith(
      SpringSimulation(
        _spring,
        _slide.value,
        target,
        velocity.clamp(-24.0, 24.0).toDouble(),
      ),
    );
  }

  @override
  void dispose() {
    _glow.dispose();
    _slide.dispose();
    _glowAt.dispose();
    super.dispose();
  }

  void _touch(Offset at) {
    // Listener 就在内边距里面，localPosition 已经是相对内容区的坐标。
    _glowAt.value = at;
    if (!_glow.isAnimating) _glow.forward();
  }

  void _release() {
    // 只把强度收回，位置留着让光在原地淡掉；否则会「啪」一下消失。
    _glow.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final view = MediaQuery.viewPaddingOf(context);
    final dark = FitTheme.isDark(context);
    final count = widget.destinations.length;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        14 + view.left,
        6,
        14 + view.right,
        math.max(10.0, view.bottom),
      ),
      child: GlassSurface(
        // 胶囊实际高度是 62 + 上下 5 的内边距 = 72，半径取 36 为正圆端。
        radius: GlassDock._height / 2 + 5,
        blur: GlassBlur.bar,
        optics: GlassOptics.pill(dark),
        tint: dark ? const Color(0xFF0E1622) : const Color(0xFFFDFEFF),
        tintAlpha: dark ? 0.36 : 0.42,
        // 胶囊背后是滚动的页面内容，所以从 content 纹理里采样，
        // 列表从底下穿过去时会被真的折进玻璃。
        source: GlassSourceKind.content,
        ink: false,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        child: SizedBox(
          height: GlassDock._height,
          child: count == 0
              ? const SizedBox.shrink()
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final slot = width / count;
                    return Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: (event) => _touch(event.localPosition),
                      onPointerMove: (event) => _touch(event.localPosition),
                      onPointerUp: (_) => _release(),
                      onPointerCancel: (_) => _release(),
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        // 左右拖：透镜跟手走，松手吸附到最近的格子。
                        onHorizontalDragStart: (_) => _slide.stop(),
                        onHorizontalDragUpdate: (details) {
                          if (slot <= 0) return;
                          _slide.value =
                              (_slide.value + details.delta.dx / slot)
                                  .clamp(0.0, (count - 1).toDouble())
                                  .toDouble();
                        },
                        onHorizontalDragEnd: (details) {
                          final target = _slide.value.round();
                          final slotVelocity = slot > 0
                              ? details.velocity.pixelsPerSecond.dx / slot
                              : 0.0;
                          _settleWith(target.toDouble(), slotVelocity);
                          if (target != widget.index) {
                            widget.onSelected(target);
                          }
                        },
                        child: AnimatedBuilder(
                          animation: Listenable.merge([_slide, _glow, _glowAt]),
                          builder: (context, _) {
                            final value = _slide.value
                                .clamp(0.0, (count - 1).toDouble())
                                .toDouble();
                            final velocity = _slide.velocity;
                            // 速度 → 拉伸 / 压扁。
                            final pull =
                                (velocity * 0.020).clamp(-0.14, 0.16).toDouble();
                            final baseWidth = math.max(slot - 8, 48.0);
                            final lensWidth = baseWidth * (1 + pull);
                            final lensHeight =
                                (GlassDock._height - GlassDock._lensInset * 2) *
                                    (1 - pull.abs() * 0.22);
                            final center = slot * (value + 0.5);
                            final left = center - lensWidth / 2;
                            final top = (GlassDock._height - lensHeight) / 2;
                            final lensRect =
                                Rect.fromLTWH(left, top, lensWidth, lensHeight);
                            final lift = (math.max(
                                      pull.abs() / 0.16,
                                      _glow.value * 0.45,
                                    ))
                                .clamp(0.0, 1.0)
                                .toDouble();

                            return Transform.scale(
                              scale: 1 + 0.014 * _glow.value,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  // 1. 指尖的光
                                  if (_glow.value > 0.001 &&
                                      _glowAt.value != null)
                                    Positioned.fill(
                                      child: IgnorePointer(
                                        child: CustomPaint(
                                          painter: _TouchGlowPainter(
                                            center: _glowAt.value,
                                            strength: _glow.value,
                                            dark: dark,
                                          ),
                                        ),
                                      ),
                                    ),
                                  // 2. 透镜底层：凸起玻璃水滴，把底下内容与极光向外折射
                                  Positioned.fromRect(
                                    rect: lensRect,
                                    child: IgnorePointer(
                                      child: _DockGlassLens(
                                        dark: dark,
                                        radius: lensHeight / 2,
                                        lift: lift,
                                        position: lensRect.topLeft,
                                      ),
                                    ),
                                  ),
                                  // 3. 胶囊内容（透明底，方便透镜直接透出背后内容；
                                  //    绘制时挖掉透镜区域，避免未放大的原图标和放大副本叠出重影；
                                  //    命中测试与 _rowKey 离屏截图都不受挖孔影响）
                                  Positioned.fill(
                                    child: _PaintHoleClip(
                                      hole: lensRect.deflate(0.8),
                                      child: RepaintBoundary(
                                        key: _rowKey,
                                        child: _dockRow(
                                          count: count,
                                          selected: widget.index,
                                          onTap: widget.onSelected,
                                          magnified: false,
                                        ),
                                      ),
                                    ),
                                  ),
                                  // 4. 透镜上层：被放大、弯折、色散的图标内容 + 外部投影和棱镜亮边
                                  ..._lensOverlay(
                                    width: width,
                                    lensRect: lensRect,
                                    center: center,
                                    value: value,
                                    lift: lift,
                                    dark: dark,
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }

  /// 透镜上层：放大弯折色散的图标 + 外部投影与高光圈。
  List<Widget> _lensOverlay({
    required double width,
    required Rect lensRect,
    required double center,
    required double value,
    required double lift,
    required bool dark,
  }) {
    const height = GlassDock._height;
    final radius = lensRect.height / 2;
    // 放大镜的缩放中心：让透镜中心那一点在放大后仍然落在透镜中心。
    final alignX = width <= 0 ? 0.0 : (center / width) * 2 - 1;
    final signature = widget.destinations.map((d) => d.label).join('|');

    return [
      Positioned.fromRect(
        rect: lensRect,
        child: IgnorePointer(
          child: DockLensContent(
            // 用真·折射：抓胶囊自己那一层，按透镜形状放大 + 弯折 + 光谱色散。
            sourceKey: _rowKey,
            rect: lensRect,
            radius: radius,
            dark: dark,
            selected: widget.index,
            signature: signature,
            magnify: 1.13 + 0.05 * lift,
            bend: math.min(13.0, lensRect.height * 0.26),
            bevel: 11.2,
            dispersion: 4.0 + 2.4 * lift,
            rim: 0.28 + 0.22 * lift,
            darken: 0.08,
            caustic: 0.46 + 0.28 * lift,
            // 着色器 / 截图不可用时，退回放大副本。
            fallback: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: width,
                maxWidth: width,
                minHeight: height,
                maxHeight: height,
                child: Transform.translate(
                  offset: Offset(-lensRect.left, -lensRect.top),
                  child: SizedBox(
                    width: width,
                    height: height,
                    child: Transform.scale(
                      scale: 1.12,
                      alignment: Alignment(alignX, 0),
                      child: _dockRow(
                        count: widget.destinations.length,
                        selected: value.round(),
                        onTap: null,
                        magnified: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      Positioned.fromRect(
        rect: lensRect,
        child: IgnorePointer(
          child: CustomPaint(
            painter: _DockLensPainter(
              dark: dark,
              radius: radius,
              lift: lift,
            ),
          ),
        ),
      ),
    ];
  }

  /// 一排图标 + 文字。`magnified` 时只画一次（透镜里的副本）。
  Widget _dockRow({
    required int count,
    required int selected,
    required ValueChanged<int>? onTap,
    required bool magnified,
  }) {
    final select = onTap;
    return ExcludeSemantics(
      excluding: magnified,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < count; i++)
            Expanded(
              child: _DockTab(
                destination: widget.destinations[i],
                selected: i == selected,
                onTap: select == null ? null : () => select(i),
                interactive: !magnified,
              ),
            ),
        ],
      ),
    );
  }
}

/// 仅在绘制阶段把透镜区域挖空（不影响 hitTest，也不影响子级 RepaintBoundary.toImageSync）。
class _PaintHoleClip extends SingleChildRenderObjectWidget {
  const _PaintHoleClip({required this.hole, required Widget super.child});

  final Rect hole;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPaintHoleClip(hole);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPaintHoleClip renderObject,
  ) {
    renderObject.hole = hole;
  }
}

class _RenderPaintHoleClip extends RenderProxyBox {
  _RenderPaintHoleClip(this._hole);

  Rect _hole;
  set hole(Rect value) {
    if (_hole == value) return;
    _hole = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_hole.isEmpty || size.isEmpty) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final outer = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      _hole,
      Radius.circular(_hole.height / 2),
    );
    final clipPath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(outer)
      ..addRRect(rrect);
    layer = context.pushClipPath(
      needsCompositing,
      offset,
      outer,
      clipPath,
      super.paint,
      oldLayer: layer as ClipPathLayer?,
    );
  }
}

/// 透镜底层：凸起液态玻璃水滴，用负折射弯折底下的页面内容与极光。
class _DockGlassLens extends StatefulWidget {
  const _DockGlassLens({
    required this.dark,
    required this.radius,
    required this.lift,
    required this.position,
  });

  final bool dark;
  final double radius;
  final double lift;
  final Offset position;

  @override
  State<_DockGlassLens> createState() => _DockGlassLensState();
}

class _DockGlassLensState extends State<_DockGlassLens> {
  final GlobalKey _paneKey = GlobalKey();
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    GlassPaneProgram.warmUp();
    _shader = GlassPaneProgram.create();
    if (_shader == null) {
      GlassPaneProgram.whenReady(() {
        if (!mounted) return;
        setState(() => _shader = GlassPaneProgram.create());
      });
    }
  }

  @override
  void dispose() {
    try {
      _shader?.dispose();
    } catch (_) {}
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    final lift = widget.lift;
    final base = GlassOptics.lens(dark);
    final optics = base.copyWith(
      refraction: base.refraction - 3.5 * lift,
      dispersion: base.dispersion + 3.0 * lift,
      caustic: (dark ? 0.58 : 0.46) + 0.24 * lift,
    );
    return ClipRRect(
      key: _paneKey,
      borderRadius: BorderRadius.circular(widget.radius),
      child: GlassPaneMotionRepaint(
        child: CustomPaint(
          painter: GlassPanePainter(
            target: _paneKey,
            source: GlassSourceKind.content,
            radius: widget.radius,
            frost: 0.6,
            tint: dark ? const Color(0xFF142030) : Colors.white,
            tintAlpha: dark ? 0.08 : 0.12,
            dark: dark,
            optics: optics,
            shaderProvider: () => _shader,
            positionHint: widget.position,
            screenDpr: (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0)
                .clamp(1.0, 2.0)
                .toDouble(),
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

/// 指尖的光：按下时从触点漫开，松手后收回。
class _TouchGlowPainter extends CustomPainter {
  const _TouchGlowPainter({
    required this.center,
    required this.strength,
    required this.dark,
  });

  final Offset? center;
  final double strength;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final at = center;
    if (at == null || strength <= 0.001 || size.isEmpty) return;
    final reach = math.max(size.shortestSide, 120.0);
    final paint = Paint()
      ..shader = ui.Gradient.radial(
        at,
        reach,
        [
          Colors.white.withValues(alpha: (dark ? 0.14 : 0.20) * strength),
          Colors.white.withValues(alpha: 0.04 * strength),
          Colors.white.withValues(alpha: 0),
        ],
        const [0.0, 0.35, 1.0],
      );
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(_TouchGlowPainter oldDelegate) =>
      oldDelegate.center != center ||
      oldDelegate.strength != strength ||
      oldDelegate.dark != dark;
}

/// 透镜外框：仅在透镜外部投射阴影（evenOdd 裁剪，绝不弄脏通透的玻璃内部）
/// + 清晰的定向白色镜面圈 + 精致的光谱色散内边。
class _DockLensPainter extends CustomPainter {
  const _DockLensPainter({
    required this.dark,
    required this.radius,
    required this.lift,
  });

  final bool dark;
  final double radius;

  /// 拖动强度 0..1：越拖越亮，停下来回到常态。
  final double lift;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final accent = dark ? const Color(0xFF7FB6FF) : const Color(0xFF2E7BD6);

    // 1. 外部投影（只画在胶囊外面，保证透镜中央完全通透）。
    canvas.save();
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(rect.inflate(18))
        ..addRRect(shape),
    );
    canvas.drawRRect(
      shape.shift(const Offset(0, 5)),
      Paint()
        ..color = Colors.black.withValues(alpha: (dark ? 0.34 : 0.12) + 0.10 * lift)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    if (lift > 0.01) {
      canvas.drawRRect(
        shape.inflate(0.5),
        Paint()
          ..color = accent.withValues(alpha: (dark ? 0.24 : 0.16) * lift)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
      );
    }
    canvas.restore();

    // 2. 外沿定向镜面高光：左上最亮，右下补一道透射回光。
    canvas.drawRRect(
      shape.deflate(0.6),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          [
            Colors.white.withValues(
              alpha: ((dark ? 0.42 : 0.90) + 0.16 * lift).clamp(0.0, 1.0),
            ),
            Colors.white.withValues(alpha: dark ? 0.06 : 0.18),
            Colors.white.withValues(
              alpha: ((dark ? 0.24 : 0.65) + 0.12 * lift).clamp(0.0, 1.0),
            ),
          ],
          const [0.0, 0.52, 1.0],
        ),
    );

    // 3. 光谱色散内边：拖动或按压抬升时更明显。
    canvas.drawRRect(
      shape.deflate(1.7),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..shader = SweepGradient(
          colors: [
            for (final c in kGlassSpectrum)
              c.withValues(
                alpha: ((dark ? 0.24 : 0.30) + 0.26 * lift).clamp(0.0, 1.0),
              ),
          ],
          stops: kGlassSpectrumStops,
          transform: const GradientRotation(-math.pi * 0.75),
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_DockLensPainter oldDelegate) =>
      oldDelegate.dark != dark ||
      oldDelegate.radius != radius ||
      oldDelegate.lift != lift;
}

class _DockTab extends StatelessWidget {
  const _DockTab({
    required this.destination,
    required this.selected,
    required this.onTap,
    this.interactive = true,
  });

  final GlassDestination destination;
  final bool selected;
  final VoidCallback? onTap;

  /// 透镜里的放大副本不可点。
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = FitTheme.accentOf(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.55);
    final base = theme.textTheme.labelSmall ?? const TextStyle();

    final content = Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            selected ? destination.selectedIcon : destination.icon,
            size: 21,
            color: selected ? accent : muted,
          ),
          const SizedBox(height: 3),
          Text(
            destination.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: base.copyWith(
              fontSize: 10,
              height: 1.1,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? accent : muted,
            ),
          ),
        ],
      ),
    );

    if (!interactive || onTap == null) {
      return IgnorePointer(child: content);
    }
    // 不用 InkWell：水波是圆的、半径还跟着 Material 祖先走，
    // 在胶囊上会画出一个比格子还大的蓝圈（0.8.14 之前的截图就是这样）。
    return Semantics(
      button: true,
      selected: selected,
      label: destination.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: content,
      ),
    );
  }
}

/// 宽屏左侧的玻璃导航栏。
class GlassSidebar extends StatelessWidget {
  const GlassSidebar({
    super.key,
    required this.index,
    required this.onSelected,
    required this.destinations,
    this.leading,
  });

  final int index;
  final ValueChanged<int> onSelected;
  final List<GlassDestination> destinations;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final dark = FitTheme.isDark(context);
    return GlassSurface(
      radius: 28,
      blur: GlassBlur.bar,
      optics: GlassOptics.pill(dark),
      tint: dark ? const Color(0xFF141A22) : Colors.white,
      tintAlpha: dark ? 0.44 : 0.48,
      child: SizedBox(
        width: 94,
        child: Column(
          children: [
            if (leading != null) ...[
              const SizedBox(height: 18),
              leading!,
            ],
            const SizedBox(height: 18),
            for (var i = 0; i < destinations.length; i++)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                child: _SidebarTab(
                  destination: destinations[i],
                  selected: i == index,
                  onTap: () => onSelected(i),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SidebarTab extends StatelessWidget {
  const _SidebarTab({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final GlassDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = FitTheme.accentOf(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.55);
    final base = theme.textTheme.labelSmall ?? const TextStyle();
    return Semantics(
      button: true,
      selected: selected,
      label: destination.label,
      child: GlassPressScale(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: GlassChipSurface(
              radius: 16,
              selected: selected,
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  children: [
                    Icon(
                      selected ? destination.selectedIcon : destination.icon,
                      size: 21,
                      color: selected ? accent : muted,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      destination.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: base.copyWith(
                        fontSize: 10,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected ? accent : muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 分页容器：所有页一直活着（滚动位置、输入框内容都不丢），
/// 切换时旧页向离开方向淡出、新页从来向滑入，类似 FlClash 的页面转场。
class LiquidPageView extends StatelessWidget {
  const LiquidPageView({super.key, required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    // 0.8.17 为了让 BackdropFilter 的图层「永远是热的」，把四页**全部**
    // 画在同一个 Stack 里 —— 四个页面互相透出来，滚到哪儿都是拼在一起的。
    //
    // 0.8.18 换了架构：玻璃不再各自截背景，而是采样同一张纹理，
    // 切页不会重建任何滤镜层，所以这里不需要再让非当前页绘制。
    // [IndexedStack] 保留所有页的 State（滚动位置、输入框内容），
    // 只画当前页 —— 不会叠、不会闪。
    return IndexedStack(
      index: index,
      sizing: StackFit.expand,
      children: children,
    );
  }
}

/// 滚动到边界时的「拉伸」手感，和 FlClash（Android）一致。
/// 桌面端保持默认的滚轮 / 拖拽行为。
class FitScrollBehavior extends MaterialScrollBehavior {
  const FitScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    if (Theme.of(context).platform == TargetPlatform.android) {
      return StretchingOverscrollIndicator(
        axisDirection: details.direction,
        child: child,
      );
    }
    return child;
  }
}

/// 1.2 px 的镜面圈：左上最亮、右下有一道弱反光，并按 [spectral] 叠加棱镜色散余晖。
class _GlassRimPainter extends CustomPainter {
  const _GlassRimPainter({
    required this.radius,
    required this.dark,
    this.strength = 1.0,
    this.spectral = 0.0,
  });

  final double radius;
  final bool dark;

  /// 描边强度：着色器接管镜面时降到 0.5。
  final double strength;

  /// 光谱色散余晖强度（0..1）。
  final double spectral;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final r = math.max(0.0, radius - 0.6);
    final rrect = RRect.fromRectAndRadius(rect.deflate(0.6), Radius.circular(r));

    // 1. 外圈定向镜面高光：左上最亮，右下有轻微回光。
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..shader = ui.Gradient.linear(
        rect.topLeft,
        rect.bottomRight,
        dark
            ? [
                Colors.white.withValues(alpha: 0.36 * strength),
                Colors.white.withValues(alpha: 0.05 * strength),
                Colors.white.withValues(alpha: 0.16 * strength),
              ]
            : [
                Colors.white.withValues(alpha: 0.88 * strength),
                Colors.black.withValues(alpha: 0.07 * strength),
                Colors.white.withValues(alpha: 0.50 * strength),
              ],
        const [0, 0.55, 1],
      );
    canvas.drawRRect(rrect, rim);

    // 2. 光谱色散余晖：沿斜面内缘的一道低饱和棱镜边。
    if (spectral > 0.001) {
      final prismAlpha = ((dark ? 0.30 : 0.34) * spectral).clamp(0.0, 1.0);
      canvas.drawRRect(
        rrect.deflate(1.4),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..shader = SweepGradient(
            colors: [
              for (final c in kGlassSpectrum) c.withValues(alpha: prismAlpha),
            ],
            stops: kGlassSpectrumStops,
            transform: const GradientRotation(-math.pi * 0.75),
          ).createShader(rect),
      );
    }

    // 3. 内圈 0.8 px 的细亮线。
    canvas.drawRRect(
      rrect.deflate(2.0),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          [
            Colors.white.withValues(alpha: (dark ? 0.18 : 0.42) * strength),
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: (dark ? 0.08 : 0.16) * strength),
          ],
          const [0, 0.5, 1],
        ),
    );

    // 4. 顶部反光：只铺最上面 14 px，避免洗淡卡片标题。
    canvas.save();
    canvas.clipRRect(rrect);
    final sheenHeight = math.min(14.0, size.height * 0.25);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, sheenHeight),
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(0, 0),
          Offset(0, sheenHeight),
          [
            Colors.white.withValues(alpha: (dark ? 0.09 : 0.24) * strength),
            Colors.white.withValues(alpha: 0),
          ],
        ),
    );
    canvas.restore();

    // 5. 底部内阴影：玻璃有厚度，不是一张贴纸。
    final inner = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..shader = ui.Gradient.linear(
        rect.topCenter,
        rect.bottomCenter,
        [
          Colors.transparent,
          Colors.black.withValues(alpha: dark ? 0.16 : 0.05),
        ],
        const [0.55, 1],
      );
    canvas.drawRRect(
      rrect.deflate(1.6),
      inner,
    );
  }

  @override
  bool shouldRepaint(_GlassRimPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.dark != dark ||
      oldDelegate.strength != strength ||
      oldDelegate.spectral != spectral;
}
