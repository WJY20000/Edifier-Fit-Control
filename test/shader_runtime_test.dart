import 'dart:io';
import 'dart:ui' as ui;

import 'package:edifier_fit/protocol/engine.dart';
import 'package:edifier_fit/protocol/models.dart';
import 'package:edifier_fit/protocol/opcodes.dart';
import 'package:edifier_fit/state/session.dart';
import 'package:edifier_fit/ui/app.dart';
import 'package:edifier_fit/ui/dock_lens.dart';
import 'package:edifier_fit/ui/glass_render.dart';
import 'package:edifier_fit/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:async';

class _NullLink implements EdifierLink {
  final StreamController<List<int>> _in = StreamController<List<int>>.broadcast();

  @override
  Stream<List<int>> get incoming => _in.stream;

  @override
  int get chunkSize => 20;

  @override
  Future<void> write(List<int> data) async {}
}

Session _demoSession() {
  final engine = EdifierEngine(link: _NullLink());
  engine.caps.battery = true;
  engine.caps.noise = true;
  engine.caps.ambientLevel = true;
  engine.caps.scene = true;
  engine.caps.ldac = true;
  engine.caps.soundEffect = true;
  engine.caps.rename = true;
  engine.state.battery = 82;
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
  session.deviceId = '6c:16:29:e7:b5:41';
  return session;
}

/// 生成一张带丰富渐变与图形的离屏纹理，用来在单元测试里实测着色器 uniform 与采样。
Future<ui.Image> _makeTestTexture(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final rect = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  canvas.drawRect(
    rect,
    Paint()
      ..shader = ui.Gradient.linear(
        rect.topLeft,
        rect.bottomRight,
        const [Color(0xFF0A1424), Color(0xFF1A3A68), Color(0xFF3E2668)],
        const [0.0, 0.55, 1.0],
      ),
  );
  canvas.drawCircle(
    Offset(width * 0.72, height * 0.28),
    width * 0.34,
    Paint()..color = const Color(0xFF0088C9),
  );
  canvas.drawCircle(
    Offset(width * 0.26, height * 0.72),
    width * 0.30,
    Paint()..color = const Color(0xFFE85CC8),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

void main() {
  testWidgets('实测 glass_pane.frag 与 dock_lens.frag 加载、uniform 绑定与真实渲染无异常',
      (tester) async {
    await tester.runAsync(() async {
      final paneProgram = await ui.FragmentProgram.fromAsset(GlassPaneProgram.asset);
      final lensProgram = await ui.FragmentProgram.fromAsset(DockLensProgram.asset);

      final backImg = await _makeTestTexture(320, 240);
      final contentImg = await _makeTestTexture(320, 120);

      final paneShader = paneProgram.fragmentShader();
      final lensShader = lensProgram.fragmentShader();
      try {
        // 1. 绑定 GlassTextures 并实测 GlassPanePainter（卡片 + 胶囊 + 凸起透镜三种光学模式）。
        GlassTextures.backdrop.value = GlassTexture(
          image: backImg,
          bounds: const Rect.fromLTWH(0, 0, 640, 480),
          dpr: 0.5,
          generation: 1,
        );
        GlassTextures.content.value = GlassTexture(
          image: contentImg,
          bounds: const Rect.fromLTWH(0, 360, 640, 120),
          dpr: 1.0,
          generation: 1,
        );

        final dummyKey = GlobalKey();
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        for (final entry in <(GlassSourceKind, GlassOptics, double)>[
          (GlassSourceKind.backdrop, GlassOptics.card(true), 6.0),
          (GlassSourceKind.backdrop, GlassOptics.hero(false), 7.0),
          (GlassSourceKind.content, GlassOptics.pill(true), 5.0),
          (GlassSourceKind.content, GlassOptics.lens(true, lift: 0.8), 0.5),
          (GlassSourceKind.backdrop, GlassOptics.flat(false), 8.0),
        ]) {
          final painter = GlassPanePainter(
            target: dummyKey,
            source: entry.$1,
            radius: 22,
            frost: entry.$3,
            tint: const Color(0xFF131924),
            tintAlpha: 0.45,
            dark: true,
            optics: entry.$2,
            shaderProvider: () => paneShader,
            repaint: GlassTextures.backdrop,
            screenDpr: 2.0,
          );
          painter.paint(canvas, const Size(320, 140));
        }
        final panePic = recorder.endRecording();
        final renderedPane = await panePic.toImage(320, 140);
        expect(renderedPane.width, 320);
        expect(renderedPane.height, 140);
        renderedPane.dispose();
        panePic.dispose();

        // 2. 实测 dock_lens.frag 的全部 19 个 float uniform + 1 sampler。
        var idx = 0;
        void put(double v) => lensShader.setFloat(idx++, v);
        put(96); put(56); // uSize
        put(320); put(120); // uTexSize
        put(10); put(2); // uSource
        put(2.0); // uScale
        put(1.14); // uMagnify
        put(10.0); // uBend
        put(11.0); // uBevel
        put(0.65); // uDispersion
        put(28.0); // uRadius
        put(1.0); put(1.0); put(1.0); put(0.08); // uTint
        put(1.06); // uBrightness
        put(0.55); // uRim
        put(2.0); // uDpr
        expect(idx, 19);
        lensShader.setImageSampler(0, contentImg);

        final lensRec = ui.PictureRecorder();
        final lensCanvas = Canvas(lensRec);
        lensCanvas.drawRect(
          const Rect.fromLTWH(0, 0, 96, 56),
          Paint()..shader = lensShader,
        );
        final lensPic = lensRec.endRecording();
        final renderedLens = await lensPic.toImage(96, 56);
        expect(renderedLens.width, 96);
        expect(renderedLens.height, 56);
        renderedLens.dispose();
        lensPic.dispose();
      } finally {
        GlassTextures.backdrop.value = null;
        GlassTextures.content.value = null;
        paneShader.dispose();
        lensShader.dispose();
        backImg.dispose();
        contentImg.dispose();
      }
    });
  });

  // 本地调试预览：设置 PREVIEW_OUT_DIR 环境变量时导出真机比例 UI 截图，CI 默认跳过。
  final previewDir = Platform.environment['PREVIEW_OUT_DIR'];
  testWidgets('本地调试：渲染亮/暗色与窄/宽屏预览图', skip: previewDir == null,
      (tester) async {
    final outDir = Directory(previewDir!)..createSync(recursive: true);

    Future<void> snap(
      String name,
      Size size,
      Brightness brightness, {
      bool connected = true,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      final session = connected ? _demoSession() : Session();
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: FitTheme.build(brightness),
            home: HomeShell(session: session),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 950));

      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1.0);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File('${outDir.path}/$name.png')
            .writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      session.dispose();
    }

    await snap('phone_dark_device', const Size(390, 844), Brightness.dark);
    await snap('phone_light_device', const Size(390, 844), Brightness.light);
    await snap('desktop_dark_device', const Size(1280, 860), Brightness.dark);
    await snap('desktop_light_device', const Size(1280, 860), Brightness.light);

    // 额外导出真·着色器渲染的 Liquid Glass 26 样本卡（实测折射、色散、45°双瓣高光）。
    await tester.runAsync(() async {
      final paneProgram = await ui.FragmentProgram.fromAsset(GlassPaneProgram.asset);
      final bg = await _makeTestTexture(640, 400);
      final shader = paneProgram.fragmentShader();
      try {
        GlassTextures.backdrop.value = GlassTexture(
          image: bg,
          bounds: const Rect.fromLTWH(0, 0, 640, 400),
          dpr: 1.0,
          generation: 1,
        );
        final rec = ui.PictureRecorder();
        final canvas = Canvas(rec);
        canvas.drawImage(bg, Offset.zero, Paint());

        canvas.save();
        canvas.translate(70, 80);
        final painter = GlassPanePainter(
          target: GlobalKey(),
          source: GlassSourceKind.backdrop,
          radius: 36,
          frost: 4.5,
          tint: const Color(0xFFFAFAFC),
          tintAlpha: 0.24,
          dark: false,
          optics: GlassOptics.pill(false),
          shaderProvider: () => shader,
          repaint: GlassTextures.backdrop,
          screenDpr: 2.0,
        );
        // 模拟面板位于 (70, 80)：直接把 backdrop bounds 偏置为 (-70, -80) 以精准对齐坐标。
        GlassTextures.backdrop.value = GlassTexture(
          image: bg,
          bounds: const Rect.fromLTWH(-70, -80, 640, 400),
          dpr: 1.0,
          generation: 2,
        );
        painter.paint(canvas, const Size(500, 240));
        canvas.restore();

        final pic = rec.endRecording();
        final img = await pic.toImage(640, 400);
        final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
        File('${outDir.path}/shader_liquid_glass_26.png')
            .writeAsBytesSync(bytes!.buffer.asUint8List());
        img.dispose();
        pic.dispose();
      } finally {
        GlassTextures.backdrop.value = null;
        shader.dispose();
        bg.dispose();
      }
    });

    tester.view.reset();
  });
}
