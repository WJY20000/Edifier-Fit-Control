import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

import '../ble/ble_controller.dart';
import '../config.dart';
import '../i18n/l10n.dart';
import '../protocol/engine.dart';
import '../protocol/frame.dart';
import '../protocol/models.dart';

enum SessionPhase { idle, connecting, connected }

/// 应用状态：BLE 连接、协议引擎、偏好设置。
class Session extends ChangeNotifier {
  static const String _kLocale = 'locale';
  static const String _kTheme = 'themeMode';
  static const String _kAutoReconnect = 'autoReconnect';
  static const String _kLastId = 'lastDeviceId';
  static const String _kLastName = 'lastDeviceName';
  static const String _kTargetMac = 'targetMac';
  static const String _kMacCleared = 'targetMacCleared';
  static const Set<String> _themeModes = {'system', 'dark', 'light'};

  SharedPreferences? _prefs;

  final BleController ble = BleController();
  final StreamController<List<int>> _notifications =
      StreamController<List<int>>.broadcast();

  StreamSubscription<List<DiscoveredDevice>>? _scanSub;
  StreamSubscription<BleConnectionChange>? _disconnectSub;
  StreamSubscription<EdifierFrame>? _frameSub;
  Timer? _batteryTimer;
  Timer? _scanTimer;

  SessionPhase phase = SessionPhase.idle;
  EdifierEngine? engine;
  UniversalBleLink? link;

  String? deviceId;

  /// 用户固定下来的那台耳机（**BLE 地址**）。扫描不到时可以直接连它。
  String? targetMac;

  /// 用户点过「取消固定」：别再用内置地址自动填回去。
  bool _macCleared = false;
  String? deviceName;
  String? peripheralName;

  String? lastError;
  String? notice;
  bool _intentionalDisconnect = false;
  bool _disposed = false;
  bool _shuttingDown = false;
  bool quitting = false;

  /// 单调递增的连接代际号：手动连接、取消连接、断开或退出都会推进代际，
  /// 确保滞后的异步自动重连/连接回调不会把状态改乱。
  int _connectEpoch = 0;

  /// 当前正在进行的连接是否由启动自动重连发起（手动连接随时可抢占）。
  bool _connectingAuto = false;

  List<DiscoveredDevice> devices = const [];

  String locale = 'zh';
  String themeMode = 'system';
  bool autoReconnect = true;

  L10n get l10n => L10n(locale);

  bool get connected => phase == SessionPhase.connected && engine != null;

  DeviceState? get device => engine?.state;
  Capabilities? get caps => engine?.caps;
  NegotiationResult? get negotiation => _negotiation;
  NegotiationResult? _negotiation;

  List<LogEntry> get logs => engine?.log ?? const [];

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  void markQuitting() {
    if (quitting) return;
    quitting = true;
    notifyListeners();
  }

  Future<void> init() async {
    try {
      _prefs = await SharedPreferences.getInstance();
    } catch (_) {
      _prefs = null; // 读取失败就退回默认值，不影响主流程
    }
    if (_disposed) return;

    final storedLocale = _prefs?.getString(_kLocale);
    locale = L10n.supported.contains(storedLocale) ? storedLocale! : 'zh';
    final storedTheme = _prefs?.getString(_kTheme);
    themeMode = _themeModes.contains(storedTheme) ? storedTheme! : 'system';
    autoReconnect = _prefs?.getBool(_kAutoReconnect) ?? true;

    var storedMac = BleController.normalizeAddress(_prefs?.getString(_kTargetMac));
    _macCleared = _prefs?.getBool(_kMacCleared) ?? false;
    if (storedMac == kMyHeadsetClassicMac) {
      storedMac = kMyHeadsetBleMac;
      _prefs?.setString(_kTargetMac, kMyHeadsetBleMac);
    }
    targetMac = storedMac ?? (_macCleared ? null : kMyHeadsetBleMac);

    ble.installListeners();
    _scanSub = ble.scanResults.listen((list) {
      if (_disposed) return;
      devices = list;
      _learnAddress(list);
      notifyListeners();
    });
    _disconnectSub = ble.disconnects.listen((change) {
      if (_disposed) return;
      if (!BleController.sameAddress(change.deviceId, deviceId)) return;
      if (_intentionalDisconnect) return;
      if (phase == SessionPhase.idle && engine == null) return;
      lastError = change.error ?? l10n.t('status.disconnected');
      _connectEpoch++;
      _connectingAuto = false;
      phase = SessionPhase.idle;
      unawaited(_teardown(keepDevice: true));
      notifyListeners();
    });

    UniversalBle.onValueChange = (value) {
      final current = link;
      if (current == null) return;
      if (!BleController.sameAddress(value.deviceId, current.deviceId)) return;
      if (!BleController.sameUuid(value.characteristicId, current.gatt.notify)) return;
      if (!_notifications.isClosed) _notifications.add(value.value);
    };

    notifyListeners();

    if (autoReconnect) {
      final last = targetMac ?? _prefs?.getString(_kLastId);
      if (last != null && last.isNotEmpty) {
        final normalized = BleController.normalizeAddress(last);
        final name = _prefs?.getString(_kLastName) ??
            (normalized == kMyHeadsetBleMac || normalized == kMyHeadsetClassicMac
                ? kMyHeadsetName
                : null);
        // 等首帧渲染完成后再启动后台重连，绝不抢占冷启动 UI 首帧和着色器编译。
        _afterFirstFrame(() {
          if (_disposed || _shuttingDown || connected || phase == SessionPhase.connecting) {
            return;
          }
          unawaited(_autoReconnectFlow(last, name));
        });
      }
    }
  }

  void _afterFirstFrame(VoidCallback fn) {
    try {
      WidgetsBinding.instance.addPostFrameCallback((_) => fn());
    } catch (_) {
      Future<void>.microtask(fn);
    }
  }

  Future<void> _autoReconnectFlow(String last, String? name) async {
    final epoch = _connectEpoch;
    // 先静默确认权限与蓝牙开关：避免 Android 12+ 未授权时直接抛 SecurityException，
    // 也避免蓝牙关闭时白等超时。
    if (!await ble.canAutoReconnect()) return;
    if (_disposed || _shuttingDown || _connectEpoch != epoch || connected) return;

    await connectTo(last, name, auto: true).catchError((Object _) {});
    if (_disposed || _shuttingDown || connected) return;
    // 如果用户已经取消或发起手动连接/扫描，立刻停止后续预热重试。
    if (_connectEpoch != epoch + 1 || ble.isScanning) return;

    await ble.warmUp(duration: const Duration(seconds: 2));
    if (_disposed || _shuttingDown || connected) return;
    if (_connectEpoch != epoch + 1 || ble.isScanning) return;

    final retry = targetMac ?? last;
    await connectTo(retry, name, auto: true).catchError((Object _) {});
  }

  /// 扫描到「我那只耳机」时，把它真正的 BLE 地址记下来。
  void _learnAddress(List<DiscoveredDevice> list) {
    if (_macCleared) return;
    final mine = list.where((d) => d.mine).toList();
    if (mine.isEmpty) return;
    final id = mine.first.id;
    if (BleController.sameAddress(targetMac, id)) return;
    final auto = targetMac == null ||
        BleController.sameAddress(targetMac, kMyHeadsetBleMac) ||
        BleController.sameAddress(targetMac, kMyHeadsetClassicMac);
    if (!auto) return;
    final canonical = BleController.normalizeAddress(id) ?? id;
    targetMac = canonical;
    _prefs?.setString(_kTargetMac, canonical);
  }

  void setLocale(String value) {
    if (!L10n.supported.contains(value) || value == locale) return;
    locale = value;
    _prefs?.setString(_kLocale, value);
    notifyListeners();
  }

  void setThemeMode(String value) {
    if (!_themeModes.contains(value) || value == themeMode) return;
    themeMode = value;
    _prefs?.setString(_kTheme, value);
    notifyListeners();
  }

  void setAutoReconnect(bool value) {
    autoReconnect = value;
    _prefs?.setBool(_kAutoReconnect, value);
    notifyListeners();
  }

  Future<void> startScan({bool all = false}) async {
    lastError = null;
    final problem = await ble.prepare();
    if (_disposed) return;
    if (problem != null) {
      lastError = problem;
      notifyListeners();
      return;
    }
    devices = const [];
    notifyListeners();
    try {
      await ble.startScan(all: all);
      _scanTimer?.cancel();
      _scanTimer = Timer(const Duration(seconds: 20), () {
        unawaited(stopScan());
      });
    } catch (error) {
      lastError = '$error';
    }
    notifyListeners();
  }

  Future<void> stopScan() async {
    _scanTimer?.cancel();
    _scanTimer = null;
    await ble.stopScan();
    notifyListeners();
  }

  /// 取消当前正在进行的连接（包括启动时的自动重连）。
  void cancelConnect() {
    if (phase != SessionPhase.connecting) return;
    final id = deviceId;
    _connectEpoch++;
    _connectingAuto = false;
    phase = SessionPhase.idle;
    notifyListeners();
    if (id != null) {
      unawaited(ble.disconnect(id));
    }
  }

  Future<void> connect(DiscoveredDevice device) async {
    final problem = await ble.prepare();
    if (_disposed) return;
    if (problem != null) {
      lastError = problem;
      notifyListeners();
      return;
    }
    await connectTo(device.id, device.name, auto: false);
  }

  Future<void> connectTo(String id, String? name, {required bool auto}) async {
    if (_disposed || _shuttingDown) return;
    if (phase == SessionPhase.connecting) {
      // 启动后台自动重连进行中时，允许用户的手动连接直接抢占，避免界面点连接无响应。
      if (auto || !_connectingAuto) return;
    }
    if (BleController.sameAddress(deviceId, id) && connected) return;

    final epoch = ++_connectEpoch;
    _connectingAuto = auto;
    final previousId = deviceId;
    await _teardown(keepDevice: false);
    if (_disposed || _shuttingDown || _connectEpoch != epoch) return;

    if (previousId != null && !BleController.sameAddress(previousId, id)) {
      try {
        await ble.disconnect(previousId).timeout(const Duration(seconds: 3));
      } catch (_) {}
      if (_disposed || _shuttingDown || _connectEpoch != epoch) return;
    }

    phase = SessionPhase.connecting;
    deviceId = id;
    deviceName = name;
    if (!auto) lastError = null;
    notifyListeners();

    try {
      // 自动重连用短超时 + 单次尝试（总预算 ~12s），避免耳机未开机时把界面锁在骨架屏 80 秒。
      final candidates = await ble.connectCandidates(
        id,
        timeout: auto ? const Duration(seconds: 5) : const Duration(seconds: 12),
        maxAttempts: auto ? 1 : 3,
      );
      if (_disposed || _shuttingDown || _connectEpoch != epoch) {
        unawaited(ble.disconnect(id));
        return;
      }

      NegotiationResult? negotiation;

      for (var index = 0; index < candidates.length; index++) {
        if (_disposed || _shuttingDown || _connectEpoch != epoch) {
          unawaited(ble.disconnect(id));
          return;
        }
        final gatt = candidates[index];
        final bleLink = UniversalBleLink(
          deviceId: id,
          gatt: gatt,
          notifications: _notifications.stream,
        );
        link = bleLink;

        final edifier = EdifierEngine(link: bleLink);
        edifier.serviceUuid = gatt.service;
        edifier.writeUuid = gatt.write;
        edifier.notifyServiceUuid = gatt.notifyService;
        edifier.notifyUuid = gatt.notify;
        for (final line in ble.lastGattDump) {
          edifier.logInfo(line);
        }
        engine = edifier;
        await _frameSub?.cancel();
        _frameSub = edifier.frames.listen((_) => notifyListeners());
        edifier.start();

        phase = SessionPhase.connected;
        _connectingAuto = false;
        notifyListeners();

        var attempt = NegotiationResult(
          ok: false,
          framing: edifier.framing,
          responseHead: edifier.responseHead,
          serviceUuid: gatt.service,
          writeUuid: gatt.write,
          notifyUuid: gatt.notify,
          error: 'no answer',
        );
        try {
          await bleLink.requestMtu(247);
          await bleLink.subscribe();
          if (_disposed || _shuttingDown || _connectEpoch != epoch) {
            await bleLink.unsubscribe();
            await edifier.dispose();
            return;
          }
          attempt = await edifier.negotiate();
        } catch (error) {
          attempt = NegotiationResult(
            ok: false,
            framing: edifier.framing,
            responseHead: edifier.responseHead,
            serviceUuid: gatt.service,
            writeUuid: gatt.write,
            notifyUuid: gatt.notify,
            error: '$error',
          );
        }
        if (_disposed || _shuttingDown || _connectEpoch != epoch) {
          return;
        }
        negotiation = attempt;
        if (attempt.ok) break;
        if (index == candidates.length - 1) break;
        await bleLink.unsubscribe();
        await edifier.dispose();
      }

      if (_disposed || _shuttingDown || _connectEpoch != epoch) return;

      _negotiation = negotiation;
      if (negotiation == null || !negotiation.ok) {
        if (!auto) lastError = negotiation?.error ?? 'no answer';
        notifyListeners();
        return;
      }

      peripheralName = engine?.state.name ?? name;
      _prefs?.setString(_kLastId, id);
      _prefs?.setString(_kLastName, name ?? '');
      targetMac = BleController.normalizeAddress(id) ?? targetMac;
      if (targetMac != null) _prefs?.setString(_kTargetMac, targetMac!);
      _startBatteryTimer();
      notifyListeners();
    } catch (error) {
      if (_disposed || _shuttingDown || _connectEpoch != epoch) return;
      if (!auto) lastError = '$error';
      _connectingAuto = false;
      phase = SessionPhase.idle;
      notifyListeners();
    }
  }

  /// 固定 / 取消固定这台耳机。
  Future<void> setTargetMac(String? raw) async {
    final mac = BleController.normalizeAddress(raw);
    targetMac = mac;
    _macCleared = mac == null;
    if (mac == null) {
      _prefs?.remove(_kTargetMac);
      _prefs?.setBool(_kMacCleared, true);
    } else {
      _prefs?.setString(_kTargetMac, mac);
      _prefs?.remove(_kMacCleared);
    }
    notifyListeners();
  }

  /// 不扫描，直接连固定地址（也接受用户当场输入的地址）。
  Future<bool> connectByAddress(String raw) async {
    final mac = BleController.normalizeAddress(raw);
    if (mac == null) {
      lastError = l10n.t('scan.macInvalid');
      notifyListeners();
      return false;
    }
    final problem = await ble.prepare();
    if (_disposed) return false;
    if (problem != null) {
      lastError = problem;
      notifyListeners();
      return false;
    }
    final target = mac == kMyHeadsetClassicMac ? kMyHeadsetBleMac : mac;
    await setTargetMac(target);
    await connectTo(target, null, auto: false);
    if (connected) return true;
    if (_disposed || _shuttingDown) return false;

    await ble.warmUp();
    if (_disposed || _shuttingDown) return false;
    final retry = targetMac ?? target;
    await connectTo(retry, null, auto: false);
    if (connected) {
      await setTargetMac(retry);
      return true;
    }
    return false;
  }

  Future<bool> pairTarget() async {
    final mac = targetMac;
    if (mac == null) return false;
    final ok = await ble.pair(mac);
    notifyListeners();
    return ok;
  }

  Future<List<DiscoveredDevice>> systemDevices() async {
    final problem = await ble.prepare();
    if (_disposed) return const [];
    if (problem != null) {
      lastError = problem;
      notifyListeners();
      return const [];
    }
    try {
      return await ble.systemDevices();
    } catch (error) {
      lastError = '$error';
      notifyListeners();
      return const [];
    }
  }

  /// 重新读一遍电量、身份与控制项。
  Future<void> reread() async {
    final edifier = engine;
    if (edifier == null) return;
    await _serialized(() async {
      try {
        _negotiation = await edifier.negotiate();
      } catch (error) {
        lastError = '$error';
      }
      notifyListeners();
      return true;
    });
  }

  /// 刷新电量：走串行队列，避免每 2 分钟定时刷新与用户操作交错抢 BLE 通道。
  Future<void> refreshBattery() async {
    await _serialized(() async {
      final edifier = engine;
      if (edifier == null) return false;
      await edifier.refreshBattery();
      notifyListeners();
      return true;
    });
  }

  Future<void> _controlQueue = Future<void>.value();

  Future<bool> _serialized(Future<bool> Function() task) {
    final previous = _controlQueue;
    final done = Completer<void>();
    _controlQueue = done.future;
    return previous.then((_) async {
      if (_disposed) return false;
      return await task();
    }).whenComplete(() {
      if (!done.isCompleted) done.complete();
    });
  }

  static const List<Duration> _healBackoff = [
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 6),
    Duration(seconds: 10),
    Duration(seconds: 15),
  ];

  int _healFailures = 0;
  DateTime? _nextHealAt;

  void _noteHealFailed() {
    final next = _healFailures + 1;
    _healFailures = next > _healBackoff.length ? _healBackoff.length : next;
    _nextHealAt = DateTime.now().add(_healBackoff[_healFailures - 1]);
  }

  void _noteHealOk() {
    _healFailures = 0;
    _nextHealAt = null;
  }

  Future<bool> _runOrHeal(Future<bool> Function(EdifierEngine engine) action) async {
    final edifier = engine;
    if (edifier == null) return false;
    try {
      if (await action(edifier)) {
        _noteHealOk();
        return true;
      }
    } catch (_) {}
    if (!connected || _disposed) return false;

    final now = DateTime.now();
    final next = _nextHealAt;
    if (next != null && now.isBefore(next)) return false;
    try {
      _negotiation = await edifier.negotiate();
    } catch (_) {
      _noteHealFailed();
      return false;
    }
    notifyListeners();
    try {
      final ok = await action(edifier);
      if (ok) {
        _noteHealOk();
      } else {
        _noteHealFailed();
      }
      return ok;
    } catch (_) {
      _noteHealFailed();
      return false;
    }
  }

  Future<bool> setNoise(NoiseMode mode) async {
    final ok = await _serialized(() => _runOrHeal((engine) => engine.setNoise(mode)));
    lastError = ok ? null : l10n.t('common.failed');
    notifyListeners();
    return ok;
  }

  Future<bool> setAmbientLevel(int level) async {
    final ok = await _serialized(() => _runOrHeal((engine) => engine.setAmbientLevel(level)));
    lastError = ok ? null : l10n.t('common.failed');
    notifyListeners();
    return ok;
  }

  Future<bool> setScene(int value) async {
    final ok = await _serialized(() => _runOrHeal((engine) => engine.setScene(value)));
    lastError = ok ? null : l10n.t('common.failed');
    notifyListeners();
    return ok;
  }

  Future<bool> setLdac(int value) async {
    final ok = await _serialized(() => _runOrHeal((engine) => engine.setLdac(value)));
    lastError = ok ? null : l10n.t('common.failed');
    notifyListeners();
    return ok;
  }

  Future<bool> setSoundEffect(int value) async {
    final ok = await _serialized(() => _runOrHeal((engine) => engine.setSoundEffect(value)));
    lastError = ok ? null : l10n.t('common.failed');
    notifyListeners();
    return ok;
  }

  Future<bool> rename(String name) async {
    final ok = await _serialized(() async {
      final edifier = engine;
      if (edifier == null) return false;
      return await edifier.rename(name);
    });
    notifyListeners();
    return ok;
  }

  Future<void> powerOff() async {
    await _serialized(() async {
      await engine?.powerOff();
      return true;
    });
    await disconnect();
  }

  Future<void> sendRaw(int command, List<int> payload) async {
    await engine?.sendRaw(command, payload);
    notifyListeners();
  }

  Future<void> disconnect() async {
    _connectEpoch++;
    _connectingAuto = false;
    final id = deviceId;
    _intentionalDisconnect = true;
    try {
      await _teardown(keepDevice: true);
      if (id != null) await ble.disconnect(id);
    } finally {
      _intentionalDisconnect = false;
    }
    notifyListeners();
  }

  Future<void>? _shutdownFuture;

  Future<void> shutdown() {
    return _shutdownFuture ??= _shutdown();
  }

  Future<void> _shutdown() async {
    _shuttingDown = true;
    _connectEpoch++;
    _connectingAuto = false;
    _scanTimer?.cancel();
    _scanTimer = null;
    _batteryTimer?.cancel();
    _batteryTimer = null;
    try {
      await ble.stopScan().timeout(const Duration(seconds: 2));
    } catch (_) {}
    final id = deviceId;
    if (id != null) {
      try {
        await ble.disconnect(id).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    _intentionalDisconnect = true;
    try {
      await _teardown(keepDevice: true).timeout(const Duration(seconds: 2));
    } catch (_) {
    } finally {
      _intentionalDisconnect = false;
    }
  }

  void _startBatteryTimer() {
    _batteryTimer?.cancel();
    _batteryTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      if (connected && !_disposed) unawaited(refreshBattery());
    });
  }

  Future<void> _teardown({required bool keepDevice}) async {
    _batteryTimer?.cancel();
    _batteryTimer = null;
    await _frameSub?.cancel();
    _frameSub = null;
    await link?.unsubscribe();
    await engine?.dispose();
    engine = null;
    link = null;
    _negotiation = null;
    phase = SessionPhase.idle;
    if (!keepDevice) {
      deviceId = null;
      deviceName = null;
      peripheralName = null;
    }
  }

  void clearNotice() {
    notice = null;
    lastError = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _connectEpoch++;
    _batteryTimer?.cancel();
    _scanTimer?.cancel();
    _scanSub?.cancel();
    _disconnectSub?.cancel();
    _frameSub?.cancel();
    UniversalBle.onValueChange = null;
    ble.dispose();
    _notifications.close();
    engine?.dispose();
    super.dispose();
  }
}
