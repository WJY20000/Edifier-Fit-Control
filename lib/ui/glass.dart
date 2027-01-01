import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

import 'dock_lens.dart';
import 'glass_render.dart';
import 'theme.dart';

/// Liquid Glass 26 的磨砂半径预设（参考 AuraPlayer Liquid Glass 26 / Kyant0 Backdrop）。
///
/// 26 版本的精髓在于**轻磨砂 + 通透提艳 + 真实边缘折射 + 45° 双瓣高光**：
/// 模糊太重会把折射彻底糊成一块灰卡片；适度轻磨砂既保证文字可读性，
/// 又保留背景极光与滚动内容的光学弯折感。
class GlassBlur {
  /// 内容卡片：轻磨砂，文字清晰，背后色光依然柔和透出。
  static const double card = 6;

  /// 浮动导航胶囊 / 侧栏 / 顶栏：对齐 AuraPlayer LiquidBottomTabs 的 8 dp 轻雾，
  /// 既能折射底层内容又保证图标清晰易读。
  static const double bar = 8;

  /// 设备主卡：稍深一档的柔和雾面。
  static const double hero = 7;
}

class GlassMotion {
  static const Duration fast = Duration(milliseconds: 180);
  static const Duration page = Duration(milliseconds: 300);
  static const Duration dock = Duration(milliseconds: 360);
  static const Duration fade = Duration(milliseconds: 220);

  /// `MediaQuery.disableAnimations`（Android「移除动画」/ iOS 减弱动态效果）。
  static bool reduce(BuildContext context) =>
      MediaQuery.maybeOf(context)?.disableAnimations ?? false;
}

/// Liquid Glass 26 玻璃面板：从共享低显存纹理采样（1.5x 平滑法线折射 + 光学角部色散 +
/// 轻磨砂 + Vibrancy 提艳 + 45° 双瓣镜面高光）。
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

  /// 磨砂半径（dp）。
  final double blur;

  /// 玻璃表面底色。默认深色 `#121822`、浅色 `#FAFAFC`（对齐 AuraPlayer 26）。
  final Color? tint;

  /// 底色透明度。默认深色 0.48、浅色 0.54（兼顾晶透与文字对比度）。
  final double? tintAlpha;

  /// 自定义染色渐变：着色器可用时按低权重叠成柔和光泽，不可用时原样兜底。
  final Gradient? gradient;

  final EdgeInsetsGeometry? padding;

  /// 是否绘制 45° 镜面高光圈。
  final bool rim;

  /// 是否绘制柔和悬浮阴影。
  final bool shadow;

  /// 是否插入一层透明 [Material]（给水波、[InkWell] 用）。
  final bool ink;

  /// 折射深度（dp）。空时用 [optics] 的值；传 0 表示只要磨砂、不要弯折。
  final double? refraction;

  /// 光学参数。空时用 [GlassOptics.card]。
  final GlassOptics? optics;

  /// 背景纹理来源：
  /// * [GlassSourceKind.backdrop] —— 卡片、侧栏、顶栏（采样 320px 极光背景）；
  /// * [GlassSourceKind.content] —— 底部胶囊（采样滚动内容 + 极光背景）。
  final GlassSourceKind source;

  @override
  State<GlassSurface> createState() => _GlassSurfaceState();
}

class _GlassSurfaceState extends State<GlassSurface> {
  final GlobalKey _paneKey = GlobalKey();

  ui.FragmentShader? _shader;
  ScrollPosition? _scrollPosition;
  Listenable? _repaintListenable;
  GlassSourceKind? _repaintSource;

  bool get _needsRealGlass {
    final refr = widget.refraction ?? widget.optics?.refraction ?? 16;
    return widget.blur > 0 || refr != 0;
  }

  @override
  void initState() {
    super.initState();
    if (_needsRealGlass) {
      _attachShader();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRepaintListenable();
  }

  @override
  void didUpdateWidget(GlassSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_needsRealGlass) {
      _attachShader();
    } else if (_shader != null) {
      _disposeShader();
    }
    if (oldWidget.source != widget.source) {
      _syncRepaintListenable();
    }
  }

  void _syncRepaintListenable() {
    final scrollPos = Scrollable.maybeOf(context)?.position;
    if (identical(scrollPos, _scrollPosition) &&
        _repaintSource == widget.source &&
        _repaintListenable != null) {
      return;
    }
    _scrollPosition = scrollPos;
    _repaintSource = widget.source;
    final tex = GlassTextures.listenableFor(widget.source);
    // 监听滚动位置：卡片在 ListView 的 RepaintBoundary 里滚动时，
    // 同帧同步刷新 uOrigin，边缘折射会流畅跟着极光移动，不再需要额外补帧。
    _repaintListenable =
        scrollPos != null ? Listenable.merge([tex, scrollPos]) : tex;
  }

  void _attachShader() {
    if (_shader != null) return;
    GlassPaneProgram.warmUp();
    _shader = GlassPaneProgram.create();
    if (_shader != null) return;
    GlassPaneProgram.whenReady(() {
      if (!mounted || !_needsRealGlass || _shader != null) return;
      setState(() => _shader = GlassPaneProgram.create());
    });
  }

  void _disposeShader() {
    final s = _shader;
    _shader = null;
    if (s == null) return;
    try {
      s.dispose();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposeShader();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = FitTheme.isDark(context);
    final shape = BorderRadius.circular(widget.radius);
    final base = widget.tint ??
        (dark ? const Color(0xFF131924) : const Color(0xFFFAFAFC));
    final alpha = widget.tintAlpha ?? (dark ? 0.48 : 0.56);

    var optics = widget.optics ?? GlassOptics.card(dark);
    if (widget.refraction != null) {
      optics = optics.copyWith(
        refraction: widget.refraction,
        dispersion: widget.refraction == 0 ? 0 : null,
      );
    }
    final realGlass = widget.blur > 0 || optics.refraction != 0;
    final shaded = realGlass && _shader != null;

    final Gradient fill;
    if (widget.gradient != null) {
      fill = shaded ? widget.gradient!.scale(0.28) : widget.gradient!;
    } else if (shaded) {
      // 着色器已完成底色与高光：外层仅留极克制的微光泽，保持 26 版的干净通透。
      fill = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0, 0.48, 1],
        colors: [
          Colors.white.withValues(alpha: dark ? 0.04 : 0.14),
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: dark ? 0.02 : 0.06),
        ],
      );
    } else {
      final a = realGlass ? (alpha + 0.16).clamp(0.0, 0.92) : alpha;
      fill = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          base.withValues(alpha: math.min(1.0, a + 0.06)),
          base.withValues(alpha: math.max(0.0, a - 0.08)),
        ],
      );
    }

    final body = widget.padding == null
        ? widget.child
        : Padding(padding: widget.padding!, child: widget.child);
    final content = DecoratedBox(
      decoration: BoxDecoration(gradient: fill),
      child: widget.ink
          ? Material(type: MaterialType.transparency, child: body)
          : body,
    );

    // 单层 ClipRRect 包住玻璃与内容（避免双重 ClipRRect 带来的重复裁剪开销）。
    Widget surface = ClipRRect(
      key: _paneKey,
      borderRadius: shape,
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          if (realGlass)
            Positioned.fill(
              child: IgnorePointer(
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
                    repaint: _repaintListenable ??
                        GlassTextures.listenableFor(widget.source),
                    screenDpr:
                        (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0)
                            .clamp(1.0, 3.0)
                            .toDouble(),
                  ),
                ),
              ),
            ),
          content,
        ],
      ),
    );

    if (widget.rim) {
      surface = CustomPaint(
        foregroundPainter: _GlassRimPainter(
          radius: widget.radius,
          dark: dark,
          // 着色器已经绘制了主 45° 双瓣镜面边；外层仅在回退模式画完整边，
          // 着色器就绪时只补极细的镜面抛光。
          strength: shaded ? 0.35 : 1.0,
        ),
        child: surface,
      );
    }

    if (widget.shadow) {
      surface = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: shape,
          boxShadow: [
            // 对齐 Kyant0 Shadow.Default：轻盈扩散的柔和悬浮影。
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.30 : 0.075),
              blurRadius: 24,
              spreadRadius: -6,
              offset: const Offset(0, 8),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.16 : 0.03),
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

/// 小号 Liquid Glass 26 玻璃片：降噪 / 场景 / 音效选项、侧栏按钮、实验室快捷指令共用。
///
/// 不做离屏纹理采样，保持极低显存与高帧率；采用干净的 26 版 45° 双瓣镜面边 +
/// 柔和晶透底色 + 选中态品牌辉光，去掉原先突兀的彩虹描边。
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
            accent.withValues(alpha: dark ? 0.30 : 0.18),
            accent.withValues(alpha: dark ? 0.14 : 0.08),
          ]
        : dark
            ? [
                Colors.white.withValues(alpha: 0.075),
                Colors.white.withValues(alpha: 0.030),
              ]
            : [
                Colors.white.withValues(alpha: 0.78),
                Colors.white.withValues(alpha: 0.52),
              ];
    final shape = BorderRadius.circular(radius);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        borderRadius: shape,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: fill,
        ),
        boxShadow: [
          if (selected)
            BoxShadow(
              color: accent.withValues(alpha: dark ? 0.28 : 0.18),
              blurRadius: 16,
              spreadRadius: -6,
              offset: const Offset(0, 5),
            )
          else
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.16 : 0.04),
              blurRadius: 10,
              spreadRadius: -5,
              offset: const Offset(0, 3),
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
            // 关键：必须显式居中！Stack 默认是 topStart，会导致 OptionTile 里所有图标与文字偏左上角。
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(-0.35, -1.3),
                        radius: 1.3,
                        colors: [
                          Colors.white.withValues(alpha: dark ? 0.11 : 0.55),
                          Colors.white.withValues(alpha: 0),
                        ],
                        stops: const [0, 0.65],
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

/// Liquid Glass 26 玻璃片描边：45° 对角双瓣镜面高光（干净利落，无假彩虹）。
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

    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected ? 1.15 : 0.85
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          selected
              ? [
                  Colors.white.withValues(alpha: dark ? 0.58 : 0.96),
                  accent.withValues(alpha: dark ? 0.48 : 0.42),
                  Colors.white.withValues(alpha: dark ? 0.34 : 0.72),
                ]
              : dark
                  ? [
                      Colors.white.withValues(alpha: 0.24),
                      Colors.white.withValues(alpha: 0.05),
                      Colors.white.withValues(alpha: 0.14),
                    ]
                  : [
                      Colors.white.withValues(alpha: 0.95),
                      Colors.black.withValues(alpha: 0.05),
                      Colors.white.withValues(alpha: 0.72),
                    ],
          const [0, 0.5, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_ChipRimPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.dark != dark ||
      oldDelegate.selected != selected ||
      oldDelegate.accent != accent;
}

/// 按下去轻微缩小：用 [Listener] 不与内部 [InkWell] 抢手势。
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
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// 顶栏的磨砂底：无圆角、无阴影，铺满 [AppBar.flexibleSpace]。
class GlassBarVeil extends StatelessWidget {
  const GlassBarVeil({
    super.key,
    this.blur = 8,
    this.source = GlassSourceKind.backdrop,
  });

  final double blur;
  final GlassSourceKind source;

  @override
  Widget build(BuildContext context) {
    final dark = FitTheme.isDark(context);
    final tint = dark ? const Color(0xFF0C1119) : const Color(0xFFF8FAFD);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            width: 0.6,
            color: dark
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.black.withValues(alpha: 0.06),
          ),
        ),
      ),
      child: GlassSurface(
        radius: 0,
        blur: blur,
        tint: tint,
        tintAlpha: dark ? 0.50 : 0.58,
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

/// 静态环境极光画布（Liquid Glass 26 专用底色）。
///
/// 相比旧版每 200ms 永久重绘背景 + 全屏重截两张纹理（导致待机仍持续 15fps 吃显存和电量），
/// 改为高质感静态分层极光：
/// * 待机时 0 FPS、0 GPU 占用、0 纹理分配抖动；
/// * 截图像素最长边限制为 320px（约 200~300 KB 显存，4K 屏显存直降 >95%）；
/// * 滚动页面或拖动底部胶囊时，玻璃斜面依然实时折射极光与内容，丝滑且省电。
class GlassBackdrop extends StatelessWidget {
  const GlassBackdrop({super.key, required this.child});

  final Widget child;

  /// 保留静态开关以兼容旧调用方（背景现已改为零待机能耗的静态极光）。
  static bool freezeMotion = true;

  static bool motionFrozen() => true;

  @override
  Widget build(BuildContext context) {
    final dark = FitTheme.isDark(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        GlassCapture(
          kind: GlassSourceKind.backdrop,
          interval: 1,
          maxPixelRatio: 0.5,
          // 纯平滑渐变背景最长边 320px 配合 GPU 双线性插值肉眼完全无损，显存 < 300KB。
          maxTextureDimension: 320,
          child: CustomPaint(
            painter: _BackdropPainter(dark: dark),
            child: const SizedBox.expand(),
          ),
        ),
        child,
      ],
    );
  }
}

/// 高质感静态极光背景：深海蓝宝石 / 浅色冰瓷天青，给 Liquid Glass 26 面板提供丰富的可折射光场。
class _BackdropPainter extends CustomPainter {
  const _BackdropPainter({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final w = size.width;
    final h = size.height;
    final short = size.shortestSide;

    // 1. 基底渐变：克制高级的冷色调底布。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          dark
              ? const [
                  Color(0xFF070C14),
                  Color(0xFF0B1320),
                  Color(0xFF080D16),
                ]
              : const [
                  Color(0xFFEFF4FC),
                  Color(0xFFE6EFFB),
                  Color(0xFFF3EFFA),
                ],
          const [0.0, 0.52, 1.0],
        ),
    );

    // 2. 分层极光光团（高层次感，滚动卡片穿过不同光区时玻璃折射会自然变色）。
    final glows = <({Offset c, double r, Color color, double alpha})>[
      // 右上：漫步者品牌蓝主光
      (
        c: Offset(w * 0.86, h * 0.08),
        r: math.max(w * 0.56, short * 0.72),
        color: FitColors.accent,
        alpha: dark ? 0.38 : 0.24,
      ),
      // 左上偏中：清透冰青
      (
        c: Offset(w * 0.10, h * 0.30),
        r: math.max(w * 0.48, short * 0.64),
        color: FitColors.auroraCyan,
        alpha: dark ? 0.24 : 0.22,
      ),
      // 中右：柔和蓝紫
      (
        c: Offset(w * 0.82, h * 0.58),
        r: math.max(w * 0.46, short * 0.60),
        color: FitColors.auroraViolet,
        alpha: dark ? 0.26 : 0.17,
      ),
      // 左下：极淡玫瑰紫（给底栏胶囊提供丰富对比折射）
      (
        c: Offset(w * 0.18, h * 0.88),
        r: math.max(w * 0.44, short * 0.56),
        color: FitColors.auroraMagenta,
        alpha: dark ? 0.15 : 0.13,
      ),
      // 底部偏右：暖香槟金点缀
      (
        c: Offset(w * 0.62, h * 0.94),
        r: math.max(w * 0.38, short * 0.48),
        color: FitColors.gold,
        alpha: dark ? 0.11 : 0.14,
      ),
    ];

    for (final g in glows) {
      canvas.drawCircle(
        g.c,
        g.r,
        Paint()
          ..shader = ui.Gradient.radial(
            g.c,
            g.r,
            [
              g.color.withValues(alpha: g.alpha),
              g.color.withValues(alpha: g.alpha * 0.42),
              g.color.withValues(alpha: 0),
            ],
            const [0.0, 0.44, 1.0],
          ),
      );
    }

    // 3. 柔和斜向丝光带：增强浅色 / 深色主题的玻璃空间层次。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(w * 0.05, 0),
          Offset(w * 0.95, h),
          [
            Colors.transparent,
            (dark ? Colors.white : const Color(0xFFFFFFFF))
                .withValues(alpha: dark ? 0.028 : 0.24),
            Colors.transparent,
          ],
          const [0.12, 0.48, 0.88],
        ),
    );

    // 4. 极淡暗角：四角略收，衬出中间浮起的液态玻璃。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          rect.center,
          size.longestSide * 0.74,
          [
            Colors.transparent,
            (dark ? Colors.black : const Color(0xFF7D8BA3))
                .withValues(alpha: dark ? 0.24 : 0.09),
          ],
          const [0.56, 1.0],
        ),
    );
  }

  @override
  bool shouldRepaint(_BackdropPainter oldDelegate) => oldDelegate.dark != dark;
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

/// 底部 Liquid Glass 26 浮动胶囊导航栏（参考 AuraPlayer `LiquidBottomTabs`）。
///
/// 交互与视觉特性：
/// 1. 胶囊本体：真正的 26 版曲面斜面折射 + 5dp 轻雾 + 45° 双瓣高光 + 轻盈投影；
/// 2. 浮动指示透镜：静止时是克制干净的磨砂药丸；按压、拖拽或弹簧滑过时抬升为
///    **晶透水滴透镜**，实时折射底层页面内容并放大/点亮滑过的图标；
/// 3. 对称果冻形变（左右拖动均按速度对称拉伸、压扁），支持 `onHorizontalDragCancel` 复位，
///    且透镜严格限制在胶囊内边距范围里，不会在两端被切平。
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

  static const double _height = 60;
  static const double _lensInset = 2;

  @override
  State<GlassDock> createState() => _GlassDockState();
}

class _GlassDockState extends State<GlassDock> with TickerProviderStateMixin {
  final ValueNotifier<Offset?> _glowAt = ValueNotifier<Offset?>(null);

  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    reverseDuration: const Duration(milliseconds: 360),
  );

  final GlobalKey _rowKey = GlobalKey();

  late final AnimationController _slide = AnimationController.unbounded(
    vsync: this,
    value: widget.index.toDouble(),
  );

  static final SpringDescription _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 340,
    ratio: 0.85,
  );

  late final Listenable _mergedAnimation =
      Listenable.merge([_slide, _press, _glowAt]);

  @override
  void initState() {
    super.initState();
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
    _press.dispose();
    _slide.dispose();
    _glowAt.dispose();
    super.dispose();
  }

  void _touch(Offset at) {
    _glowAt.value = at;
    if (_press.status != AnimationStatus.forward &&
        _press.status != AnimationStatus.completed) {
      _press.forward();
    }
  }

  void _release() {
    if (_press.status != AnimationStatus.reverse &&
        _press.status != AnimationStatus.dismissed) {
      _press.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = MediaQuery.viewPaddingOf(context);
    final dark = FitTheme.isDark(context);
    final count = widget.destinations.length;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16 + view.left,
        6,
        16 + view.right,
        math.max(10.0, view.bottom + 2),
      ),
      child: AnimatedBuilder(
        animation: _press,
        builder: (context, child) {
          // 对齐 AuraPlayer LiquidBottomTabs：按压时整条胶囊轻微澎湃放大。
          final barScale = 1.0 + 0.016 * Curves.easeOutCubic.transform(_press.value);
          return Transform.scale(scale: barScale, child: child);
        },
        child: GlassSurface(
          radius: GlassDock._height / 2 + 4,
          blur: GlassBlur.bar,
          optics: GlassOptics.pill(dark),
          // 对齐 AuraPlayer liquidNavigationSurfaceTint，兼顾滚动内容折射与图标清晰度
          tint: dark ? const Color(0xFF12161E) : const Color(0xFFFAFAFC),
          tintAlpha: dark ? 0.50 : 0.52,
          source: GlassSourceKind.content,
          ink: false,
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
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
                          onHorizontalDragStart: (_) => _slide.stop(),
                          onHorizontalDragUpdate: (details) {
                            if (slot <= 0) return;
                            _slide.value =
                                (_slide.value + details.delta.dx / slot)
                                    .clamp(0.0, (count - 1).toDouble())
                                    .toDouble();
                          },
                          onHorizontalDragEnd: (details) {
                            final target = _slide.value
                                .round()
                                .clamp(0, count - 1)
                                .toInt();
                            final slotVelocity = slot > 0
                                ? details.velocity.pixelsPerSecond.dx / slot
                                : 0.0;
                            _settleWith(target.toDouble(), slotVelocity);
                            if (target != widget.index) {
                              widget.onSelected(target);
                            }
                          },
                          onHorizontalDragCancel: () {
                            _release();
                            _settle(widget.index.toDouble());
                          },
                          child: AnimatedBuilder(
                            animation: _mergedAnimation,
                            builder: (context, _) {
                              final value = _slide.value
                                  .clamp(0.0, (count - 1).toDouble())
                                  .toDouble();
                              final velocity = _slide.velocity;
                              final pressCurve =
                                  Curves.easeOutCubic.transform(_press.value);
                              // 对称果冻形变：向左或向右快速滑动均拉宽并轻微压扁（修复旧版左滑缩小的 bug）。
                              final speedStretch =
                                  (velocity.abs() * 0.022).clamp(0.0, 0.14);
                              final pressGrow = 0.055 * pressCurve;
                              final baseWidth =
                                  math.min(width, math.max(slot - 4, 48.0));
                              final lensWidth = (baseWidth *
                                      (1.0 + speedStretch + pressGrow))
                                  .clamp(44.0, width)
                                  .toDouble();
                              final baseHeight =
                                  GlassDock._height - GlassDock._lensInset * 2;
                              final lensHeight = (baseHeight *
                                      (1.0 - speedStretch * 0.22 + pressGrow * 0.30))
                                  .clamp(38.0, GlassDock._height)
                                  .toDouble();
                              final center = slot * (value + 0.5);
                              // 钳制在胶囊内部，防止两端被外层圆角切平。
                              final left = (center - lensWidth / 2)
                                  .clamp(0.0, math.max(0.0, width - lensWidth))
                                  .toDouble();
                              final top = (GlassDock._height - lensHeight) / 2;
                              final lensRect = Rect.fromLTWH(
                                left,
                                top,
                                lensWidth,
                                lensHeight,
                              );
                              final lift = math
                                  .max(speedStretch / 0.12, pressCurve)
                                  .clamp(0.0, 1.0)
                                  .toDouble();
                              final activeSlot =
                                  value.round().clamp(0, count - 1).toInt();

                              return Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  // 1. 交互式触控光晕（对齐 AuraPlayer InteractiveHighlight）
                                  if (_press.value > 0.001 &&
                                      _glowAt.value != null)
                                    Positioned.fill(
                                      child: IgnorePointer(
                                        child: CustomPaint(
                                          painter: _TouchGlowPainter(
                                            center: _glowAt.value,
                                            strength: pressCurve,
                                            dark: dark,
                                          ),
                                        ),
                                      ),
                                    ),
                                  // 2. 透镜底层：静止时克制磨砂药丸，按压/滑行时抬升为真折射水滴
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
                                  // 3. 胶囊图标行（滑过哪一格就即时点亮哪一格；挖空透镜区避免重影）
                                  Positioned.fill(
                                    child: _PaintHoleClip(
                                      hole: lensRect.deflate(0.8),
                                      child: RepaintBoundary(
                                        key: _rowKey,
                                        child: _dockRow(
                                          count: count,
                                          selected: activeSlot,
                                          onTap: widget.onSelected,
                                          magnified: false,
                                        ),
                                      ),
                                    ),
                                  ),
                                  // 4. 透镜上层：晶透放大折射的图标 + 45° 双瓣高光外框
                                  ..._lensOverlay(
                                    width: width,
                                    lensRect: lensRect,
                                    center: left + lensWidth / 2,
                                    activeSlot: activeSlot,
                                    lift: lift,
                                    dark: dark,
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }

  List<Widget> _lensOverlay({
    required double width,
    required Rect lensRect,
    required double center,
    required int activeSlot,
    required double lift,
    required bool dark,
  }) {
    const height = GlassDock._height;
    final radius = lensRect.height / 2;
    final alignX = width <= 0 ? 0.0 : (center / width) * 2 - 1;
    final signature = widget.destinations.map((d) => d.label).join('|');
    // 对齐 AuraPlayer LiquidBottomTabs：静止略微清晰（1.02x），抬升时放大至 1.16x 并增强边缘折射。
    final magnify = 1.02 + 0.14 * lift;
    final restTintAlpha = (dark ? 0.11 : 0.075) * (1.0 - lift * 0.72);

    return [
      Positioned.fromRect(
        rect: lensRect,
        child: IgnorePointer(
          child: DockLensContent(
            sourceKey: _rowKey,
            rect: lensRect,
            radius: radius,
            dark: dark,
            selected: activeSlot,
            signature: signature,
            magnify: magnify,
            bend: (2.5 + 10.5 * lift).clamp(0.0, lensRect.height * 0.25),
            bevel: 10.0 + 3.0 * lift,
            dispersion: 0.18 + 0.65 * lift,
            rim: (dark ? 0.26 : 0.42) + 0.42 * lift,
            tintAlpha: restTintAlpha,
            fallback: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: (dark ? Colors.white : Colors.black)
                      .withValues(alpha: restTintAlpha),
                ),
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
                        scale: magnify,
                        alignment: Alignment(alignX, 0),
                        child: _dockRow(
                          count: widget.destinations.length,
                          selected: activeSlot,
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

/// 透镜底层：按压 / 滑动时实时折射胶囊底下的页面内容与极光。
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
    final optics = GlassOptics.lens(dark, lift: lift);
    return ClipRRect(
      key: _paneKey,
      borderRadius: BorderRadius.circular(widget.radius),
      child: CustomPaint(
        painter: GlassPanePainter(
          target: _paneKey,
          source: GlassSourceKind.content,
          radius: widget.radius,
          frost: 0.4 + 0.4 * (1.0 - lift),
          tint: dark ? const Color(0xFF1A2433) : Colors.white,
          tintAlpha: (dark ? 0.14 : 0.22) * (1.0 - 0.55 * lift),
          dark: dark,
          optics: optics,
          shaderProvider: () => _shader,
          repaint: GlassTextures.contentAndBackdrop,
          positionHint: widget.position,
          screenDpr: (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0)
              .clamp(1.0, 3.0)
              .toDouble(),
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// 指尖交互光晕（参考 AuraPlayer `InteractiveHighlight`）。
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
    final reach = math.max(size.shortestSide * 1.5, 110.0);
    final paint = Paint()
      ..shader = ui.Gradient.radial(
        at,
        reach,
        [
          Colors.white.withValues(alpha: (dark ? 0.16 : 0.26) * strength),
          Colors.white.withValues(alpha: 0.05 * strength),
          Colors.white.withValues(alpha: 0),
        ],
        const [0.0, 0.42, 1.0],
      );
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(_TouchGlowPainter oldDelegate) =>
      oldDelegate.center != center ||
      oldDelegate.strength != strength ||
      oldDelegate.dark != dark;
}

/// 透镜外框：仅在透镜外部投射柔和悬浮影 + Liquid Glass 26 45° 双瓣镜面高光（无假彩虹环）。
class _DockLensPainter extends CustomPainter {
  const _DockLensPainter({
    required this.dark,
    required this.radius,
    required this.lift,
  });

  final bool dark;
  final double radius;
  final double lift;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(rect, Radius.circular(radius));

    // 1. 仅在外部投射柔和影，保持透镜内部 100% 晶透。
    if (lift > 0.02) {
      canvas.save();
      canvas.clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(rect.inflate(16))
          ..addRRect(shape),
      );
      canvas.drawRRect(
        shape.shift(Offset(0, 3 + 3 * lift)),
        Paint()
          ..color = Colors.black
              .withValues(alpha: (dark ? 0.26 : 0.10) * lift)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
      );
      canvas.restore();
    }

    // 2. 45° 双瓣镜面边：左上受光最亮，右下柔和透射回光。
    canvas.drawRRect(
      shape.deflate(0.55),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.95 + 0.35 * lift
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          [
            Colors.white.withValues(
              alpha: ((dark ? 0.32 : 0.78) + 0.22 * lift).clamp(0.0, 1.0),
            ),
            Colors.white.withValues(alpha: dark ? 0.05 : 0.14),
            Colors.white.withValues(
              alpha: ((dark ? 0.20 : 0.56) + 0.18 * lift).clamp(0.0, 1.0),
            ),
          ],
          const [0.0, 0.50, 1.0],
        ),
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
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = FitTheme.accentOf(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.60);
    final base = theme.textTheme.labelSmall ?? const TextStyle();

    final content = SizedBox.expand(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(
            selected ? destination.selectedIcon : destination.icon,
            size: 22,
            color: selected ? accent : muted,
          ),
          const SizedBox(height: 2.5),
          Text(
            destination.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: base.copyWith(
              fontSize: 10.2,
              height: 1.12,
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

/// 宽屏左侧的 Liquid Glass 26 玻璃导航栏。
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
      tint: dark ? const Color(0xFF131924) : const Color(0xFFFAFAFC),
      tintAlpha: dark ? 0.44 : 0.50,
      child: SizedBox(
        width: 92,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (leading != null) ...[
              const SizedBox(height: 18),
              Center(child: leading!),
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
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.60);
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
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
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
                        fontSize: 10.5,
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

/// 懒挂载分页容器：首次启动只构建当前页，切到其它页时再挂载并常驻保活
/// （滚动位置、输入框状态不丢），显著加快冷启动首帧并减少初始着色器/显存占用。
class LiquidPageView extends StatefulWidget {
  const LiquidPageView({
    super.key,
    required this.index,
    required this.children,
  });

  final int index;
  final List<Widget> children;

  @override
  State<LiquidPageView> createState() => _LiquidPageViewState();
}

class _LiquidPageViewState extends State<LiquidPageView> {
  late List<bool> _mounted;

  @override
  void initState() {
    super.initState();
    _mounted = List<bool>.generate(
      widget.children.length,
      (i) => i == widget.index,
    );
  }

  @override
  void didUpdateWidget(LiquidPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.children.length != _mounted.length) {
      _mounted = List<bool>.generate(
        widget.children.length,
        (i) => (i < _mounted.length && _mounted[i]) || i == widget.index,
      );
    } else if (widget.index >= 0 && widget.index < _mounted.length) {
      _mounted[widget.index] = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    return IndexedStack(
      index: widget.index,
      sizing: StackFit.expand,
      children: [
        for (var i = 0; i < widget.children.length; i++)
          _mounted[i] ? widget.children[i] : const SizedBox.shrink(),
      ],
    );
  }
}

/// 滚动到边界时的「拉伸」手感（Android），桌面保持默认滚轮体验。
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

/// Liquid Glass 26 镜面高光外圈：干净克制的 45° 双瓣镜面高光，去掉杂乱的彩虹圈与黑底边。
class _GlassRimPainter extends CustomPainter {
  const _GlassRimPainter({
    required this.radius,
    required this.dark,
    this.strength = 1.0,
  });

  final double radius;
  final bool dark;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || strength <= 0.001) return;
    final rect = Offset.zero & size;
    final r = math.max(0.0, radius - 0.5);
    final rrect = RRect.fromRectAndRadius(rect.deflate(0.5), Radius.circular(r));

    // 1. 45° 双瓣镜面边（左上主光 + 右下透射回光，中间自然收淡）。
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = ui.Gradient.linear(
        rect.topLeft,
        rect.bottomRight,
        dark
            ? [
                Colors.white.withValues(alpha: 0.34 * strength),
                Colors.white.withValues(alpha: 0.05 * strength),
                Colors.white.withValues(alpha: 0.20 * strength),
              ]
            : [
                Colors.white.withValues(alpha: 0.92 * strength),
                Colors.black.withValues(alpha: 0.05 * strength),
                Colors.white.withValues(alpha: 0.62 * strength),
              ],
        const [0.0, 0.50, 1.0],
      );
    canvas.drawRRect(rrect, rim);

    // 2. 顶部微光抛光（仅贴顶 10px，避免洗淡标题文字）。
    canvas.save();
    canvas.clipRRect(rrect);
    final sheenHeight = math.min(10.0, size.height * 0.2);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, sheenHeight),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, sheenHeight),
          [
            Colors.white.withValues(alpha: (dark ? 0.06 : 0.22) * strength),
            Colors.white.withValues(alpha: 0),
          ],
        ),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassRimPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.dark != dark ||
      oldDelegate.strength != strength;
}
