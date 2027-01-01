import 'dart:async';
import 'dart:io' show exit;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show SystemNavigator;

import '../state/session.dart';

/// 清理流程的总预算：超过这个时间就不再等，直接结束进程。
const Duration _kShutdownBudget = Duration(seconds: 8);

Future<void>? _quitInFlight;

/// 真正退出应用：先展示退出反馈、断开耳机、停掉扫描，再结束进程。
///
/// 幂等防重入：窗口右上角 ×、Android 返回键、设置页「退出应用」走同一条路径，
/// 连续触发不会重复启动多个兜底定时器。
Future<void> quitApp(Session session) {
  return _quitInFlight ??= _quitImpl(session).whenComplete(() {
    _quitInFlight = null;
  });
}

Future<void> _quitImpl(Session session) async {
  session.markQuitting();
  var cleanedUp = false;
  final watchdog = Timer(_kShutdownBudget, () {
    if (cleanedUp) return;
    exit(0);
  });

  try {
    await session.shutdown().timeout(_kShutdownBudget - const Duration(seconds: 1));
  } catch (_) {
    // 超时或报错都继续往下走：退出不能被清理流程拦住。
  }
  cleanedUp = true;
  watchdog.cancel();

  if (defaultTargetPlatform == TargetPlatform.android) {
    await SystemNavigator.pop();
    return;
  }
  // Windows 上断开 GATT 是异步系统调用，留出短暂落地时间，避免下次启动卡半开连接。
  await Future<void>.delayed(const Duration(milliseconds: 300));
  exit(0);
}
