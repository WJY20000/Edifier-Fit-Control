import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';

import '../config.dart';
import '../protocol/engine.dart';

/// 扫描到（或从系统里取到）的一台设备。
class DiscoveredDevice {
  final String id;
  final String? name;

  /// 信号强度；0 表示这台设备不是扫描来的，没有 RSSI。
  final int rssi;
  final List<String> services;

  /// 是否像漫步者（名字或厂商服务）。
  final bool looksLikeEdifier;

  /// 来自「系统已连接设备」而不是扫描广播。
  final bool fromSystem;

  /// 确认为「我这只耳机」：广播里的厂商数据带着它的经典 MAC
  /// （`E0 07` + `6c1629e7b514`），或地址就是已确认的 BLE 地址。
  final bool mine;

  const DiscoveredDevice({
    required this.id,
    required this.name,
    required this.rssi,
    required this.services,
    required this.looksLikeEdifier,
    this.fromSystem = false,
    this.mine = false,
  });

  bool get hasRssi => rssi != 0;
}

/// 一次连接里用到的 GATT 通道。
///
/// 写和通知**不一定是同一个服务**：Windows / Android 对同一个特征值的
/// 归属报告可能不同，硬把两者塞进一个服务里会导致命令写进 A、却在 B 上等回包。
/// 所以这里各记各的服务 UUID。
class EdifierGatt {
  /// 写特征所属的服务。
  final String service;

  /// 通知特征所属的服务（通常与 [service] 相同）。
  final String notifyService;

  final String write;
  final String notify;

  /// 写特征是否支持「带响应」写。只支持 writeWithoutResponse 的固件
  /// 用带响应的方式写会直接失败，所以要记下来。
  final bool writeWithResponse;

  EdifierGatt({
    required this.service,
    required this.write,
    required this.notify,
    String? notifyService,
    this.writeWithResponse = true,
  }) : notifyService = notifyService ?? service;

  @override
  String toString() => 'write=$service/$write notify=$notifyService/$notify '
      'writeWithResponse=$writeWithResponse';
}

/// universal_ble 的薄封装：扫描、连接、找通道。
class BleController {
  final Map<String, DiscoveredDevice> _devices = <String, DiscoveredDevice>{};
  final StreamController<List<DiscoveredDevice>> _scanOut =
      StreamController<List<DiscoveredDevice>>.broadcast();
  final StreamController<BleConnectionChange> _disconnects =
      StreamController<BleConnectionChange>.broadcast();

  bool _scanning = false;
  bool showAll = false;
  Timer? _scanEmitTimer;
  bool _scanEmitPending = false;

  /// 最近一次连接时发现到的全部服务与特征，排障用。
  List<String> lastGattDump = const <String>[];

  Stream<List<DiscoveredDevice>> get scanResults => _scanOut.stream;

  /// 主动断开 / 链路丢失事件。
  Stream<BleConnectionChange> get disconnects => _disconnects.stream;

  List<DiscoveredDevice> get devices {
    final list = _devices.values.toList();
    list.sort((a, b) {
      if (a.looksLikeEdifier != b.looksLikeEdifier) return a.looksLikeEdifier ? -1 : 1;
      return b.rssi.compareTo(a.rssi);
    });
    return list;
  }

  /// 服务 UUID 形如 4809xxxx-1a48-11e9-ab14-d663bd873d93。
  static bool isEdifierService(String uuid) {
    final lower = uuid.toLowerCase();
    return lower.startsWith('4809') && lower.endsWith('-1a48-11e9-ab14-d663bd873d93');
  }

  static bool looksLikeEdifierName(String? name) {
    if (name == null || name.isEmpty) return false;
    final lower = name.toLowerCase();
    return lower.contains('edifier') ||
        lower.contains('漫步者') ||
        lower.contains('fit900') ||
        lower.contains('fitbuds') ||
        lower.contains('w820nb') ||
        lower.contains('w830nb');
  }

  /// 这台 BLE 设备是不是「我那只耳机」。
  ///
  /// 判定顺序（从硬到软）：
  /// 1. 地址就是抓包里确认的 BLE 地址；
  /// 2. 厂商数据（company 0x07E0）里带着这只耳机的经典 MAC —— 这是硬件写的，
  ///    换一台手机/换一台电脑都一样，最可靠；
  /// 3. 名字里有 fit900。
  static bool isMyHeadset(BleDevice device) {
    final id = normalizeAddress(device.deviceId);
    if (id == kMyHeadsetBleMac) return true;
    for (final data in device.manufacturerDataList) {
      if (_hasMacBytes(data.payload, kMyHeadsetClassicMac)) return true;
    }
    final name = (device.name ?? device.rawName ?? '').toLowerCase();
    return name.contains('fit900') || name.contains('fit 900');
  }

  /// 在厂商数据里找 6 字节 MAC（不要求从第 0 字节开始）。
  static bool _hasMacBytes(List<int> payload, String mac) {
    final want = <int>[
      for (final part in mac.split(':')) int.parse(part, radix: 16),
    ];
    if (payload.length < want.length) return false;
    for (var i = 0; i + want.length <= payload.length; i++) {
      var ok = true;
      for (var j = 0; j < want.length; j++) {
        if (payload[i + j] != want[j]) {
          ok = false;
          break;
        }
      }
      if (ok) return true;
    }
    return false;
  }

  /// 扫描里出现「我那只耳机」时，返回它的 BLE 地址（用来自动固定）。
  static String? myHeadsetId(List<BleDevice> devices) {
    for (final device in devices) {
      if (isMyHeadset(device)) return device.deviceId;
    }
    return null;
  }

  void _emitDevicesThrottled({bool immediate = false}) {
    if (_scanOut.isClosed) return;
    if (immediate) {
      _scanEmitTimer?.cancel();
      _scanEmitTimer = null;
      _scanEmitPending = false;
      _scanOut.add(devices);
      return;
    }
    if (_scanEmitTimer == null) {
      // 首次发现立刻推送，随后 150ms 合并批量广播，避免高密度 BLE 环境下每秒几十次 UI 重建。
      _scanOut.add(devices);
      _scanEmitTimer = Timer(const Duration(milliseconds: 150), () {
        _scanEmitTimer = null;
        if (_scanEmitPending && !_scanOut.isClosed) {
          _scanEmitPending = false;
          _scanOut.add(devices);
        }
      });
    } else {
      _scanEmitPending = true;
    }
  }

  void _installListeners() {
    UniversalBle.onScanResult = (device) {
      final services = device.services;
      final like = looksLikeEdifierName(device.name) ||
          services.any(isEdifierService) ||
          services.any((s) => s.toLowerCase() == '00003800-0000-1000-8000-00805f9b34fb');
      final isMine = isMyHeadset(device);
      final isNew = !_devices.containsKey(device.deviceId);
      _devices[device.deviceId] = DiscoveredDevice(
        id: device.deviceId,
        name: device.name,
        rssi: device.rssi ?? -127,
        services: services,
        looksLikeEdifier: like,
        mine: isMine,
      );
      _emitDevicesThrottled(immediate: isMine && isNew);
    };
    UniversalBle.onConnectionChange = (change) {
      if (!change.isConnected && !_disconnects.isClosed) {
        _disconnects.add(change);
      }
    };
  }

  /// 提前安装全局回调（自动重连时也要能收到断线事件）。
  void installListeners() => _installListeners();

  /// 蓝牙是否可用。
  Future<AvailabilityState> availability() async {
    try {
      return await UniversalBle.getBluetoothAvailabilityState();
    } catch (_) {
      return AvailabilityState.unknown;
    }
  }

  /// 静默检查当前是否具备自动重连条件（不弹窗索要权限，避免冷启动阻塞或 Android 12+ 异常）。
  Future<bool> canAutoReconnect() async {
    try {
      final permitted = await UniversalBle.hasPermissions();
      if (!permitted) return false;
    } catch (_) {
      // 部分桌面后端可能不支持 hasPermissions 查询：放行交给可用性检查。
    }
    final state = await availability();
    if (state == AvailabilityState.poweredOff ||
        state == AvailabilityState.unauthorized ||
        state == AvailabilityState.unsupported) {
      return false;
    }
    return true;
  }

  /// 申请权限（Android 12+ 必需），并检查蓝牙状态。
  Future<String?> prepare() async {
    _installListeners();
    try {
      if (!await UniversalBle.hasPermissions()) {
        await UniversalBle.requestPermissions();
      }
    } catch (error) {
      return 'permission denied: $error';
    }
    final state = await availability();
    if (state == AvailabilityState.poweredOff) return 'bluetooth is off';
    if (state == AvailabilityState.unauthorized) return 'bluetooth unauthorized';
    if (state == AvailabilityState.unsupported) return 'bluetooth unsupported';
    return null;
  }

  Future<void> startScan({bool all = true}) async {
    if (_scanning) {
      await stopScan();
    }
    showAll = all;
    _devices.clear();
    _installListeners();
    _scanning = true;
    try {
      await UniversalBle.startScan(skipDuplicates: false);
    } catch (_) {
      _scanning = false;
      rethrow;
    }
    _emitDevicesThrottled(immediate: true);
  }

  Future<void> stopScan() async {
    if (!_scanning) return;
    _scanning = false;
    _scanEmitTimer?.cancel();
    _scanEmitTimer = null;
    if (_scanEmitPending && !_scanOut.isClosed) {
      _scanEmitPending = false;
      _scanOut.add(devices);
    }
    try {
      await UniversalBle.stopScan();
    } catch (_) {}
  }

  bool get isScanning => _scanning;

  /// 短扫一次再停：Windows 的 `FromBluetoothAddressAsync` 只认它「见过」的地址，
  /// 扫一下等于告诉系统「这台正在广播」，之后再按地址连成功率会高很多。
  Future<void> warmUp({Duration duration = const Duration(seconds: 3)}) async {
    try {
      await startScan();
      await Future<void>.delayed(duration);
    } catch (_) {
      // 扫不起来不影响后面的直连尝试。
    } finally {
      await stopScan();
    }
  }

  /// 系统当前已连接的蓝牙设备（Windows: WinRT 的 Connected 设备集合）。
  ///
  /// 扫描靠的是广播，耳机被系统占用后往往不再广播，这时只能走这条路：
  /// 它直接列出「系统已经握着」的设备，不依赖天线听不听得见。
  Future<List<DiscoveredDevice>> systemDevices() async {
    final list = await UniversalBle.getSystemDevices();
    return [
      for (final device in list)
        DiscoveredDevice(
          id: device.deviceId,
          name: device.name,
          rssi: 0,
          services: device.services,
          looksLikeEdifier: looksLikeEdifierName(device.name) ||
              device.services.any(isEdifierService),
          fromSystem: true,
          mine: normalizeAddress(device.deviceId) == kMyHeadsetBleMac,
        ),
    ];
  }

  /// 两个设备 ID 是否指向同一台设备。
  ///
  /// 必须用这个函数代替 `==`：Android 回调里给的是
  /// `BluetoothDevice.address`，即**大写**形式（`6C:16:29:E7:B5:41`），
  /// 而内置常量、偏好里存的是小写；Windows 侧又恰好是小写。
  /// 直接比较字符串会把耳机的回包全部丢掉，界面上看起来就是
  /// 「电池、降噪、音效……什么都没读出来」。
  static bool sameAddress(String? a, String? b) {
    if (a == null || b == null) return false;
    final na = normalizeAddress(a) ?? a.trim().toLowerCase();
    final nb = normalizeAddress(b) ?? b.trim().toLowerCase();
    return na == nb;
  }

  /// 两个 UUID 是否相同（忽略大小写、花括号与空白）。
  ///
  /// 各平台对同一个特征值的写法不完全一致：Android 是
  /// `48090001-1a48-11e9-ab14-d663bd873d93`，Windows 侧可能带花括号。
  static bool sameUuid(String? a, String? b) {
    if (a == null || b == null) return false;
    String norm(String value) =>
        value.trim().toLowerCase().replaceAll(RegExp(r'[{}\s]'), '');
    return norm(a) == norm(b);
  }

  /// 把用户输入的地址归一成平台使用的形式（小写、冒号分隔）。
  ///
  /// 支持 `AA:BB:CC:DD:EE:FF`、`AA-BB-...`、`aabbccddeeff`、
  /// 以及 iOS/macOS 那种 UUID（原样返回）。解析不出来返回 null。
  static String? normalizeAddress(String? input) {
    if (input == null) return null;
    final raw = input.trim();
    if (raw.isEmpty) return null;
    // 平台 UUID：8-4-4-4-12，原样（小写）返回。
    if (RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
        .hasMatch(raw)) {
      return raw.toLowerCase();
    }
    final hex = raw.replaceAll(RegExp(r'[^0-9a-fA-F]'), '').toLowerCase();
    if (hex.length != 12) return null;
    final parts = <String>[
      for (var i = 0; i < 12; i += 2) hex.substring(i, i + 2),
    ];
    return parts.join(':');
  }

  /// 连接并发现 Edifier 通道（按可信度返回全部候选）。
  ///
  /// Windows 上这只耳机还暴露了一个**受保护的服务**
  /// （`48097303-1a48-11e9-ab14-d663bd873d93`）。插件的连接流程会逐个服务取特征，
  /// 只要有一个服务回 `AccessDenied`，它就会**整个连接失败**。
  /// 这种 AccessDenied 通常是「链路没加密」造成的，所以先配对（bonding）
  /// 再重连一次；配不上也只是原样报错。
  Future<List<EdifierGatt>> connectCandidates(
    String deviceId, {
    Duration timeout = const Duration(seconds: 12),
    int maxAttempts = 3,
  }) async {
    await stopScan();
    Object? lastError;
    var paired = false;
    final totalAttempts = maxAttempts < 1 ? 1 : maxAttempts;

    for (var attempt = 1; attempt <= totalAttempts; attempt++) {
      try {
        // 开连之前先看一眼系统里的状态：上一个进程如果不是干净退出的，
        // Windows 会留一个半开的连接，新的 connect 会一直卡到超时
        // （真机上的 `TimeoutException after 0:00:20: Future not completed`）。
        if (attempt == 1) {
          final state = await _connectionState(deviceId);
          if (state == BleConnectionState.connected ||
              state == BleConnectionState.connecting) {
            if (kDebugMode) debugPrint('[ble] 残留连接（$state），先断开');
            try {
              await UniversalBle.disconnect(deviceId);
            } catch (_) {}
            await Future<void>.delayed(const Duration(milliseconds: 450));
          }
        } else {
          // 失败后把可能留下的半开连接收干净，等一会儿再重来。
          try {
            await UniversalBle.disconnect(deviceId);
          } catch (_) {}
          await Future<void>.delayed(Duration(milliseconds: 500 * attempt));
        }
        return await _connectOnce(deviceId, timeout);
      } catch (error) {
        lastError = error;
        if (kDebugMode) debugPrint('[ble] 连接失败（第 $attempt 次）：$error');
        if (needsPairing(error) && !paired) {
          paired = true;
          await pair(deviceId);
          // 系统配对完成后链路要几百毫秒才稳定，太急会又拿到 AccessDenied。
          await Future<void>.delayed(const Duration(milliseconds: 700));
          if (attempt == totalAttempts) {
            // 配对成功后至少再给一次重试机会。
            return await _connectOnce(deviceId, timeout);
          }
          continue;
        }
        if (!_isRetriable(error) || attempt == totalAttempts) rethrow;
      }
    }
    throw lastError ?? StateError('connect failed');
  }

  /// 读一次系统里的连接状态；拿不到就当作未知（返回 null）。
  Future<BleConnectionState?> _connectionState(String deviceId) async {
    try {
      return await UniversalBle.getConnectionState(
        deviceId,
        timeout: const Duration(seconds: 3),
      );
    } catch (_) {
      return null;
    }
  }

  /// 这类错误重试一次往往就好了（Windows 的 GATT 偶发卡住 / 超时）。
  static bool _isRetriable(Object error) {
    final text = '$error'.toLowerCase();
    return text.contains('timeout') ||
        text.contains('timed out') ||
        text.contains('future not completed') ||
        text.contains('unreachable') ||
        text.contains('failed to connect') ||
        text.contains('connection failed');
  }

  /// 只要最可信的那个通道（旧接口，保留给调用方）。
  Future<EdifierGatt> connect(
    String deviceId, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final candidates = await connectCandidates(deviceId, timeout: timeout);
    return candidates.first;
  }

  /// 单次连接 + 服务发现。
  Future<List<EdifierGatt>> _connectOnce(String deviceId, Duration timeout) async {
    await UniversalBle.connect(deviceId, timeout: timeout);
    if (kDebugMode) debugPrint('[ble] connected $deviceId');
    final services = await UniversalBle.discoverServices(deviceId);
    lastGattDump = describeServices(services);
    final candidates = gattCandidates(services);
    if (candidates.isEmpty) {
      await UniversalBle.disconnect(deviceId);
      throw StateError('no writable + notifiable characteristic on this device');
    }
    if (kDebugMode) {
      for (final candidate in candidates) {
        debugPrint('[ble] 候选通道：$candidate');
      }
    }
    return candidates;
  }

  /// 这个错误是不是「服务需要加密链路」。
  static bool needsPairing(Object error) {
    final text = '$error'.toLowerCase();
    return text.contains('accessdenied') ||
        text.contains('access denied') ||
        text.contains('failed to get characteristics');
  }

  /// 让系统给这台设备做一次配对（BLE bonding）。
  ///
  /// Windows 11 走 `DeviceInformation.Pairing.PairAsync`（通常不弹窗）；
  /// 其它平台不一定支持，失败就当没配对，不影响后续重连的报错。
  Future<bool> pair(String deviceId) async {
    try {
      await UniversalBle.pair(deviceId);
      if (kDebugMode) debugPrint('[ble] paired $deviceId');
      return true;
    } catch (error) {
      if (kDebugMode) debugPrint('[ble] pair failed: $error');
      return false;
    }
  }

  /// 从服务表里挑出「写 + 通知」的配对，按可信度从高到低排序。
  ///
  /// 这里必须按**特征值**配对，而不是「每个服务各取第一个可写和第一个可通知」：
  ///
  /// - Windows 的插件用 `unordered_map` 保存特征，遍历顺序是哈希序，不是声明序；
  ///   旧代码取「第一个可通知的」，结果拿到了 `0000ff18-…`（标准服务里的通知口），
  ///   而真正的通知口是 `48090001`。订阅错了口，耳机永远不会有回包。
  /// - 写口和通知口还可能分属不同服务，所以 [EdifierGatt] 允许两个服务不同。
  ///
  /// 真机（Fit900NB Turbo，固件 1.0.3）确认：写 `48090002`、通知 `48090001`，
  /// 两者都在 `48097303-1a48-11e9-ab14-d663bd873d93` 这个厂商服务里。
  static List<EdifierGatt> gattCandidates(List<BleService> services) {
    final writables = <_CharRef>[];
    final notifiables = <_CharRef>[];
    for (var index = 0; index < services.length; index++) {
      final service = services[index];
      final serviceUuid = service.uuid.toLowerCase();
      for (final ch in service.characteristics) {
        final props = ch.properties;
        final uuid = ch.uuid.toLowerCase();
        if (props.contains(CharacteristicProperty.write) ||
            props.contains(CharacteristicProperty.writeWithoutResponse)) {
          writables.add(
            _CharRef(
              service: serviceUuid,
              uuid: uuid,
              order: index,
              withResponse: props.contains(CharacteristicProperty.write),
            ),
          );
        }
        if (props.contains(CharacteristicProperty.notify) ||
            props.contains(CharacteristicProperty.indicate)) {
          notifiables.add(
            _CharRef(service: serviceUuid, uuid: uuid, order: index, withResponse: false),
          );
        }
      }
    }
    final pairs = <_GattCandidate>[];
    for (final w in writables) {
      for (final n in notifiables) {
        // 同服务的组合优先；跨服务也允许（有些固件就是这么分的）。
        final sameService = w.service == n.service;
        final score = _pairScore(w, n) + (sameService ? 5 : 0);
        pairs.add(
          _GattCandidate(
            score,
            w.order * 1000 + n.order,
            EdifierGatt(
              service: w.service,
              notifyService: n.service,
              write: w.uuid,
              notify: n.uuid,
              writeWithResponse: w.withResponse,
            ),
          ),
        );
      }
    }
    if (pairs.isEmpty) return const <EdifierGatt>[];
    pairs.sort((a, b) {
      if (a.score != b.score) return b.score.compareTo(a.score);
      return a.order.compareTo(b.order);
    });
    // 同一对写/通知只保留一次（不同服务下可能出现完全相同的 UUID 组合）。
    final seen = <String>{};
    final result = <EdifierGatt>[];
    for (final item in pairs) {
      final key = '${item.gatt.service}|${item.gatt.write}|'
          '${item.gatt.notifyService}|${item.gatt.notify}';
      if (!seen.add(key)) continue;
      result.add(item.gatt);
      if (result.length >= 8) break;
    }
    return result;
  }

  /// 给一个「写 + 通知」配对打分：越大越像真正的控制口。
  static int _pairScore(_CharRef write, _CharRef notify) {
    var score = 0;
    // 抓包确认的两个特征值，权重最高。
    if (write.uuid.startsWith('48090002')) {
      score += 100;
    } else if (write.uuid.startsWith('4809')) {
      score += 60;
    }
    if (notify.uuid.startsWith('48090001')) {
      score += 120;
    } else if (notify.uuid.startsWith('4809')) {
      score += 60;
    }
    // 标准 GATT 特征（0000xxxx-0000-1000-8000-00805f9b34fb）通常不是厂商控制口。
    if (_isStandardUuid(write.uuid) && !write.uuid.startsWith('4809')) score -= 40;
    if (_isStandardUuid(notify.uuid)) score -= 40;
    return score;
  }

  static bool _isStandardUuid(String uuid) =>
      uuid.startsWith('0000') && uuid.endsWith('-0000-1000-8000-00805f9b34fb');

  /// 把发现到的服务/特征整理成几行日志，方便排障时直接贴出来。
  static List<String> describeServices(List<BleService> services) {
    final lines = <String>[];
    for (final service in services) {
      final props = <String>[];
      for (final ch in service.characteristics) {
        props.add('${ch.uuid}[${ch.properties.map((p) => p.name).join(',')}]');
      }
      lines.add(
        'GATT 服务 ${service.uuid}：'
        '${props.isEmpty ? '（无特征，可能被系统拒绝）' : props.join(' ')}',
      );
    }
    return lines;
  }

  /// 只要最可信的一个通道。
  static EdifierGatt? pickGatt(List<BleService> services) {
    final candidates = gattCandidates(services);
    return candidates.isEmpty ? null : candidates.first;
  }

  /// 断开。
  Future<void> disconnect(String deviceId) async {
    try {
      await UniversalBle.disconnect(deviceId);
    } catch (_) {}
  }

  /// 清理全局回调并关闭事件流。
  void dispose() {
    _scanEmitTimer?.cancel();
    _scanEmitTimer = null;
    UniversalBle.onScanResult = null;
    UniversalBle.onConnectionChange = null;
    if (!_scanOut.isClosed) _scanOut.close();
    if (!_disconnects.isClosed) _disconnects.close();
  }
}

/// 把 universal_ble 的通知流包成协议引擎要的 [EdifierLink]。
class UniversalBleLink implements EdifierLink {
  UniversalBleLink({
    required this.deviceId,
    required this.gatt,
    required this.notifications,
    this.mtu = 23,
  });

  final String deviceId;
  final EdifierGatt gatt;
  final Stream<List<int>> notifications;

  /// 协商后的 MTU（含 3 字节头）——BLE 链路层的 MTU，与型号无关。
  int mtu;

  @override
  Stream<List<int>> get incoming => notifications;

  @override
  int get chunkSize => mtu > 23 ? mtu - 3 : 20;

  @override
  Future<void> write(List<int> data) async {
    final bytes = Uint8List.fromList(data);
    try {
      await UniversalBle.write(
        deviceId,
        gatt.service,
        gatt.write,
        bytes,
        withoutResponse: !gatt.writeWithResponse,
      );
    } catch (error) {
      // 个别固件把 write / writeWithoutResponse 标反了。换一种方式再试一次，
      // 否则整条命令链都是「写失败」，界面看起来就是耳机不回话。
      if (kDebugMode) {
        debugPrint('[ble] write failed ($error), retry with the other mode');
      }
      await UniversalBle.write(
        deviceId,
        gatt.service,
        gatt.write,
        bytes,
        withoutResponse: gatt.writeWithResponse,
      );
    }
  }

  /// 请求更大的 MTU；Android 有效，Windows 会忽略或抛 notSupported。
  Future<void> requestMtu(int value) async {
    try {
      final granted = await UniversalBle.requestMtu(deviceId, value);
      if (granted > 0) mtu = granted;
    } catch (_) {
      // 保持默认 23
    }
  }

  Future<void> subscribe() async {
    await UniversalBle.subscribeNotifications(
      deviceId,
      gatt.notifyService,
      gatt.notify,
    );
    // CCCD 写完到耳机真正开始推送需要短暂窗口；150ms 足以稳定并缩短首连耗时。
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }

  Future<void> unsubscribe() async {
    try {
      await UniversalBle.unsubscribe(deviceId, gatt.notifyService, gatt.notify);
    } catch (_) {}
  }
}

/// 一个可写 / 可通知的特征，记住它属于哪个服务。
class _CharRef {
  _CharRef({
    required this.service,
    required this.uuid,
    required this.order,
    required this.withResponse,
  });

  final String service;
  final String uuid;
  final int order;
  final bool withResponse;
}

/// [BleController.gattCandidates] 排序用的中间结果。
class _GattCandidate {
  _GattCandidate(this.score, this.order, this.gatt);

  /// 可信度：越大越可能是真正的控制口。
  final int score;

  /// 在原始服务表里的下标，用来保证同分时顺序稳定。
  final int order;

  final EdifierGatt gatt;
}
