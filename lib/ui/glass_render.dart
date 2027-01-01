import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// 加载 `shaders/glass_pane.frag`，并给每块真正需要折射/磨砂的玻璃发一个独立实例
/// （uniform 各管各的：尺寸、原点、圆角都不一样）。
class GlassPaneProgram {
  GlassPaneProgram._();

  static const String asset = 'shaders/glass_pane.frag';

  static ui.FragmentProgram? _program;
  static bool _loading = false;
  static bool _failed = false;
  static final List<VoidCallback> _waiting = <VoidCallback>[];

  /// 这个后端能不能用（拿不到就退回纯色，不崩）。
  static bool get supported => _program != null && !_failed;

  static void warmUp() {
    if (_program != null || _loading || _failed) return;
    _loading = true;
    ui.FragmentProgram.fromAsset(asset).then(
      (program) {
        _program = program;
        final waiting = List<VoidCallback>.from(_waiting);
        _waiting.clear();
        for (final callback in waiting) {
          callback();
        }
      },
      onError: (Object error, StackTrace stack) {
        _failed = true;
        _waiting.clear();
        debugPrint('glass: 面板着色器不可用，退回纯色（$error）');
      },
    ).whenComplete(() {
      _loading = false;
    });
  }

  static void whenReady(VoidCallback callback) {
    if (_program != null) {
      callback();
      return;
    }
    if (_failed) return;
    _waiting.add(callback);
    warmUp();
  }

  static ui.FragmentShader? create() {
    final program = _program;
    if (program == null) return null;
    try {
      return program.fragmentShader();
    } catch (_) {
      return null;
    }
  }
}

/// 一张截下来的背景纹理。
class GlassTexture {
  const GlassTexture({
    required this.image,
    required this.bounds,
    required this.dpr,
    required this.generation,
  });

  final ui.Image image;

  /// 截取时的全局位置与尺寸（dp）。
  final Rect bounds;

  /// 截取时的纹理像素比（可能远低于屏幕 DPR，以大幅节省显存）。
  final double dpr;

  /// 递增序号：让 painter 知道换图了。
  final int generation;

  double get pixelWidth => image.width.toDouble();
  double get pixelHeight => image.height.toDouble();
}

/// 纹理的发布处：玻璃面板监听它，纹理一换就重画（不需要重建 widget）。
class GlassTextureStore extends ValueNotifier<GlassTexture?> {
  GlassTextureStore() : super(null);
}

/// 全局仅两份共享纹理：
///
/// * [backdrop]：只有静态极光背景（按最长边 <= 320px 降采样，约 200~300 KB 显存）。
///   所有卡片与侧栏采样它，界面静止时 0 帧重绘、0 显存抖动；
/// * [content]：仅移动端底部胶囊正下方的一条区域（`bottomExtent`），
///   只在内容真正变化（滚动、切页、状态更新）时更新，静止时完全零开销。
class GlassTextures {
  GlassTextures._();

  static final GlassTextureStore backdrop = GlassTextureStore();
  static final GlassTextureStore content = GlassTextureStore();

  /// 静态合并的 listenable：避免在 build 里每帧重复分配 `Listenable.merge`。
  static final Listenable contentAndBackdrop =
      Listenable.merge([content, backdrop]);

  static GlassTextureStore of(GlassSourceKind kind) =>
      kind == GlassSourceKind.content ? content : backdrop;

  static Listenable listenableFor(GlassSourceKind kind) =>
      kind == GlassSourceKind.content ? contentAndBackdrop : backdrop;
}

enum GlassSourceKind { backdrop, content }

/// 把一个子树按需截成共享纹理，发布给所有玻璃面板。
///
/// 关键约束：
/// * 仅在子树真正重绘（`_dirty == true`）时才在 post-frame 里抓图，静止时 0 开销；
/// * 支持 [maxTextureDimension] 上限，保证大屏 / 4K 窗口下背景纹理仍控制在极小显存内；
/// * 旧纹理延迟释放，避免正在光栅化的 GPU 指令引用已回收的 `ui.Image`。
class GlassCapture extends StatefulWidget {
  const GlassCapture({
    super.key,
    required this.kind,
    required this.child,
    this.interval = 2,
    this.maxPixelRatio = 1.25,
    this.pixelRatio,
    this.maxTextureDimension,
    this.bottomExtent,
  });

  final GlassSourceKind kind;
  final Widget child;

  /// 每多少帧最多截一次（1 = 立即，2 = 隔帧节流）。
  final int interval;

  /// 截图的像素比上限：纹理太大既占显存又拖慢光栅化。
  final double maxPixelRatio;

  /// 固定截图像素比；非空时覆盖 [maxPixelRatio]（仍受 [maxTextureDimension] 限制）。
  final double? pixelRatio;

  /// 纹理最长边像素上限（px）。背景渐变设 320px 即可平滑无瑕，4K 屏显存直降 >95%。
  final double? maxTextureDimension;

  /// 非空时只截取子树底部这么高（dp）的一条区域，避免整页截图浪费显存。
  final double? bottomExtent;

  @override
  State<GlassCapture> createState() => _GlassCaptureState();
}

class _GlassCaptureState extends State<GlassCapture> {
  /// `flutter test` 会在子进程环境里写 `FLUTTER_TEST=true`。
  static final bool _inTest = _detectTest();

  static bool _detectTest() {
    try {
      return Platform.environment['FLUTTER_TEST'] == 'true';
    } catch (_) {
      return false;
    }
  }

  final GlobalKey _key = GlobalKey();
  GlassTexture? _current;
  int _generation = 0;
  int _frame = 0;
  bool _scheduled = false;
  bool _dirty = true;

  @override
  void initState() {
    super.initState();
    if (!_inTest) _schedule();
  }

  @override
  void dispose() {
    final store = GlassTextures.of(widget.kind);
    final old = _current;
    _current = null;
    if (identical(store.value, old)) {
      store.value = null;
    }
    if (old != null) {
      _disposeImageSafely(old.image);
    }
    super.dispose();
  }

  /// 延迟释放 `ui.Image`：确保当前帧的 GPU 光栅化完成再回收，避免闪黑或 native 崩溃。
  static void _disposeImageSafely(ui.Image image) {
    if (_inTest) {
      image.dispose();
      return;
    }
    Timer(const Duration(milliseconds: 50), () {
      try {
        image.dispose();
      } catch (_) {}
    });
  }

  /// 由 [_CaptureWatcher] 在子树绘制时调用（绘制阶段，不能 setState）。
  void _markDirty() => _dirty = true;

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _tick();
    });
  }

  void _tick() {
    if (!mounted || _inTest) return;
    // 只在有帧渲染时检查是否脏，静止时不会主动 scheduleFrame。
    _schedule();
    _frame++;
    if (!_dirty) return;
    if (_generation > 0 && widget.interval > 1 && _frame % widget.interval != 0) {
      // 跳过节流帧时排一次后续帧，确保滚动/动画停稳后的最终画面一定被截到。
      SchedulerBinding.instance.scheduleFrame();
      return;
    }

    final object = _key.currentContext?.findRenderObject();
    if (object is! _RenderCaptureBoundary) return;
    if (!object.hasSize || object.size.isEmpty) return;

    final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    var dpr = widget.pixelRatio ??
        ratio.clamp(1.0, widget.maxPixelRatio).toDouble();

    var region = Offset.zero & object.size;
    final extent = widget.bottomExtent;
    if (extent != null && extent > 0 && extent < object.size.height) {
      region = Rect.fromLTWH(
        0,
        object.size.height - extent,
        object.size.width,
        extent,
      );
    }

    final maxDim = widget.maxTextureDimension;
    if (maxDim != null && maxDim > 0) {
      final longest = math.max(region.width, region.height);
      if (longest > 0 && longest * dpr > maxDim) {
        dpr = (maxDim / longest).clamp(0.12, dpr).toDouble();
      }
    }

    final ui.Image image;
    try {
      image = object.captureRegion(region, dpr);
    } catch (_) {
      // 软件渲染 / 图层尚未就绪：保持脏标记，下一帧再试。
      return;
    }
    if (image.width <= 0 || image.height <= 0) {
      image.dispose();
      return;
    }
    _dirty = false;

    final texture = GlassTexture(
      image: image,
      bounds: object.localToGlobal(region.topLeft) & region.size,
      dpr: dpr,
      generation: ++_generation,
    );
    final previous = _current;
    _current = texture;
    GlassTextures.of(widget.kind).value = texture;
    if (previous != null) {
      _disposeImageSafely(previous.image);
    }
  }

  @override
  Widget build(BuildContext context) {
    _dirty = true;
    return _CaptureBoundary(
      key: _key,
      child: _CaptureWatcher(onPaint: _markDirty, child: widget.child),
    );
  }
}

/// 扩展 [RenderRepaintBoundary]，通过 `OffsetLayer.toImageSync(region)` 按区域与像素比截图。
class _CaptureBoundary extends SingleChildRenderObjectWidget {
  const _CaptureBoundary({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCaptureBoundary();
}

class _RenderCaptureBoundary extends RenderRepaintBoundary {
  ui.Image captureRegion(Rect region, double pixelRatio) {
    final offsetLayer = layer! as OffsetLayer;
    return offsetLayer.toImageSync(region, pixelRatio: pixelRatio);
  }
}

/// 贴在采集子树最外层：子树只要重画一次，就把 [GlassCapture] 标脏。
class _CaptureWatcher extends SingleChildRenderObjectWidget {
  const _CaptureWatcher({required this.onPaint, required Widget super.child});

  final VoidCallback onPaint;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCaptureWatcher(onPaint);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCaptureWatcher renderObject,
  ) {
    renderObject.onPaint = onPaint;
  }
}

class _RenderCaptureWatcher extends RenderProxyBox {
  _RenderCaptureWatcher(this.onPaint);

  VoidCallback onPaint;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    onPaint();
  }
}

/// Liquid Glass 26 光学参数（参考 AuraPlayer / Kyant0 Backdrop）。
///
/// 长度单位均为 dp。着色器使用 `circleMap` 圆弧斜面折射 + 1.5x 扩展法线 +
/// 角部光学色散 + 45° 双瓣镜面高光，去掉廉价的整圈彩虹描边。
@immutable
class GlassOptics {
  const GlassOptics({
    this.refraction = 16,
    this.bevel = 18,
    this.depth = 0.16,
    this.dispersion = 0.45,
    this.saturation = 1.50,
    this.brightness = 1.02,
    this.rim = 0.55,
    this.line = 0.12,
    this.glow = 0.18,
    this.light = const Offset(-0.7071, -0.7071),
  });

  /// 斜面折射深度（dp；正数为凹面斜面内折，负数为凸起透镜外扩）。
  final double refraction;

  /// 斜面宽度（dp，对应 Liquid Glass 26 `refractionHeight`）。
  final double bevel;

  /// 深度透视系数（0..1，对应 Kyant0 `depthEffect`）。
  final double depth;

  /// 角部光学色散系数（0..1，对应 Kyant0 `chromaticAberration`）。
  final double dispersion;

  /// 鲜艳度（Vibrancy，Liquid Glass 26 默认 1.5x）。
  final double saturation;
  final double brightness;

  /// 45° 双瓣镜面高光强度（对应 Kyant0 `Highlight.Default`）。
  final double rim;

  /// 0.55 dp 极细外轮廓暗线强度（防止浅色玻璃与亮背景融化）。
  final double line;

  /// 斜面内柔光（体现玻璃厚度）。
  final double glow;

  /// 指向光源的单位方向（屏幕坐标 y 向下；默认左上 45°）。
  final Offset light;

  /// 内容卡片：通透耐看、文字清晰，边缘有细腻的 26 折射与 45° 镜面高光。
  static GlassOptics card(bool dark) => GlassOptics(
        refraction: 16,
        bevel: 18,
        depth: 0.16,
        dispersion: 0.42,
        saturation: dark ? 1.56 : 1.48,
        brightness: dark ? 1.03 : 1.01,
        rim: dark ? 0.46 : 0.72,
        line: dark ? 0.18 : 0.08,
        glow: dark ? 0.16 : 0.24,
      );

  /// 顶部主卡（设备信息）：更立体的光学斜面与更明显的极光折射。
  static GlassOptics hero(bool dark) => GlassOptics(
        refraction: 22,
        bevel: 22,
        depth: 0.22,
        dispersion: 0.58,
        saturation: dark ? 1.62 : 1.52,
        brightness: dark ? 1.04 : 1.02,
        rim: dark ? 0.52 : 0.78,
        line: dark ? 0.18 : 0.09,
        glow: dark ? 0.20 : 0.28,
      );

  /// 浮动导航胶囊 / 侧栏 / 顶栏卡片（对齐 AuraPlayer LiquidBottomTabs：24dp 斜面折射）。
  static GlassOptics pill(bool dark) => GlassOptics(
        refraction: 22,
        bevel: 22,
        depth: 0.24,
        dispersion: 0.55,
        saturation: dark ? 1.60 : 1.54,
        brightness: dark ? 1.04 : 1.02,
        rim: dark ? 0.56 : 0.84,
        line: dark ? 0.16 : 0.08,
        glow: dark ? 0.18 : 0.26,
      );

  /// 底部胶囊浮动水滴透镜（静止轻盈、按压/拖动时明显凸起折射）。
  static GlassOptics lens(bool dark, {double lift = 0.0}) => GlassOptics(
        refraction: -(2.5 + 9.5 * lift),
        bevel: 9.0 + 4.0 * lift,
        depth: 0.35 * lift,
        dispersion: 0.20 + 0.65 * lift,
        saturation: dark ? 1.48 : 1.38,
        brightness: dark ? (1.06 + 0.08 * lift) : (1.02 + 0.04 * lift),
        rim: (dark ? 0.36 : 0.62) + 0.34 * lift,
        line: dark ? 0.14 : 0.07,
        glow: 0.14 + 0.14 * lift,
      );

  /// 只磨砂提艳、不弯折（全宽无圆角顶栏底）。
  static GlassOptics flat(bool dark) => GlassOptics(
        refraction: 0,
        bevel: 1,
        depth: 0,
        dispersion: 0,
        saturation: 1.50,
        brightness: dark ? 1.02 : 1.01,
        rim: 0,
        line: 0,
        glow: 0,
      );

  GlassOptics copyWith({
    double? refraction,
    double? bevel,
    double? depth,
    double? dispersion,
    double? saturation,
    double? brightness,
    double? rim,
    double? line,
    double? glow,
    Offset? light,
  }) =>
      GlassOptics(
        refraction: refraction ?? this.refraction,
        bevel: bevel ?? this.bevel,
        depth: depth ?? this.depth,
        dispersion: dispersion ?? this.dispersion,
        saturation: saturation ?? this.saturation,
        brightness: brightness ?? this.brightness,
        rim: rim ?? this.rim,
        line: line ?? this.line,
        glow: glow ?? this.glow,
        light: light ?? this.light,
      );

  @override
  bool operator ==(Object other) =>
      other is GlassOptics &&
      other.refraction == refraction &&
      other.bevel == bevel &&
      other.depth == depth &&
      other.dispersion == dispersion &&
      other.saturation == saturation &&
      other.brightness == brightness &&
      other.rim == rim &&
      other.line == line &&
      other.glow == glow &&
      other.light == light;

  @override
  int get hashCode => Object.hash(
        refraction,
        bevel,
        depth,
        dispersion,
        saturation,
        brightness,
        rim,
        line,
        glow,
        light,
      );
}

/// Liquid Glass 26 面板画笔：从 [GlassTextures] 采样，按自身实时全局坐标折射。
class GlassPanePainter extends CustomPainter {
  GlassPanePainter({
    required this.target,
    required this.source,
    required this.radius,
    required this.frost,
    required this.tint,
    required this.tintAlpha,
    required this.dark,
    required this.optics,
    required this.shaderProvider,
    required Listenable repaint,
    this.positionHint,
    this.screenDpr,
  }) : super(repaint: repaint);

  final GlobalKey target;
  final GlassSourceKind source;
  final double radius;
  final double frost;
  final Color tint;
  final double tintAlpha;
  final bool dark;
  final GlassOptics optics;
  final ui.FragmentShader? Function() shaderProvider;
  final Offset? positionHint;
  final double? screenDpr;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final primary = GlassTextures.of(source).value;
    final back = GlassTextures.backdrop.value;
    final texture = primary ?? back;
    final shader = shaderProvider();

    if (texture == null || shader == null) {
      _paintFallback(canvas, size);
      return;
    }

    final object = target.currentContext?.findRenderObject();
    final global =
        object is RenderBox && object.hasSize && object.attached
            ? object.localToGlobal(Offset.zero)
            : Offset.zero;
    final origin = global - texture.bounds.topLeft;
    final hasBack = back != null && !identical(back, texture);
    final under = hasBack ? back : texture;
    final backOrigin = global - under.bounds.topLeft;

    var index = 0;
    void put(double v) => shader.setFloat(index++, v);

    // 顺序必须和 shaders/glass_pane.frag 完全一致（34 floats + 2 samplers）。
    put(size.width); // uSize (0..1)
    put(size.height);
    put(texture.pixelWidth); // uTexSize (2..3)
    put(texture.pixelHeight);
    put(origin.dx); // uOrigin (4..5)
    put(origin.dy);
    put(texture.dpr); // uDpr (6)
    put(under.pixelWidth); // uBackSize (7..8)
    put(under.pixelHeight);
    put(backOrigin.dx); // uBackOrigin (9..10)
    put(backOrigin.dy);
    put(under.dpr); // uBackDpr (11)
    put(hasBack ? 1.0 : 0.0); // uHasBack (12)
    put(radius); // uCorners (13..16)
    put(radius);
    put(radius);
    put(radius);
    put(optics.bevel); // uBevel (17)
    put(optics.refraction); // uRefraction (18)
    put(optics.depth); // uDepth (19)
    put(optics.dispersion); // uDispersion (20)
    put(frost); // uFrost (21)
    put(optics.rim); // uRim (22)
    put(optics.line); // uLine (23)
    put(optics.saturation); // uSaturation (24)
    put(optics.brightness); // uBrightness (25)
    put(tint.r); // uTint (26..29)
    put(tint.g);
    put(tint.b);
    put(tintAlpha.clamp(0.0, 1.0).toDouble());
    final light = optics.light.distance == 0
        ? const Offset(-0.7071, -0.7071)
        : optics.light / optics.light.distance;
    put(light.dx); // uLight (30..31)
    put(light.dy);
    put(optics.glow); // uGlow (32)
    put(screenDpr ?? texture.dpr); // uScreenDpr (33)

    shader.setImageSampler(0, texture.image);
    shader.setImageSampler(1, under.image);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  void _paintFallback(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final a = (tintAlpha + 0.26).clamp(0.0, 0.92).toDouble();
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          [
            tint.withValues(alpha: math.min(1.0, a + 0.06)),
            tint.withValues(alpha: math.max(0.0, a - 0.08)),
          ],
        ),
    );
  }

  @override
  bool shouldRepaint(GlassPanePainter oldDelegate) =>
      oldDelegate.target != target ||
      oldDelegate.source != source ||
      oldDelegate.radius != radius ||
      oldDelegate.frost != frost ||
      oldDelegate.tint != tint ||
      oldDelegate.tintAlpha != tintAlpha ||
      oldDelegate.dark != dark ||
      oldDelegate.optics != optics ||
      oldDelegate.positionHint != positionHint ||
      oldDelegate.screenDpr != screenDpr;
}
