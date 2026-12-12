import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'ble_constants.dart';
import 'ble_models.dart';
import 'ble_packet_parser.dart';

/// Abstract BLE Hardware Service Contract
abstract class BleService {
  Stream<BleConnectionStatus> get connectionStateStream;
  BleConnectionStatus get connectionStatus;
  Stream<List<BleScanResult>> get scanResultsStream;
  List<BleScanResult> get scanResults;
  Stream<String?> get errorStream;
  String? get lastError;
  int? get negotiatedMtu;
  int get reconnectAttempts;

  Future<void> startScan({Duration? timeout});
  Future<void> stopScan();

  Future<bool> connect(String deviceId, {String? deviceName});
  Future<void> disconnect();

  String? get connectedDeviceId;
  String? get connectedDeviceName;

  // Characteristic streams
  Stream<List<int>> characteristicStream(String serviceUuid, String charUuid);

  // Parsed Vitals Streams (Skin Temperature permanently removed)
  Stream<BleHeartbeat> get heartbeatStream;
  Stream<BleBattery> get batteryStream;
  Stream<BleHeartRate> get heartRateStream;
  Stream<BleEcgBatch> get ecgStream;
  Stream<BleSpo2> get spo2Stream;
  Stream<BlePpgBatch> get ppgStream;
  Stream<BleMotion> get motionStream;
  Stream<BleTelemetryPacket> get unifiedTelemetryStream;

  void dispose();
}

abstract class BleGattCharHandle {
  String get serviceUuid;
  String get charUuid;
  bool get canNotifyOrIndicate;
  bool get canRead;
  Future<void> setNotifyValue(bool enabled);
  Stream<List<int>> get onValueReceived;
  Future<List<int>> read();
}

abstract class BleGattDeviceHandle {
  String get id;
  String get name;
  int? get mtuNow;
  Stream<BluetoothConnectionState> get connectionState;
  Future<void> connect({required Duration timeout});
  Future<int> requestMtu(int desiredMtu);
  Future<List<BleGattCharHandle>> discoverCharacteristics();
  Future<void> disconnect();
}

typedef BleDeviceFactory = BleGattDeviceHandle Function(String deviceId);

class _FbpCharHandle implements BleGattCharHandle {
  final BluetoothCharacteristic _char;
  @override
  final String serviceUuid;
  @override
  final String charUuid;

  _FbpCharHandle(this._char, this.serviceUuid, this.charUuid);

  @override
  bool get canNotifyOrIndicate => _char.properties.notify || _char.properties.indicate;

  @override
  bool get canRead => _char.properties.read;

  @override
  Future<void> setNotifyValue(bool enabled) => _char.setNotifyValue(enabled);

  @override
  Stream<List<int>> get onValueReceived => _char.onValueReceived;

  @override
  Future<List<int>> read() => _char.read();
}

class _FbpDeviceHandle implements BleGattDeviceHandle {
  final BluetoothDevice _device;

  _FbpDeviceHandle(this._device);

  @override
  String get id => _device.remoteId.str;

  @override
  String get name => _device.platformName;

  @override
  int? get mtuNow => _device.mtuNow;

  @override
  Stream<BluetoothConnectionState> get connectionState => _device.connectionState;

  @override
  Future<void> connect({required Duration timeout}) => _device.connect(
        license: License.nonprofit,
        timeout: timeout,
        autoConnect: false,
      );

  @override
  Future<int> requestMtu(int desiredMtu) async {
    if (!kIsWeb && Platform.isAndroid) {
      return _device.requestMtu(desiredMtu);
    }
    return _device.mtuNow;
  }

  @override
  Future<List<BleGattCharHandle>> discoverCharacteristics() async {
    final services = await _device.discoverServices();
    final out = <BleGattCharHandle>[];
    for (final s in services) {
      final sUuid = s.uuid.str128.toLowerCase();
      for (final c in s.characteristics) {
        out.add(_FbpCharHandle(c, sUuid, c.uuid.str128.toLowerCase()));
      }
    }
    return out;
  }

  @override
  Future<void> disconnect() => _device.disconnect();
}

/// Physical BLE Service using flutter_blue_plus to communicate with ESP32-C3
class FlutterBluePlusBleService implements BleService {
  final BleDeviceFactory _deviceFactory;
  final Future<bool> Function()? _ensureReadyOverride;
  final Duration _reconnectInitialDelay;
  final Duration _reconnectMaxDelay;

  final _connectionStateController = StreamController<BleConnectionStatus>.broadcast();
  final _scanResultsController = StreamController<List<BleScanResult>>.broadcast();
  final _errorController = StreamController<String?>.broadcast();

  final Map<String, StreamController<List<int>>> _charControllers = {};

  final _heartbeatController = StreamController<BleHeartbeat>.broadcast();
  final _batteryController = StreamController<BleBattery>.broadcast();
  final _heartRateController = StreamController<BleHeartRate>.broadcast();
  final _ecgController = StreamController<BleEcgBatch>.broadcast();
  final _spo2Controller = StreamController<BleSpo2>.broadcast();
  final _ppgController = StreamController<BlePpgBatch>.broadcast();
  final _motionController = StreamController<BleMotion>.broadcast();
  final _unifiedController = StreamController<BleTelemetryPacket>.broadcast();

  BleConnectionStatus _currentStatus = BleConnectionStatus.disconnected;
  final List<BleScanResult> _scanResults = [];
  final List<int> _rrBufferMs = [];
  BleGattDeviceHandle? _connectedDevice;
  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<BluetoothConnectionState>? _deviceConnSub;
  final List<StreamSubscription<List<int>>> _charSubscriptions = [];
  String? _lastError;
  int? _negotiatedMtu;
  String? _targetDeviceId;
  String? _targetDeviceName;
  bool _manualDisconnect = false;
  bool _isReconnecting = false;
  bool _disposed = false;
  bool _connectionEstablishedInEpoch = false;
  int _connectEpoch = 0;
  Future<void> _connectQueue = Future<void>.value();
  int _reconnectAttempts = 0;
  final List<BleGattCharHandle> _activeNotifyChars = [];

  static const _permissionChannel = MethodChannel('com.example.mobile_flutter/ble_permissions');

  FlutterBluePlusBleService({
    BleDeviceFactory? deviceFactory,
    this._ensureReadyOverride,
    this._reconnectInitialDelay = BleConstants.reconnectInitialDelay,
    this._reconnectMaxDelay = BleConstants.reconnectMaxDelay,
  }) : _deviceFactory = deviceFactory ?? ((id) => _FbpDeviceHandle(BluetoothDevice.fromId(id))) {
    _connectionStateController.add(_currentStatus);
  }

  @visibleForTesting
  int get connectEpoch => _connectEpoch;

  @visibleForTesting
  int get activeSubscriptionCount => _charSubscriptions.length;

  @override
  Stream<BleConnectionStatus> get connectionStateStream => _connectionStateController.stream;

  @override
  BleConnectionStatus get connectionStatus => _currentStatus;

  @override
  Stream<List<BleScanResult>> get scanResultsStream => _scanResultsController.stream;

  @override
  List<BleScanResult> get scanResults => List.unmodifiable(_scanResults);

  @override
  Stream<String?> get errorStream => _errorController.stream;

  @override
  String? get lastError => _lastError;

  @override
  int? get negotiatedMtu => _negotiatedMtu;

  @override
  int get reconnectAttempts => _reconnectAttempts;

  @override
  String? get connectedDeviceId => _connectedDevice?.id ?? _targetDeviceId;

  @override
  String? get connectedDeviceName =>
      (_connectedDevice?.name.isNotEmpty ?? false)
          ? _connectedDevice!.name
          : _targetDeviceName;

  void _setStatus(BleConnectionStatus status) {
    _currentStatus = status;
    if (!_connectionStateController.isClosed) {
      _connectionStateController.add(status);
    }
  }

  void _setError(String? message) {
    _lastError = message;
    if (!_errorController.isClosed) {
      _errorController.add(message);
    }
  }

  Future<bool> _ensureAndroidPermissions() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final res = await _permissionChannel.invokeMapMethod<String, dynamic>('ensurePermissions');
      if (res == null) return true;
      final granted = res['granted'] == true;
      if (!granted) {
        final permDenied = res['permanentlyDenied'] == true;
        _setError(
          permDenied
              ? 'Bluetooth permissions permanently denied. Enable Nearby Devices / Bluetooth in Android App Settings.'
              : 'Bluetooth / Nearby Devices permissions are required to scan and connect to CardioCore-C3.',
        );
        _setStatus(BleConnectionStatus.error);
        return false;
      }
      return true;
    } on MissingPluginException {
      // Headless unit test environment without Android Activity channel
      return true;
    } catch (e) {
      debugPrint('BleService: permission check warning: $e');
      return true;
    }
  }

  Future<bool> _ensureBluetoothReady() async {
    if (_ensureReadyOverride != null) {
      return await _ensureReadyOverride();
    }
    try {
      final permsOk = await _ensureAndroidPermissions();
      if (!permsOk) return false;

      final supported = await FlutterBluePlus.isSupported;
      if (!supported) {
        _setError('Bluetooth Low Energy is not supported on this device.');
        _setStatus(BleConnectionStatus.error);
        return false;
      }

      var adapterState = await FlutterBluePlus.adapterState.first;
      if (adapterState != BluetoothAdapterState.on) {
        if (!kIsWeb && Platform.isAndroid) {
          try {
            await FlutterBluePlus.turnOn();
            adapterState = await FlutterBluePlus.adapterState
                .firstWhere((s) => s == BluetoothAdapterState.on || s == BluetoothAdapterState.unauthorized)
                .timeout(const Duration(seconds: 4), onTimeout: () => adapterState);
          } catch (_) {
            // User declined or permission missing; handled below
          }
        }
      }

      if (adapterState == BluetoothAdapterState.unauthorized) {
        _setError('Bluetooth permissions denied. Please grant Nearby Devices / Bluetooth permissions.');
        _setStatus(BleConnectionStatus.error);
        return false;
      }

      if (adapterState != BluetoothAdapterState.on) {
        _setError('Bluetooth adapter is turned off. Please enable Bluetooth to scan.');
        _setStatus(BleConnectionStatus.error);
        return false;
      }

      return true;
    } catch (e) {
      _setError('Bluetooth initialization failed: $e');
      _setStatus(BleConnectionStatus.error);
      return false;
    }
  }

  @override
  Future<void> startScan({Duration? timeout}) async {
    _setError(null);
    _scanResults.clear();
    _scanResultsController.add(_scanResults);

    final ready = await _ensureBluetoothReady();
    if (!ready) return;

    _setStatus(BleConnectionStatus.scanning);

    try {
      await FlutterBluePlus.stopScan();
      await _scanSub?.cancel();

      _scanSub = FlutterBluePlus.scanResults.listen((results) {
        for (final r in results) {
          final name = r.device.platformName.isNotEmpty
              ? r.device.platformName
              : r.advertisementData.advName;
          final matchesName = BleConstants.deviceNamePrefixes.any(
            (prefix) => name.toLowerCase().contains(prefix.toLowerCase()),
          );
          final matchesService = r.advertisementData.serviceUuids.any(
            (u) => u.str128.toLowerCase() == BleConstants.primaryServiceUuid,
          );

          if (matchesName || matchesService) {
            final existingIndex = _scanResults.indexWhere((e) => e.id == r.device.remoteId.str);
            final item = BleScanResult(
              id: r.device.remoteId.str,
              name: name.isNotEmpty ? name : BleConstants.defaultDeviceName,
              rssi: r.rssi,
              isConnectable: r.advertisementData.connectable,
            );
            if (existingIndex >= 0) {
              _scanResults[existingIndex] = item;
            } else {
              _scanResults.add(item);
            }
          }
        }
        _scanResultsController.add(List.from(_scanResults));
      });

      await FlutterBluePlus.startScan(
        withServices: [Guid(BleConstants.primaryServiceUuid)],
        timeout: timeout ?? BleConstants.scanTimeout,
        androidUsesFineLocation: false,
      );

      if (_currentStatus == BleConnectionStatus.scanning) {
        _setStatus(BleConnectionStatus.disconnected);
      }
    } catch (e) {
      debugPrint('BleService: scan error: $e');
      _setError('BLE scan failed (check Bluetooth & Nearby Devices permissions): $e');
      _setStatus(BleConnectionStatus.error);
    }
  }

  @override
  Future<void> stopScan() async {
    try {
      await FlutterBluePlus.stopScan();
      await _scanSub?.cancel();
      _scanSub = null;
    } catch (_) {}
    if (_currentStatus == BleConnectionStatus.scanning) {
      _setStatus(BleConnectionStatus.disconnected);
    }
  }

  Future<T> _serializeConnectionOp<T>(Future<T> Function() op) {
    final completer = Completer<T>();
    _connectQueue = _connectQueue.then((_) async {
      try {
        completer.complete(await op());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  @override
  Future<bool> connect(String deviceId, {String? deviceName}) async {
    if (_disposed) return false;
    await stopScan();
    // Bump connection epoch immediately so any older in-flight connect or
    // sleeping reconnect loop aborts before touching characteristics.
    final epoch = ++_connectEpoch;
    _manualDisconnect = false;
    _isReconnecting = false;
    _connectionEstablishedInEpoch = false;
    _reconnectAttempts = 0;
    _targetDeviceId = deviceId;
    _targetDeviceName = deviceName ?? BleConstants.defaultDeviceName;
    _setError(null);
    _negotiatedMtu = null;
    _rrBufferMs.clear();

    return _serializeConnectionOp(() async {
      if (_disposed || epoch != _connectEpoch || _manualDisconnect) {
        return false;
      }

      final ready = await _ensureBluetoothReady();
      if (!ready || _disposed || epoch != _connectEpoch || _manualDisconnect) {
        return false;
      }

      _setStatus(BleConnectionStatus.connecting);

      await _teardownActiveGatt();
      if (_disposed || epoch != _connectEpoch || _manualDisconnect) {
        return false;
      }

      final device = _deviceFactory(deviceId);
      _connectedDevice = device;
      return _connectAndSubscribe(device, epoch: epoch);
    });
  }

  Future<bool> _connectAndSubscribe(
    BleGattDeviceHandle device, {
    required int epoch,
  }) async {
    if (_disposed || epoch != _connectEpoch || _manualDisconnect) {
      return false;
    }

    try {
      await _deviceConnSub?.cancel();
      _deviceConnSub = null;
      await _clearSubscriptionsAndNotify();

      if (_disposed || epoch != _connectEpoch || _manualDisconnect) {
        return false;
      }

      bool connectCallFinished = false;
      _connectionEstablishedInEpoch = false;

      _deviceConnSub = device.connectionState.listen((state) {
        if (_disposed || epoch != _connectEpoch) return;
        if (state == BluetoothConnectionState.connected) {
          _connectionEstablishedInEpoch = true;
          if (_currentStatus == BleConnectionStatus.connecting ||
              _currentStatus == BleConnectionStatus.reconnecting) {
            _setStatus(BleConnectionStatus.connected);
          }
        } else if (state == BluetoothConnectionState.disconnected) {
          // Ignore initial cached/replayed `disconnected` emitted immediately upon
          // `.listen()` before `connect()` finishes establishing a live link.
          if (!_connectionEstablishedInEpoch && !connectCallFinished) {
            return;
          }
          _connectionEstablishedInEpoch = false;
          _negotiatedMtu = null;
          _rrBufferMs.clear();
          _clearSubscriptions();
          if (!_manualDisconnect && _targetDeviceId != null) {
            unawaited(_scheduleAutoReconnect(originEpoch: epoch));
          } else {
            _setStatus(BleConnectionStatus.disconnected);
          }
        }
      });

      await device.connect(timeout: BleConstants.connectTimeout);
      connectCallFinished = true;
      _connectionEstablishedInEpoch = true;

      if (_disposed || epoch != _connectEpoch || _manualDisconnect) {
        await _teardownActiveGatt();
        return false;
      }

      // Negotiate and verify ATT MTU >= 59 bytes for 56-byte ECG notifications
      try {
        _negotiatedMtu = await device.requestMtu(BleConstants.preferredMtu);
      } catch (mtuErr) {
        _negotiatedMtu = device.mtuNow;
        debugPrint('BleService: MTU request fallback ($mtuErr), mtuNow=$_negotiatedMtu');
      }

      if (_disposed || epoch != _connectEpoch || _manualDisconnect) {
        await _teardownActiveGatt();
        return false;
      }

      final mtuOk = (_negotiatedMtu ?? 0) >= BleConstants.minRequiredEcgMtu;
      if (!mtuOk) {
        _setError(
          'Negotiated BLE MTU ($_negotiatedMtu bytes) is below required '
          '${BleConstants.minRequiredEcgMtu} bytes for 250 Hz ECG packets.',
        );
      }

      // Discover Characteristics & verify Primary CardioCore Service (19B10000)
      final chars = await device.discoverCharacteristics();
      if (_disposed || epoch != _connectEpoch || _manualDisconnect) {
        await _teardownActiveGatt();
        return false;
      }

      final hasPrimaryService = chars.any(
        (c) => c.serviceUuid == BleConstants.primaryServiceUuid,
      );
      if (!hasPrimaryService) {
        _setError(
          'Connected device does not expose CardioCore GATT service '
          '(${BleConstants.primaryServiceUuid}).',
        );
      }

      await _subscribeCharacteristics(
        chars,
        allowEcgNotifications: mtuOk,
        epoch: epoch,
      );
      if (_disposed || epoch != _connectEpoch || _manualDisconnect) {
        await _clearSubscriptionsAndNotify();
        return false;
      }

      // Refresh initial readable characteristics (Heartbeat 19B10001, Motion 19B10007)
      await _readInitialValues(chars, epoch: epoch);
      if (_disposed || epoch != _connectEpoch || _manualDisconnect) {
        return false;
      }

      _reconnectAttempts = 0;
      _isReconnecting = false;
      _setStatus(BleConnectionStatus.streaming);
      return true;
    } catch (e) {
      debugPrint('BleService: Connection failed: $e');
      if (epoch == _connectEpoch && !_disposed) {
        _setError('BLE connection failed: $e');
        _setStatus(BleConnectionStatus.error);
      }
      return false;
    }
  }

  Future<void> _readInitialValues(
    List<BleGattCharHandle> chars, {
    required int epoch,
  }) async {
    final readSeen = <String>{};
    for (final char in chars) {
      if (_disposed || epoch != _connectEpoch || _manualDisconnect) return;
      final cUuid = char.charUuid;
      final key = '${char.serviceUuid}:$cUuid';
      if (!readSeen.add(key)) continue;
      if (char.canRead &&
          (cUuid == BleConstants.heartbeatCharUuid ||
              cUuid == BleConstants.motionCharUuid ||
              cUuid == BleConstants.unifiedTelemetryCharUuid)) {
        try {
          final bytes = await char.read();
          if (bytes.isNotEmpty && epoch == _connectEpoch && !_disposed) {
            _routeCharacteristicPacket(cUuid, bytes);
          }
        } catch (e) {
          debugPrint('BleService: Initial read skipped for $cUuid: $e');
        }
      }
    }
  }

  Future<void> _scheduleAutoReconnect({required int originEpoch}) async {
    if (_disposed ||
        _isReconnecting ||
        _manualDisconnect ||
        _targetDeviceId == null ||
        originEpoch != _connectEpoch) {
      return;
    }
    _isReconnecting = true;
    _setStatus(BleConnectionStatus.reconnecting);

    for (int attempt = 1; attempt <= BleConstants.reconnectMaxAttempts; attempt++) {
      if (_disposed ||
          _manualDisconnect ||
          _targetDeviceId == null ||
          originEpoch != _connectEpoch ||
          _currentStatus == BleConnectionStatus.streaming) {
        _isReconnecting = false;
        return;
      }

      _reconnectAttempts = attempt;
      final delayMs = math.min(
        _reconnectInitialDelay.inMilliseconds * attempt,
        _reconnectMaxDelay.inMilliseconds,
      );
      await Future<void>.delayed(Duration(milliseconds: delayMs));

      if (_disposed ||
          _manualDisconnect ||
          _targetDeviceId == null ||
          originEpoch != _connectEpoch ||
          _currentStatus == BleConnectionStatus.streaming) {
        _isReconnecting = false;
        return;
      }

      final ready = await _ensureBluetoothReady();
      if (!ready) {
        continue;
      }

      final ok = await _serializeConnectionOp(() async {
        if (_disposed ||
            _manualDisconnect ||
            _targetDeviceId == null ||
            originEpoch != _connectEpoch ||
            _currentStatus == BleConnectionStatus.streaming) {
          return true;
        }
        _setStatus(BleConnectionStatus.reconnecting);
        final device = _deviceFactory(_targetDeviceId!);
        _connectedDevice = device;
        return _connectAndSubscribe(device, epoch: originEpoch);
      });
      if (ok) {
        if (originEpoch == _connectEpoch && !_disposed) {
          _setError(null);
        }
        _isReconnecting = false;
        return;
      }
    }

    _isReconnecting = false;
    if (originEpoch == _connectEpoch && !_disposed && !_manualDisconnect) {
      _setError(
        'Lost connection to ${_targetDeviceName ?? BleConstants.defaultDeviceName} '
        'after ${BleConstants.reconnectMaxAttempts} reconnect attempts.',
      );
      _setStatus(BleConnectionStatus.disconnected);
    }
  }

  Future<void> _subscribeCharacteristics(
    List<BleGattCharHandle> chars, {
    required bool allowEcgNotifications,
    required int epoch,
  }) async {
    await _clearSubscriptionsAndNotify();
    if (_disposed || epoch != _connectEpoch || _manualDisconnect) {
      return;
    }

    final seenCharKeys = <String>{};

    for (final char in chars) {
      if (_disposed || epoch != _connectEpoch || _manualDisconnect) {
        await _clearSubscriptionsAndNotify();
        return;
      }

      final sUuid = char.serviceUuid;
      final cUuid = char.charUuid;
      final key = '$sUuid:$cUuid';

      // Guarantee idempotent single subscription per (serviceUuid, charUuid) even
      // if Android GATT cache surfaces duplicate characteristic handles.
      if (!seenCharKeys.add(key)) {
        continue;
      }

      // Do not subscribe to permanently deprecated temperature characteristic 19B10006
      if (cUuid == '19b10006-e8f2-537e-4f6c-d104768a1214') {
        continue;
      }
      // Do not subscribe to 56-byte ECG packets if ATT MTU is insufficient
      if (cUuid == BleConstants.ecgStreamCharUuid && !allowEcgNotifications) {
        continue;
      }

      if (char.canNotifyOrIndicate) {
        try {
          await char.setNotifyValue(true);
          if (_disposed || epoch != _connectEpoch || _manualDisconnect) {
            try {
              await char.setNotifyValue(false).timeout(const Duration(milliseconds: 250));
            } catch (_) {}
            return;
          }
          _activeNotifyChars.add(char);
          final sub = char.onValueReceived.listen((bytes) {
            if (_disposed || epoch != _connectEpoch || _manualDisconnect) {
              return;
            }
            if (bytes.isNotEmpty) {
              _routeCharacteristicPacket(cUuid, bytes);
              final ctrl = _charControllers[key];
              if (ctrl != null && !ctrl.isClosed) {
                ctrl.add(bytes);
              }
            }
          });
          _charSubscriptions.add(sub);
        } catch (e) {
          debugPrint('BleService: Error subscribing to $cUuid: $e');
        }
      }
    }
  }

  void _routeCharacteristicPacket(String cUuid, List<int> bytes) {
    if (cUuid == BleConstants.heartbeatCharUuid) {
      final hb = BlePacketParser.parseHeartbeat(bytes);
      if (hb != null) _heartbeatController.add(hb);
    } else if (cUuid == BleConstants.batteryCharSigUuid || cUuid == BleConstants.devBatteryCharUuid) {
      final bat = BlePacketParser.parseBattery(bytes);
      if (bat != null) _batteryController.add(bat);
    } else if (cUuid == BleConstants.heartRateCharSigUuid || cUuid == BleConstants.devHeartRateCharUuid) {
      final isVendor = cUuid == BleConstants.devHeartRateCharUuid;
      final parsed = BlePacketParser.parseHeartRate(bytes, isVendorFormat: isVendor);
      if (parsed != null) {
        int? rmssd = parsed.hrvRmssd;
        if (rmssd == null && parsed.rrIntervalMs != null) {
          _rrBufferMs.add(parsed.rrIntervalMs!);
          if (_rrBufferMs.length > 30) {
            _rrBufferMs.removeAt(0);
          }
          rmssd = BlePacketParser.computeRmssdFromRr(_rrBufferMs);
        }
        _heartRateController.add(
          BleHeartRate(
            bpm: parsed.bpm,
            rrIntervalMs: parsed.rrIntervalMs,
            hrvRmssd: rmssd,
            signalQuality: parsed.signalQuality,
            timestamp: parsed.timestamp,
            source: parsed.source,
          ),
        );
      }
    } else if (cUuid == BleConstants.ecgStreamCharUuid) {
      final ecg = BlePacketParser.parseEcg(bytes);
      if (ecg != null) _ecgController.add(ecg);
    } else if (cUuid == BleConstants.spo2StreamCharUuid) {
      final ppg = BlePacketParser.parsePpgBatch(bytes);
      if (ppg != null) {
        _ppgController.add(ppg);
      } else {
        final spo2 = BlePacketParser.parseSpo2(bytes);
        if (spo2 != null) _spo2Controller.add(spo2);
      }
    } else if (cUuid == BleConstants.motionCharUuid) {
      final motion = BlePacketParser.parseMotion(bytes);
      if (motion != null) _motionController.add(motion);
    } else if (cUuid == BleConstants.unifiedTelemetryCharUuid) {
      final packet = BlePacketParser.parseUnifiedTelemetry(
        bytes,
        deviceId: connectedDeviceId ?? BleConstants.defaultDeviceName,
      );
      if (packet != null) _unifiedController.add(packet);
    }
  }

  void _clearSubscriptions() {
    for (final s in _charSubscriptions) {
      s.cancel();
    }
    _charSubscriptions.clear();
    _activeNotifyChars.clear();
  }

  Future<void> _clearSubscriptionsAndNotify() async {
    final notifyChars = List<BleGattCharHandle>.from(_activeNotifyChars);
    _clearSubscriptions();
    for (final chr in notifyChars) {
      try {
        await chr.setNotifyValue(false).timeout(const Duration(milliseconds: 300));
      } catch (_) {}
    }
  }

  Future<void> _teardownActiveGatt() async {
    await _clearSubscriptionsAndNotify();
    await _deviceConnSub?.cancel();
    _deviceConnSub = null;
    if (_connectedDevice != null) {
      try {
        await _connectedDevice!.disconnect();
      } catch (_) {}
      _connectedDevice = null;
    }
  }

  @override
  Future<void> disconnect() async {
    _connectEpoch++;
    _manualDisconnect = true;
    _isReconnecting = false;
    _connectionEstablishedInEpoch = false;
    _reconnectAttempts = 0;
    _targetDeviceId = null;
    _targetDeviceName = null;

    await _teardownActiveGatt();
    _negotiatedMtu = null;
    _rrBufferMs.clear();
    if (!_disposed) {
      _setStatus(BleConnectionStatus.disconnected);
    }
  }

  StreamController<List<int>> _getCharController(String key) {
    return _charControllers.putIfAbsent(key, () => StreamController<List<int>>.broadcast());
  }

  @override
  Stream<List<int>> characteristicStream(String serviceUuid, String charUuid) {
    final key = '${serviceUuid.toLowerCase()}:${charUuid.toLowerCase()}';
    return _getCharController(key).stream;
  }

  @override
  Stream<BleHeartbeat> get heartbeatStream => _heartbeatController.stream;
  @override
  Stream<BleBattery> get batteryStream => _batteryController.stream;
  @override
  Stream<BleHeartRate> get heartRateStream => _heartRateController.stream;
  @override
  Stream<BleEcgBatch> get ecgStream => _ecgController.stream;
  @override
  Stream<BleSpo2> get spo2Stream => _spo2Controller.stream;
  @override
  Stream<BlePpgBatch> get ppgStream => _ppgController.stream;
  @override
  Stream<BleMotion> get motionStream => _motionController.stream;
  @override
  Stream<BleTelemetryPacket> get unifiedTelemetryStream => _unifiedController.stream;

  @override
  void dispose() {
    _disposed = true;
    _connectEpoch++;
    disconnect();
    stopScan();
    _connectionStateController.close();
    _scanResultsController.close();
    _errorController.close();
    _heartbeatController.close();
    _batteryController.close();
    _heartRateController.close();
    _ecgController.close();
    _spo2Controller.close();
    _ppgController.close();
    _motionController.close();
    _unifiedController.close();
    for (final c in _charControllers.values) {
      c.close();
    }
  }
}

/// Mock BLE Hardware Service strictly for Demo Mode and Unit Tests
class MockBleService implements BleService {
  final _connectionStateController = StreamController<BleConnectionStatus>.broadcast();
  final _scanResultsController = StreamController<List<BleScanResult>>.broadcast();
  final _errorController = StreamController<String?>.broadcast();

  final _heartbeatController = StreamController<BleHeartbeat>.broadcast();
  final _batteryController = StreamController<BleBattery>.broadcast();
  final _heartRateController = StreamController<BleHeartRate>.broadcast();
  final _ecgController = StreamController<BleEcgBatch>.broadcast();
  final _spo2Controller = StreamController<BleSpo2>.broadcast();
  final _ppgController = StreamController<BlePpgBatch>.broadcast();
  final _motionController = StreamController<BleMotion>.broadcast();
  final _unifiedController = StreamController<BleTelemetryPacket>.broadcast();

  BleConnectionStatus _currentStatus = BleConnectionStatus.disconnected;
  List<BleScanResult> _scanResults = [];
  String? _connectedDeviceId;
  String? _connectedDeviceName;

  Timer? _telemetryTimer;
  Timer? _ecgTimer;
  Timer? _ppgTimer;
  double _ecgPhase = 0.0;
  double _ppgPhase = 0.0;
  int _sequenceCounter = 0;
  int _ppgSequenceCounter = 0;
  int _uptimeSeconds = 0;

  MockBleService() {
    _connectionStateController.add(_currentStatus);
  }

  @override
  Stream<BleConnectionStatus> get connectionStateStream => _connectionStateController.stream;

  @override
  BleConnectionStatus get connectionStatus => _currentStatus;

  @override
  Stream<List<BleScanResult>> get scanResultsStream => _scanResultsController.stream;

  @override
  List<BleScanResult> get scanResults => List.unmodifiable(_scanResults);

  @override
  Stream<String?> get errorStream => _errorController.stream;

  @override
  String? get lastError => null;

  @override
  int? get negotiatedMtu => 185;

  @override
  int get reconnectAttempts => 0;

  @override
  String? get connectedDeviceId => _connectedDeviceId;

  @override
  String? get connectedDeviceName => _connectedDeviceName;

  void _setStatus(BleConnectionStatus status) {
    _currentStatus = status;
    if (!_connectionStateController.isClosed) {
      _connectionStateController.add(status);
    }
  }

  @override
  Future<void> startScan({Duration? timeout}) async {
    _setStatus(BleConnectionStatus.scanning);
    await Future.delayed(const Duration(milliseconds: 300));

    _scanResults = const [
      BleScanResult(
        id: 'CCE-ESP32-C3-DEMO',
        name: 'CardioCore-C3 Demo',
        rssi: -58,
        isConnectable: true,
      ),
    ];
    _scanResultsController.add(_scanResults);
  }

  @override
  Future<void> stopScan() async {
    if (_currentStatus == BleConnectionStatus.scanning) {
      _setStatus(BleConnectionStatus.disconnected);
    }
  }

  @override
  Future<bool> connect(String deviceId, {String? deviceName}) async {
    _setStatus(BleConnectionStatus.connecting);
    await Future.delayed(const Duration(milliseconds: 300));

    _connectedDeviceId = deviceId;
    _connectedDeviceName = deviceName ?? 'CardioCore-C3 Demo';
    _setStatus(BleConnectionStatus.connected);

    _startSimulatedStreams();
    _setStatus(BleConnectionStatus.streaming);
    return true;
  }

  void _startSimulatedStreams() {
    _stopSimulatedStreams();

    // 10 Hz timer: Emits 25 samples every 100ms = 250 Hz continuous Lead-I ECG
    _ecgTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      if (_currentStatus != BleConnectionStatus.streaming) return;

      final samples = <double>[];
      for (int i = 0; i < 25; i++) {
        _ecgPhase += (2.0 * math.pi) / 250.0 * (74.0 / 60.0);
        if (_ecgPhase > 2.0 * math.pi) _ecgPhase -= 2.0 * math.pi;

        double val = 0.0;
        final p = _ecgPhase;
        if (p > 0.4 && p < 0.8) {
          val += 0.12 * math.sin((p - 0.4) / 0.4 * math.pi);
        } else if (p >= 1.0 && p < 1.1) {
          val -= 0.15 * math.sin((p - 1.0) / 0.1 * math.pi);
        } else if (p >= 1.1 && p < 1.3) {
          val += 1.05 * math.sin((p - 1.1) / 0.2 * math.pi);
        } else if (p >= 1.3 && p < 1.45) {
          val -= 0.25 * math.sin((p - 1.3) / 0.15 * math.pi);
        } else if (p >= 1.8 && p < 2.5) {
          val += 0.28 * math.sin((p - 1.8) / 0.7 * math.pi);
        }
        val += (math.Random().nextDouble() - 0.5) * 0.02;
        samples.add(double.parse(val.toStringAsFixed(4)));
      }

      _sequenceCounter = (_sequenceCounter + 1) % 256;
      _ecgController.add(BleEcgBatch(
        timestamp: DateTime.now(),
        sampleRate: 250,
        lead: 'Lead I',
        signalQuality: BleSignalQuality.good,
        samples: samples,
        unit: BleEcgUnit.normalized,
        sequenceNumber: _sequenceCounter,
      ));
    });

    // 5 Hz timer: Emits 10 Red + 10 IR optical samples every 200ms = 50 Hz Demo PPG
    _ppgTimer = Timer.periodic(const Duration(milliseconds: 200), (timer) {
      if (_currentStatus != BleConnectionStatus.streaming) return;

      final redSamples = <double>[];
      final irSamples = <double>[];
      for (int i = 0; i < 10; i++) {
        _ppgPhase += (2.0 * math.pi) / 50.0 * (74.0 / 60.0);
        if (_ppgPhase > 2.0 * math.pi) _ppgPhase -= 2.0 * math.pi;

        final p = _ppgPhase / (2.0 * math.pi);
        final systolic = math.exp(-math.pow((p - 0.22) / 0.09, 2));
        final dicrotic = 0.36 * math.exp(-math.pow((p - 0.46) / 0.11, 2));
        final pulse = systolic + dicrotic - 0.38;
        final jitter = (math.Random().nextDouble() - 0.5) * 18.0;

        irSamples.add((104200.0 + pulse * 1150.0 + jitter).roundToDouble());
        redSamples.add((96400.0 + pulse * 590.0 + jitter * 0.6).roundToDouble());
      }

      _ppgSequenceCounter = (_ppgSequenceCounter + 1) % 256;
      final now = DateTime.now();
      _ppgController.add(BlePpgBatch(
        timestamp: now,
        deviceTimestampMs: now.millisecondsSinceEpoch & 0xFFFFFFFF,
        sequenceNumber: _ppgSequenceCounter,
        ppgFlags: 0x05,
        sampleRateHz: 50,
        redSamples: redSamples,
        irSamples: irSamples,
        fingerPresent: true,
        isSaturated: false,
        fifoOverflow: false,
        isCalibrated: true,
        sensorConnected: true,
        i2cFault: false,
        signalQuality: BleSignalQuality.good,
      ));
    });

    // 1 Hz timer: Demo Mode telemetry (skin temperature permanently removed)
    _telemetryTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_currentStatus != BleConnectionStatus.streaming) return;

      final now = DateTime.now();
      final hrJitter = (math.Random().nextInt(5) - 2);
      final currentHr = (74 + hrJitter).clamp(65, 88);

      _heartbeatController.add(BleHeartbeat(
        timestampMs: now.millisecondsSinceEpoch & 0xFFFFFFFF,
        uptimeSeconds: _uptimeSeconds++,
        firmwareVersion: 'v1.1.0-demo',
        statusFlags: 0x39,
        batteryPct: 78,
      ));

      _heartRateController.add(BleHeartRate(
        bpm: currentHr,
        hrvRmssd: 48 + (math.Random().nextInt(6) - 3),
        signalQuality: BleSignalQuality.good,
        timestamp: now,
      ));

      _spo2Controller.add(BleSpo2(
        spo2: 98,
        pulseRate: currentHr,
        signalQuality: BleSignalQuality.good,
        timestamp: now,
      ));

      _batteryController.add(BleBattery(
        level: 78,
        voltageMv: 3940,
        isCharging: false,
        timestamp: now,
      ));

      _motionController.add(BleMotion(
        activityLevel: 'Rest',
        motionIndex: 0.03,
        ax: 0.01,
        ay: 0.02,
        az: 0.99,
        timestamp: now,
      ));

      _unifiedController.add(BleTelemetryPacket(
        timestamp: now,
        deviceId: _connectedDeviceId ?? 'CardioCore-C3 Demo',
        signalQuality: BleSignalQuality.good,
        heartRate: currentHr,
        hrvRmssd: 48,
        spo2: 98,
        battery: 78,
        motion: BleMotion(
          activityLevel: 'Rest',
          motionIndex: 0.03,
          ax: 0.01,
          ay: 0.02,
          az: 0.99,
          timestamp: now,
        ),
      ));
    });
  }

  void _stopSimulatedStreams() {
    _ecgTimer?.cancel();
    _ecgTimer = null;
    _ppgTimer?.cancel();
    _ppgTimer = null;
    _telemetryTimer?.cancel();
    _telemetryTimer = null;
  }

  @override
  Future<void> disconnect() async {
    _stopSimulatedStreams();
    _connectedDeviceId = null;
    _connectedDeviceName = null;
    _setStatus(BleConnectionStatus.disconnected);
  }

  @override
  Stream<List<int>> characteristicStream(String serviceUuid, String charUuid) {
    return const Stream.empty();
  }

  void injectHeartbeat(BleHeartbeat hb) => _heartbeatController.add(hb);
  void injectHeartRate(BleHeartRate sample) => _heartRateController.add(sample);
  void injectEcgBatch(BleEcgBatch batch) => _ecgController.add(batch);
  void injectSpo2(BleSpo2 sample) => _spo2Controller.add(sample);
  void injectPpgBatch(BlePpgBatch batch) => _ppgController.add(batch);
  void injectBattery(BleBattery sample) => _batteryController.add(sample);
  void injectMotion(BleMotion sample) => _motionController.add(sample);
  void injectUnifiedTelemetry(BleTelemetryPacket packet) => _unifiedController.add(packet);

  @override
  Stream<BleHeartbeat> get heartbeatStream => _heartbeatController.stream;
  @override
  Stream<BleBattery> get batteryStream => _batteryController.stream;
  @override
  Stream<BleHeartRate> get heartRateStream => _heartRateController.stream;
  @override
  Stream<BleEcgBatch> get ecgStream => _ecgController.stream;
  @override
  Stream<BleSpo2> get spo2Stream => _spo2Controller.stream;
  @override
  Stream<BlePpgBatch> get ppgStream => _ppgController.stream;
  @override
  Stream<BleMotion> get motionStream => _motionController.stream;
  @override
  Stream<BleTelemetryPacket> get unifiedTelemetryStream => _unifiedController.stream;

  @override
  void dispose() {
    _stopSimulatedStreams();
    _connectionStateController.close();
    _scanResultsController.close();
    _errorController.close();
    _heartbeatController.close();
    _batteryController.close();
    _heartRateController.close();
    _ecgController.close();
    _spo2Controller.close();
    _ppgController.close();
    _motionController.close();
    _unifiedController.close();
  }
}
