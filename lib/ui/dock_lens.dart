import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// 加载 `shaders/dock_lens.frag`。
///
/// 和 `glass_render.dart`（面板采样）是两套独立的东西：这里拿到的
/// [ui.FragmentShader] 不做 `ImageFilter`，而是直接当 `Paint.shader` 用，
/// 由我们自己把「胶囊那排图标的截图」喂进去，做真正的放大 + 弯折 + 色散。
class DockLensProgram {
  DockLensProgram._();

  static const String asset = 'shaders/dock_lens.frag';

  static ui.FragmentProgram? _program;
  static bool _loading = false;
  static bool _failed = false;
  static final List<VoidCallback> _waiting = <VoidCallback>[];

  /// 着色器能不能用（拿不到就安静地退回静态透镜）。
  static bool get ready => _program != null;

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
        debugPrint('dock lens: 着色器不可用，退回静态透镜（$error）');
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

  /// 每块透镜一个独立实例（uniform 各管各的）。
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

/// 真·折射透镜。
///
/// 做法：
/// 1. 被截图的 [RepaintBoundary]（胶囊里那排透明底图标）在**上一帧**
///    已经画好，这里用 `toImageSync` 抓成一张小纹理（只有胶囊那么大，很便宜）；
/// 2. 透镜用 `Paint.shader` 画：围绕中心放大 [magnify] 倍，边缘沿斜面弯折
///    [bend] dp，5 点光谱色散 [dispersion] dp + 边缘焦散高光 [caustic]；
/// 3. 抓图有节流（180 ms），拖动途中用现有纹理仅更新位置，停稳、切换分页或换主题时刷新。
class DockLensContent extends StatefulWidget {
  const DockLensContent({
    super.key,
    required this.sourceKey,
    required this.rect,
    required this.radius,
    required this.dark,
    this.selected = 0,
    this.signature = '',
    this.magnify = 1.14,
    this.bend = 11.0,
    this.bevel = 11.2,
    this.dispersion = 4.0,
    this.rim = 0.28,
    this.darken = 0.08,
    this.caustic = 0.46,
    this.fallback,
  });

  /// 被截图的边界（胶囊内容区，覆盖整条胶囊坐标）。
  final GlobalKey sourceKey;

  /// 透镜在胶囊坐标系里的位置（dp）。
  final Rect rect;

  final double radius;

  /// 是否深色主题。
  final bool dark;

  /// 当前选中的分页下标（切换时需刷新图标高亮截图）。
  final int selected;

  /// 文案签名（切换语言时同步刷新透镜里的标签文字）。
  final String signature;

  final double magnify;
  final double bend;
  final double bevel;
  final double dispersion;
  final double rim;
  final double darken;
  final double caustic;

  /// 着色器 / 截图不可用时画这个（保持旧观感，绝不白屏）。
  final Widget? fallback;

  @override
  State<DockLensContent> createState() => _DockLensContentState();
}

class _DockLensContentState extends State<DockLensContent> {
  static final bool _inTest = _detectTest();

  static bool _detectTest() {
    try {
      return Platform.environment['FLUTTER_TEST'] == 'true';
    } catch (_) {
      return false;
    }
  }

  /// 截图倍率：透镜还要再放大 1.14 倍，2 倍截图会糊；胶囊很小，
  /// 3 倍也只有 1100×190 左右，代价可以忽略。
  static const double _captureScale = 3.0;

  /// 两次抓图的最小间隔。
  ///
  /// 抓图会**同步光栅化**（`toImageSync`）并换掉一张纹理，拖拽时每帧都抓
  /// 既卡又容易闪。所以这里不是在「动的时候抓」，而是「停下来抓」：
  /// 拖动途中一直用上一张纹理（图标本身没动，只是 uSource 在变，画面依然对），
  /// 停稳后再补一张最新的（选中态、图标切换都会在这时更新）。
  static const int _minGapMs = 180;

  ui.FragmentShader? _shader;
  ui.Image? _image;
  int _lastCaptureMs = -100000;
  bool _scheduled = false;
  bool _settlePending = false;
  Rect? _settledRect;

  @override
  void initState() {
    super.initState();
    if (_inTest) return;
    // 已经就绪就直接拿（不能在 initState 里 setState）；否则等它加载完。
    _shader = DockLensProgram.create();
    if (_shader == null) {
      DockLensProgram.warmUp();
      DockLensProgram.whenReady(() {
        if (!mounted) return;
        final shader = DockLensProgram.create();
        setState(() => _shader = shader);
        _scheduleCapture();
      });
    }
    _scheduleCapture();
  }

  @override
  void didUpdateWidget(DockLensContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_inTest) return;
    if (oldWidget.dark != widget.dark ||
        oldWidget.selected != widget.selected ||
        oldWidget.signature != widget.signature) {
      // 主题、选中项或语言变了：立即在本帧末重新截一次图标与文字，不受节流阻塞。
      _lastCaptureMs = -100000;
      _scheduleCapture();
    }
    if (oldWidget.rect == widget.rect) return;
    // 还在动：只记一笔，等停下来再抓。
    if (_settlePending) return;
    _settlePending = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _settlePending = false;
      if (!mounted) return;
      // 一帧之后位置没再变 → 认为停稳了。
      if (_settledRect == widget.rect) return;
      _settledRect = widget.rect;
      Future<void>.delayed(const Duration(milliseconds: 120), () {
        if (!mounted) return;
        if (_settledRect != widget.rect) return; // 又动了，这一轮作废
        _scheduleCapture();
      });
    });
  }

  @override
  void dispose() {
    _image?.dispose();
    try {
      _shader?.dispose();
    } catch (_) {
      // 引擎已经回收时忽略。
    }
    super.dispose();
  }

  void _scheduleCapture() {
    if (_inTest || _scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _capture();
    });
  }

  void _capture() {
    if (!mounted || _inTest) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastCaptureMs < _minGapMs) {
      // 刚抓过：这一轮直接跳过（不排队），等下次停稳再说。
      return;
    }
    final object = widget.sourceKey.currentContext?.findRenderObject();
    if (object is! RenderRepaintBoundary) return;
    _lastCaptureMs = now;
    try {
      final image = object.toImageSync(pixelRatio: _captureScale);
      final previous = _image;
      setState(() => _image = image);
      if (previous != null) {
        // 等这一帧画完再释放旧纹理，免得正在采样的图被回收。
        SchedulerBinding.instance.addPostFrameCallback((_) => previous.dispose());
      }
    } catch (_) {
      // 测试环境 / 软件渲染拿不到图：保留上一张，没有就走 fallback。
    }
  }

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    final image = _image;
    final fallback = widget.fallback ?? const SizedBox.shrink();
    if (_inTest || shader == null || image == null) return fallback;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: CustomPaint(
        painter: _LensShaderPainter(
          shader: shader,
          image: image,
          source: widget.rect.topLeft,
          scale: _captureScale,
          radius: widget.radius,
          dark: widget.dark,
          magnify: widget.magnify,
          bend: widget.bend,
          bevel: widget.bevel,
          dispersion: widget.dispersion,
          rim: widget.rim,
          darken: widget.darken,
          caustic: widget.caustic,
          dpr: dpr,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// 把 uniform 按 `shaders/dock_lens.frag` 的声明顺序写进去，然后当画笔用。
class _LensShaderPainter extends CustomPainter {
  const _LensShaderPainter({
    required this.shader,
    required this.image,
    required this.source,
    required this.scale,
    required this.radius,
    required this.dark,
    required this.magnify,
    required this.bend,
    required this.bevel,
    required this.dispersion,
    required this.rim,
    required this.darken,
    required this.caustic,
    required this.dpr,
  });

  final ui.FragmentShader shader;
  final ui.Image image;

  /// 透镜左上角在纹理坐标系里的位置（dp）。
  final Offset source;
  final double scale;
  final double radius;
  final bool dark;
  final double magnify;
  final double bend;
  final double bevel;
  final double dispersion;
  final double rim;
  final double darken;
  final double caustic;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || image.width == 0) return;
    var index = 0;
    void put(double value) => shader.setFloat(index++, value);

    // 顺序必须与 shaders/dock_lens.frag 完全一致（21 floats + 1 sampler）。
    // uSize
    put(size.width);
    put(size.height);
    // uTexSize（px）
    put(image.width.toDouble());
    put(image.height.toDouble());
    // uSource（dp）
    put(source.dx);
    put(source.dy);
    // uScale / uMagnify / uBend / uBevel / uDispersion / uRadius
    put(scale);
    put(magnify);
    put(bend);
    put(bevel);
    put(dispersion);
    put(radius);
    // uTint：极淡的水晶底色，不遮挡底下折射出来的背景与内容
    final tint = dark ? const Color(0xFF101926) : Colors.white;
    put(tint.r);
    put(tint.g);
    put(tint.b);
    put(dark ? 0.06 : 0.04);
    // uBrightness / uRim / uDark / uCaustic / uDpr
    put(dark ? 1.08 : 1.03);
    put(rim);
    put(darken);
    put(caustic);
    put(dpr);

    shader.setImageSampler(0, image);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_LensShaderPainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.source != source ||
      oldDelegate.scale != scale ||
      oldDelegate.radius != radius ||
      oldDelegate.dark != dark ||
      oldDelegate.magnify != magnify ||
      oldDelegate.bend != bend ||
      oldDelegate.bevel != bevel ||
      oldDelegate.dispersion != dispersion ||
      oldDelegate.rim != rim ||
      oldDelegate.darken != darken ||
      oldDelegate.caustic != caustic ||
      oldDelegate.dpr != dpr;
}
