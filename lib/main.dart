import 'package:flutter/material.dart';

import 'platform/single_instance.dart';
import 'ui/already_running.dart';
import 'ui/app.dart';
import 'ui/dock_lens.dart';
import 'ui/glass_render.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 只允许一个实例：第二个实例会和第一个抢同一只耳机的 BLE 连接。
  if (!SingleInstance.acquire()) {
    runApp(const AlreadyRunningApp());
    return;
  }
  // 尽早并行预热两份着色器，不等首帧构建完才开始加载，加快液态玻璃呈现速度。
  GlassPaneProgram.warmUp();
  DockLensProgram.warmUp();
  runApp(const FitApp());
}
