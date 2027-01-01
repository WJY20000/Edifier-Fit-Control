import 'dart:io' show exit;

import 'package:flutter/material.dart';

import 'theme.dart';

/// 第二个实例的界面：告诉他「已经有一个在跑了」，而不是让他面对
/// 一个连不上、又不停重连的窗口。
///
/// 这不是限制功能 —— 两个进程抢同一只耳机的 BLE 连接，谁都连不好。
class AlreadyRunningApp extends StatelessWidget {
  const AlreadyRunningApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: FitTheme.light,
      darkTheme: FitTheme.dark,
      home: Scaffold(
        body: Builder(
          builder: (context) {
            final theme = Theme.of(context);
            final dark = FitTheme.isDark(context);
            final muted = theme.colorScheme.onSurface.withValues(alpha: 0.62);
            return DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: dark
                      ? const [Color(0xFF070B12), Color(0xFF0D1724), Color(0xFF080C14)]
                      : const [Color(0xFFF3F6FC), Color(0xFFEAF0FA), Color(0xFFF6F2FA)],
                ),
              ),
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(28),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(FitRadius.hero),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: dark
                              ? [
                                  const Color(0xFF17202C).withValues(alpha: 0.86),
                                  const Color(0xFF101620).withValues(alpha: 0.78),
                                ]
                              : [
                                  Colors.white.withValues(alpha: 0.90),
                                  const Color(0xFFF3F6FC).withValues(alpha: 0.80),
                                ],
                        ),
                        border: Border.all(
                          color: dark
                              ? Colors.white.withValues(alpha: 0.14)
                              : Colors.white.withValues(alpha: 0.90),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: dark ? 0.34 : 0.08),
                            blurRadius: 32,
                            spreadRadius: -10,
                            offset: const Offset(0, 14),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  FitColors.accent.withValues(alpha: 0.22),
                                  FitColors.auroraCyan.withValues(alpha: 0.10),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: FitColors.accent.withValues(alpha: 0.30),
                              ),
                            ),
                            child: Icon(
                              Icons.headphones_rounded,
                              size: 28,
                              color: FitTheme.accentOf(context),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            '程序已经在运行',
                            style: theme.textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '同一时间只能开一个实例：两个进程会抢同一只耳机的蓝牙连接，'
                            '表现就是「显示已断开、一直重连、却怎么都连不上」。\n\n'
                            '请切换到已经打开的窗口。\n'
                            '如果找不到窗口（或者它卡住了），打开任务管理器结束 '
                            'EdifierFitControl.exe，再重新启动。',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: muted,
                              height: 1.6,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Already running. Only one instance can hold the headphones. '
                            'Switch to the existing window, or end EdifierFitControl.exe '
                            'in Task Manager and start again.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                              height: 1.55,
                            ),
                          ),
                          const SizedBox(height: 22),
                          Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton(
                              onPressed: () => exit(0),
                              child: const Text('退出 / Quit'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
