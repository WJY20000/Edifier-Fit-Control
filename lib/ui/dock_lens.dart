import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// 加载 `shaders/dock_lens.frag`（底部胶囊的 Liquid Glass 26 透镜着色器）。
class DockLensProgram {
  DockLensProgram._();

  static const String asset = 'shaders/dock_lens.frag';

  static ui.FragmentProgram? _program;
  static bool _loading = false;
  static bool _failed = false;
  static final List<VoidCallback> _waiting = <VoidCallback>[];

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

/// Liquid Glass 26 底部胶囊浮动透镜内容层。
///
/// 做法：
/// 1. 抓取胶囊高亮图标层（仅胶囊大小的一条透明底小图，按 `dpr.clamp(1.5, 2.5)` 控显存）；
/// 2. 拖动途中不反复 `toImageSync`，只更新 `uSource` 偏移；尺寸 / 主题 / 文案变化或停稳后
///    通过单个防抖 `Timer` 刷新一次纹理，避免产生大量悬空 Future；
/// 3. 着色器按 Liquid Glass 26 光学模型放大、圆弧折射、克制角部色散并叠加 45° 双瓣高光。
class DockLensContent extends StatefulWidget {
  const DockLensContent({
    super.key,
    required this.sourceKey,
    required this.rect,
    required this.radius,
    required this.dark,
    this.selected = 0,
    this.signature = '',
    this.magnify = 1.08,
    this.bend = 8.0,
    this.bevel = 11.0,
    this.dispersion = 0.45,
    this.rim = 0.42,
    this.tintAlpha = 0.08,
    this.fallback,
  });

  final GlobalKey sourceKey;
  final Rect rect;
  final double radius;
  final bool dark;
  final int selected;
  final String signature;
  final double magnify;
  final double bend;
  final double bevel;
  final double dispersion;
  final double rim;
  final double tintAlpha;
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

  static const int _minGapMs = 160;

  ui.FragmentShader? _shader;
  ui.Image? _image;
  double _capturedScale = 2.0;
  Size? _lastSourceSize;
  int _lastCaptureMs = -100000;
  bool _scheduled = false;
  Timer? _settleTimer;

  @override
  void initState() {
    super.initState();
    if (_inTest) return;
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
      _lastCaptureMs = -100000;
      _scheduleCapture();
    }
    if (oldWidget.rect != widget.rect) {
      // 单个可取消防抖定时器，替代原来每帧创建一个 Future.delayed。
      _settleTimer?.cancel();
      _settleTimer = Timer(const Duration(milliseconds: 140), () {
        if (!mounted) return;
        _scheduleCapture();
      });
    }
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _settleTimer = null;
    final img = _image;
    _image = null;
    if (img != null) _disposeSafely(img);
    try {
      _shader?.dispose();
    } catch (_) {}
    super.dispose();
  }

  static void _disposeSafely(ui.Image image) {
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
    final object = widget.sourceKey.currentContext?.findRenderObject();
    if (object is! RenderRepaintBoundary) return;
    if (!object.hasSize || object.size.isEmpty) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final sizeChanged = _lastSourceSize != object.size;
    if (!sizeChanged && _image != null && now - _lastCaptureMs < _minGapMs) {
      return;
    }

    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final scale = dpr.clamp(1.5, 2.5).toDouble();
    final ui.Image image;
    try {
      image = object.toImageSync(pixelRatio: scale);
    } catch (_) {
      // 抓图失败不更新 _lastCaptureMs，下次允许立即重试。
      return;
    }
    if (image.width <= 0 || image.height <= 0) {
      image.dispose();
      return;
    }
    _lastCaptureMs = now;
    _lastSourceSize = object.size;
    final previous = _image;
    setState(() {
      _image = image;
      _capturedScale = scale;
    });
    if (previous != null) {
      _disposeSafely(previous);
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
          scale: _capturedScale,
          radius: widget.radius,
          dark: widget.dark,
          magnify: widget.magnify,
          bend: widget.bend,
          bevel: widget.bevel,
          dispersion: widget.dispersion,
          rim: widget.rim,
          tintAlpha: widget.tintAlpha,
          dpr: dpr,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// 将 uniform 按 `shaders/dock_lens.frag` 的声明顺序写入（19 floats + 1 sampler）。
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
    required this.tintAlpha,
    required this.dpr,
  });

  final ui.FragmentShader shader;
  final ui.Image image;
  final Offset source;
  final double scale;
  final double radius;
  final bool dark;
  final double magnify;
  final double bend;
  final double bevel;
  final double dispersion;
  final double rim;
  final double tintAlpha;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || image.width == 0 || image.height == 0) return;
    var index = 0;
    void put(double value) => shader.setFloat(index++, value);

    // 顺序必须与 shaders/dock_lens.frag 完全一致（19 floats + 1 sampler）。
    put(size.width); // uSize (0..1)
    put(size.height);
    put(image.width.toDouble()); // uTexSize (2..3)
    put(image.height.toDouble());
    put(source.dx); // uSource (4..5)
    put(source.dy);
    put(scale); // uScale (6)
    put(magnify); // uMagnify (7)
    put(bend); // uBend (8)
    put(bevel); // uBevel (9)
    put(dispersion); // uDispersion (10)
    put(radius); // uRadius (11)
    final tint = dark ? Colors.white : Colors.black;
    put(tint.r); // uTint (12..15)
    put(tint.g);
    put(tint.b);
    put(tintAlpha.clamp(0.0, 1.0).toDouble());
    put(dark ? 1.06 : 1.02); // uBrightness (16)
    put(rim); // uRim (17)
    put(dpr); // uDpr (18)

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
      oldDelegate.tintAlpha != tintAlpha ||
      oldDelegate.dpr != dpr;
}
