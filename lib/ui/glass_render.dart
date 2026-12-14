import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// 加载 `shaders/glass_pane.frag`，并给每块玻璃发一个独立实例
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

  /// 截取时的设备像素比。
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

/// 全局就两份纹理（和 FlClash 的 atlas 一个思路，只是分了两层）：
///
/// * [backdrop]：只有背景（色光、扫光、暗角）。卡片采样它 ——
///   卡片背后本来就没有别的控件，采样背景既真实又不会自我循环；
/// * [content]：整页内容（含卡片）。顶栏和底部胶囊采样它 ——
///   滚动的列表从胶囊下面穿过去时，会被真的折进玻璃里。
///
/// 两层互不包含对方，所以永远不会出现「玻璃采样到自己」的反馈。
class GlassTextures {
  GlassTextures._();

  static final GlassTextureStore backdrop = GlassTextureStore();
  static final GlassTextureStore content = GlassTextureStore();

  static GlassTextureStore of(GlassSourceKind kind) =>
      kind == GlassSourceKind.content ? content : backdrop;
}

enum GlassSourceKind { backdrop, content }

/// 把一个子树持续截成纹理，发布给所有玻璃面板。
///
/// 关键点（和 FlClash 的 `_capture` 一样）：
/// * 截图在 **post-frame** 里做，绝不干扰本帧的绘制；
/// * 可按 `interval` 控制节奏（例如内容每 3 帧截一次、背景在重画当帧同步抓取）；
/// * 没有帧的时候（界面静止）就不截 —— 不额外耗电；
/// * 旧图在新图发布后**下一帧**才 dispose，避免正在采样的图被回收。
class GlassCapture extends StatefulWidget {
  const GlassCapture({
    super.key,
    required this.kind,
    required this.child,
    this.interval = 2,
    this.maxPixelRatio = 2.0,
    this.pixelRatio,
    this.bottomExtent,
  });

  final GlassSourceKind kind;
  final Widget child;

  /// 每多少帧截一次（1 = 每帧）。
  final int interval;

  /// 截图的像素比上限：纹理太大既占显存又拖慢光栅化。
  final double maxPixelRatio;

  /// 固定截图像素比；非空时覆盖 [maxPixelRatio] 的 clamp 逻辑（允许小于 1）。
  final double? pixelRatio;

  /// 非空时只截取子树底部这么高（dp）的一条区域，避免整页截图浪费显存。
  final double? bottomExtent;

  @override
  State<GlassCapture> createState() => _GlassCaptureState();
}

class _GlassCaptureState extends State<GlassCapture> {
  /// `flutter test` 会在子进程环境里写 `FLUTTER_TEST=true`。
  ///
  /// 测试里不截图：`toImageSync` 在测试光栅器上要么抛异常、要么分配一张
  /// 全屏纹理；而纹理一发布，监听它的画笔就会请求下一帧，
  /// `pumpAndSettle()` 会一直等下去。玻璃在测试里走纯色兜底即可。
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

  /// 子树自上次截图之后有没有重画过。
  ///
  /// 这个标志是必须的：截图 → 发布新纹理 → 所有玻璃重画 → 排下一帧 →
  /// 又截图……如果没有它，界面即使完全静止也会以 `interval` 的节奏
  /// 一直产帧（每秒 30 次同步光栅化 + 几十 MB 的纹理分配）。
  bool _dirty = true;

  @override
  void initState() {
    super.initState();
    if (!_inTest) _schedule();
  }

  @override
  void dispose() {
    // 先把发布出去的纹理摘掉：否则别处还挂着的玻璃会去采样一张已经释放的图。
    final store = GlassTextures.of(widget.kind);
    if (identical(store.value, _current)) store.value = null;
    _current?.image.dispose();
    _current = null;
    super.dispose();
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
    // 只把「下一个 post-frame」重新排上，本身**不会**产生帧：
    // 没有帧的时候它就静静等着，有帧的时候才轮到它判断要不要截。
    _schedule();
    _frame++;
    // 没变化就不截 —— 这一条是「界面静止时不烧电」的关键。
    if (!_dirty) return;
    // 还没有纹理时必须马上截一张，不能等 interval。
    if (_generation > 0 && _frame % widget.interval != 0) {
      // 跳过间隔帧时仍保留一次排帧，确保滚动/切换停下后的最终画面一定被截到。
      SchedulerBinding.instance.scheduleFrame();
      return;
    }

    final object = _key.currentContext?.findRenderObject();
    if (object is! _RenderCaptureBoundary) return;
    if (object.size.isEmpty) return;

    final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final dpr =
        widget.pixelRatio ?? ratio.clamp(1.0, widget.maxPixelRatio).toDouble();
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
    final ui.Image image;
    try {
      image = object.captureRegion(region, dpr);
    } catch (_) {
      // 软件渲染 / 测试环境拿不到图：保持上一张，没有就退回纯色。
      // 不清 dirty：下一帧再试一次，成功为止。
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
      // 等这一帧画完再释放，免得正在采样的纹理被回收。
      SchedulerBinding.instance.addPostFrameCallback((_) {
        previous.image.dispose();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // 重建（换主题、换语言）也算一次变化。
    _dirty = true;
    return _CaptureBoundary(
      key: _key,
      child: _CaptureWatcher(onPaint: _markDirty, child: widget.child),
    );
  }
}

/// 扩展 [RenderRepaintBoundary]，以便通过 `OffsetLayer.toImageSync(region)`
/// 按指定局部区域与像素比截取纹理。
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
///
/// 为什么要单独一个 render object：`RepaintBoundary` 会把重绘隔在自己内部，
/// 外面的 widget 根本不知道里面动过没有。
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

/// 一套玻璃的光学参数（对齐 FlClash `LiquidGlassStyle` 的思路，按用途给预设）。
///
/// 长度都是 dp。着色器会把 [bevel] / [refraction] 收到面板放得下的大小，
/// 小按钮和大卡片的弯折比例一致。
@immutable
class GlassOptics {
  const GlassOptics({
    this.refraction = 26,
    this.bevel = 18,
    this.dispersion = 3.2,
    this.saturation = 1.7,
    this.brightness = 1.03,
    this.rim = 0.55,
    this.line = 0.22,
    this.glow = 0.30,
    this.endShade = 0,
    this.caustic = 0.28,
    this.contrast = 0,
    this.light = const Offset(-0.55, -0.83),
  });

  /// 斜面最外沿的折射深度（正数为凹面斜面，负数为凸起透镜）。
  final double refraction;

  /// 斜面宽度：越宽，弯折从越靠里的地方开始。
  final double bevel;

  /// 色散：边缘红紫两端分开多远。
  final double dispersion;

  /// 鲜艳度：背后颜色先提饱和再染色，玻璃更「通透」。
  final double saturation;
  final double brightness;

  /// 定向镜面高光强度。
  final double rim;

  /// 0.67 dp 轮廓暗线的强度。
  final double line;

  /// 斜面上的柔光。
  final double glow;

  /// 胶囊两端压暗强度（prism_ui `endShade`）。
  final double endShade;

  /// 边缘波长分离焦散高光强度。
  final double caustic;

  /// 背景对比度自适应染色增厚（prism_ui `contrast`）。
  final double contrast;

  /// 指向光源的方向（屏幕坐标，y 向下）。默认左上。
  final Offset light;

  /// 卡片：背后是背景色光，适中的折射 + 明显的色散边。
  static GlassOptics card(bool dark) => GlassOptics(
        refraction: 24,
        bevel: 18,
        dispersion: 3.4,
        saturation: dark ? 1.85 : 1.65,
        brightness: dark ? 1.04 : 1.02,
        rim: dark ? 0.42 : 0.62,
        line: dark ? 0.30 : 0.16,
        glow: dark ? 0.22 : 0.34,
        caustic: dark ? 0.30 : 0.26,
        contrast: dark ? -0.25 : 0.25,
      );

  /// 主卡：比普通卡片更深一档的斜面与棱镜反光。
  static GlassOptics hero(bool dark) => GlassOptics(
        refraction: 32,
        bevel: 24,
        dispersion: 4.6,
        saturation: dark ? 2.0 : 1.75,
        brightness: dark ? 1.05 : 1.02,
        rim: dark ? 0.48 : 0.66,
        line: dark ? 0.32 : 0.18,
        glow: dark ? 0.26 : 0.38,
        caustic: dark ? 0.38 : 0.32,
        contrast: dark ? -0.20 : 0.22,
      );

  /// 胶囊 / 顶栏：更透、更弯，接近 FlClash 的 pill。
  static GlassOptics pill(bool dark) => GlassOptics(
        refraction: 32,
        bevel: 22,
        dispersion: 4.8,
        saturation: dark ? 2.15 : 1.95,
        brightness: dark ? 1.06 : 1.03,
        rim: dark ? 0.50 : 0.70,
        line: dark ? 0.34 : 0.18,
        glow: dark ? 0.26 : 0.38,
        caustic: dark ? 0.42 : 0.36,
        contrast: dark ? -0.35 : 0.35,
      );

  /// 凸起浮动透镜（底部胶囊指示块）：负折射把背景向外折，对齐 prism_ui `LiquidGlassStyle.lens`。
  static GlassOptics lens(bool dark) => GlassOptics(
        refraction: -5.5,
        bevel: 7.0,
        dispersion: 6.5,
        saturation: dark ? 1.35 : 1.20,
        brightness: dark ? 1.18 : 1.04,
        rim: dark ? 0.46 : 0.68,
        line: 0.36,
        glow: 0.18,
        endShade: 0.055,
        caustic: dark ? 0.58 : 0.46,
        contrast: 0,
      );

  /// 只磨砂、不弯折（铺满的顶栏底）。
  static GlassOptics flat(bool dark) => GlassOptics(
        refraction: 0,
        bevel: 1,
        dispersion: 0,
        saturation: dark ? 1.8 : 1.6,
        brightness: dark ? 1.02 : 1.01,
        rim: 0,
        line: 0,
        glow: 0,
        endShade: 0,
        caustic: 0,
        contrast: 0,
      );

  GlassOptics copyWith({
    double? refraction,
    double? bevel,
    double? dispersion,
    double? saturation,
    double? brightness,
    double? rim,
    double? line,
    double? glow,
    double? endShade,
    double? caustic,
    double? contrast,
    Offset? light,
  }) =>
      GlassOptics(
        refraction: refraction ?? this.refraction,
        bevel: bevel ?? this.bevel,
        dispersion: dispersion ?? this.dispersion,
        saturation: saturation ?? this.saturation,
        brightness: brightness ?? this.brightness,
        rim: rim ?? this.rim,
        line: line ?? this.line,
        glow: glow ?? this.glow,
        endShade: endShade ?? this.endShade,
        caustic: caustic ?? this.caustic,
        contrast: contrast ?? this.contrast,
        light: light ?? this.light,
      );

  @override
  bool operator ==(Object other) =>
      other is GlassOptics &&
      other.refraction == refraction &&
      other.bevel == bevel &&
      other.dispersion == dispersion &&
      other.saturation == saturation &&
      other.brightness == brightness &&
      other.rim == rim &&
      other.line == line &&
      other.glow == glow &&
      other.endShade == endShade &&
      other.caustic == caustic &&
      other.contrast == contrast &&
      other.light == light;

  @override
  int get hashCode => Object.hash(
        refraction,
        bevel,
        dispersion,
        saturation,
        brightness,
        rim,
        line,
        glow,
        endShade,
        caustic,
        contrast,
        light,
      );
}

/// 玻璃面板的画笔：从 [GlassTextures] 里取纹理，按自己的屏幕位置采样。
///
/// 面板自己在纹理里的位置由 [target] 在**绘制时**量（`localToGlobal`）——
/// 滚动、切页、旋转都不需要重建 widget，也就不会闪。
///
/// 采样内容纹理时，背景纹理会垫在内容透明的地方下面一起折射：
/// 胶囊里既能看到被弯折的卡片，也能看到被弯折的色光。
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
    this.positionHint,
    this.screenDpr,
  }) : super(
          repaint: source == GlassSourceKind.content
              ? Listenable.merge([GlassTextures.content, GlassTextures.backdrop])
              : GlassTextures.backdrop,
        );

  final GlobalKey target;
  final GlassSourceKind source;
  final double radius;

  /// 磨砂半径（dp）。0 表示完全清晰（纯折射）。
  final double frost;

  /// 玻璃底色与它的不透明度（在着色器里染，镜面高光压在染色上面）。
  final Color tint;
  final double tintAlpha;

  final bool dark;
  final GlassOptics optics;

  /// 由外部注入的 `FragmentShader`（加载失败时为 null → 走纯色回退）。
  final ui.FragmentShader? Function() shaderProvider;

  /// 面板在父级中的实时偏移（拖动透镜时每帧触发重绘，避免滞后 1 帧）。
  final Offset? positionHint;

  /// 屏幕设备像素比（仅用于 1px 轮廓暗线与边缘抗锯齿）；为空时退回纹理 dpr。
  final double? screenDpr;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final primary = GlassTextures.of(source).value;
    final back = GlassTextures.backdrop.value;
    // 内容纹理还没截到时，退到背景纹理上（总比纯色好）。
    final texture = primary ?? back;
    final shader = shaderProvider();

    // —— 纹理还没准备好：纯色回退，绝不留白洞，也绝不闪 ——
    if (texture == null || shader == null) {
      _paintFallback(canvas, size);
      return;
    }

    // findRenderObject() 返回的是 RenderObject，而 localToGlobal 在 RenderBox 上
    // —— 必须先收窄，否则编译不过（CI 就是这么挂的）。
    final object = target.currentContext?.findRenderObject();
    final global =
        object is RenderBox ? object.localToGlobal(Offset.zero) : Offset.zero;
    final origin = global - texture.bounds.topLeft;
    final hasBack = back != null && !identical(back, texture);
    final under = hasBack ? back : texture;
    final backOrigin = global - under.bounds.topLeft;

    var index = 0;
    void put(double v) => shader.setFloat(index++, v);

    // 顺序必须和 shaders/glass_pane.frag 的 uniform 声明一致（36 floats + 2 samplers）。
    put(size.width); // uSize
    put(size.height);
    put(texture.pixelWidth); // uTexSize
    put(texture.pixelHeight);
    put(origin.dx); // uOrigin
    put(origin.dy);
    put(texture.dpr); // uDpr
    put(under.pixelWidth); // uBackSize
    put(under.pixelHeight);
    put(backOrigin.dx); // uBackOrigin
    put(backOrigin.dy);
    put(under.dpr); // uBackDpr
    put(hasBack ? 1.0 : 0.0); // uHasBack
    put(radius); // uCorners
    put(radius);
    put(radius);
    put(radius);
    put(optics.bevel); // uBevel
    put(optics.refraction); // uRefraction
    put(optics.dispersion); // uDispersion
    put(frost); // uFrost
    put(optics.rim); // uRim
    put(optics.line); // uLine
    put(optics.saturation); // uSaturation
    put(optics.brightness); // uBrightness
    put(tint.r); // uTint
    put(tint.g);
    put(tint.b);
    put(tintAlpha.clamp(0.0, 1.0).toDouble());
    final light = optics.light.distance == 0
        ? const Offset(0, -1)
        : optics.light / optics.light.distance;
    put(light.dx); // uLight
    put(light.dy);
    put(optics.glow); // uGlow
    put(optics.endShade); // uEndShade
    put(optics.caustic); // uCaustic
    put(optics.contrast); // uContrast
    put(screenDpr ?? texture.dpr); // uScreenDpr

    shader.setImageSampler(0, texture.image);
    shader.setImageSampler(1, under.image);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  void _paintFallback(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    // 没有着色器时染色要更厚一点：背后没有被提亮的色光，太薄会显脏。
    final a = (tintAlpha + 0.14).clamp(0.0, 0.92).toDouble();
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


/// 让面板在自己**移动**时也重画。
///
/// 为什么需要：滚动列表时，卡片本身不会 rebuild，`CustomPaint` 也就不会重画；
/// 但着色器用的 `uOrigin`（面板在纹理里的位置）变了。不重画的话，
/// 折射花纹会「粘」在原地，跟着内容走的时候看起来像贴纸。
///
/// 做法很轻：绘制时比较一下全局位置，变了就在帧末 `markNeedsPaint()` 一次。
class GlassPaneMotionRepaint extends SingleChildRenderObjectWidget {
  const GlassPaneMotionRepaint({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGlassPaneMotionRepaint();
}

class _RenderGlassPaneMotionRepaint extends RenderProxyBox {
  Offset? _last;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    final at = localToGlobal(Offset.zero);
    if (_last == at) return;
    _last = at;
    // 这一帧用的是新位置，但着色器的 uniform 是上一帧写的 —— 下一帧补一次。
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (attached) markNeedsPaint();
    });
  }
}
