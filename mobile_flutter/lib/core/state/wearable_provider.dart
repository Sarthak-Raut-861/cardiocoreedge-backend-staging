import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../ble/ble_models.dart';
import '../models/health_models.dart';
import '../ble/wearable_repository.dart';
import 'app_mode_provider.dart';
import 'ble_provider.dart';

class WearableState {
  final WearableDeviceModel? device;
  final List<WearableDeviceModel> availableDevices;
  final BleConnectionStatus connectionStatus;
  final bool isScanning;
  final bool isPairing;
  final String? error;

  const WearableState({
    required this.device,
    this.availableDevices = const [],
    this.connectionStatus = BleConnectionStatus.disconnected,
    this.isScanning = false,
    this.isPairing = false,
    this.error,
  });

  WearableState copyWith({
    WearableDeviceModel? device,
    bool clearDevice = false,
    List<WearableDeviceModel>? availableDevices,
    BleConnectionStatus? connectionStatus,
    bool? isScanning,
    bool? isPairing,
    String? error,
    bool clearError = false,
  }) {
    return WearableState(
      device: clearDevice ? null : (device ?? this.device),
      availableDevices: availableDevices ?? this.availableDevices,
      connectionStatus: connectionStatus ?? this.connectionStatus,
      isScanning: isScanning ?? this.isScanning,
      isPairing: isPairing ?? this.isPairing,
      error: clearError ? null : (error ?? this.error),
    );
  }

  factory WearableState.initial({bool isDemo = true}) {
    return WearableState(
      device: isDemo ? WearableDeviceModel.mock() : null,
      availableDevices: const [],
      connectionStatus: isDemo ? BleConnectionStatus.streaming : BleConnectionStatus.disconnected,
      isScanning: false,
      isPairing: false,
    );
  }

  bool get isConnected => device?.isConnected ?? false;
  bool get isReconnecting => connectionStatus == BleConnectionStatus.reconnecting;
  int? get batteryLevel => device?.batteryLevel;
  int? get negotiatedMtu => device?.negotiatedMtu;
  String? get deviceName => device?.name;
  String? get deviceMac => device?.macAddress;
  String get signalQuality => device?.signalQuality ?? 'OFFLINE';
  String get firmwareVersion => device?.firmwareVersion ?? '—';
  bool get isLeadOff => device?.isLeadOff ?? false;
  bool get isSaturated => device?.isSaturated ?? false;
}

class WearableNotifier extends StateNotifier<WearableState> {
  final WearableRepository? _repository;
  final bool _isDemo;
  StreamSubscription? _deviceSub;
  StreamSubscription? _scanSub;
  StreamSubscription? _connSub;
  StreamSubscription? _errorSub;

  WearableNotifier([this._repository, this._isDemo = true])
      : super(WearableState.initial(isDemo: _isDemo)) {
    if (_repository != null) {
      _deviceSub = _repository.deviceStream.listen((dev) {
        if (dev != null) {
          state = state.copyWith(device: dev);
        }
      });

      _connSub = _repository.connectionStatusStream.listen((status) {
        state = state.copyWith(connectionStatus: status);
      });

      _scanSub = _repository.scanResultsStream.listen((results) {
        final mapped = results
            .map((r) => WearableDeviceModel(
                  id: r.id,
                  name: r.name,
                  model: _isDemo ? 'Simulated ESP32-C3' : 'ESP32-C3 SuperMini',
                  macAddress: r.id,
                  batteryLevel: null,
                  isConnected: false,
                  signalQuality: r.rssi > -65 ? 'EXCELLENT' : (r.rssi > -80 ? 'GOOD' : 'FAIR'),
                  lastSyncTime: 'Ready to pair',
                  firmwareVersion: 'v1.1',
                ))
            .toList();
        state = state.copyWith(availableDevices: mapped);
      });

      _errorSub = _repository.errorStream.listen((err) {
        state = state.copyWith(
          error: err,
          clearError: err == null,
          isScanning: err != null ? false : state.isScanning,
          isPairing: err != null ? false : state.isPairing,
        );
      });
    }
  }

  /// Scans for real BLE devices (or Demo Mode device if in Demo Mode).
  /// Never fabricates fallback devices in Wearable Mode.
  Future<void> scanDevices() async {
    state = state.copyWith(
      isScanning: true,
      availableDevices: const [],
      clearError: true,
    );
    if (_repository != null) {
      await _repository.startScan(timeout: const Duration(seconds: 4));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    } else {
      await Future.delayed(const Duration(milliseconds: 500));
    }

    state = state.copyWith(
      isScanning: false,
      error: (!_isDemo && state.availableDevices.isEmpty && state.error == null)
          ? 'No CardioCore-C3 devices found nearby. Ensure the ESP32-C3 is powered on and advertising.'
          : state.error,
    );
  }

  Future<bool> pairDevice(String deviceId) async {
    state = state.copyWith(isPairing: true, clearError: true);

    final match = state.availableDevices.cast<WearableDeviceModel?>().firstWhere(
          (d) => d?.id == deviceId,
          orElse: () => null,
        );

    bool success = true;
    if (_repository != null) {
      success = await _repository.connectDevice(deviceId, deviceName: match?.name);
    } else {
      await Future.delayed(const Duration(milliseconds: 400));
    }

    if (!success) {
      state = state.copyWith(
        isPairing: false,
        error: state.error ?? 'Failed to connect to device $deviceId.',
      );
      return false;
    }

    final paired = (match ??
            WearableDeviceModel(
              id: deviceId,
              name: 'CardioCore-C3',
              macAddress: deviceId,
              batteryLevel: null,
              isConnected: true,
              lastSyncTime: 'Just now',
            ))
        .copyWith(
      isConnected: true,
      lastSyncTime: 'Just now',
    );

    state = state.copyWith(
      isPairing: false,
      device: paired,
    );
    return true;
  }

  /// Activates Demo Mode: auto-connects MockBleService telemetry without
  /// requiring any physical hardware or Bluetooth permissions.
  Future<void> activateDemoMode() async {
    state = state.copyWith(isPairing: true, clearError: true);
    if (_repository != null) {
      await _repository.connectDevice('DEMO-MODE', deviceName: 'CardioCore-C3 Demo');
    } else {
      await Future.delayed(const Duration(milliseconds: 400));
    }
    const demoDevice = WearableDeviceModel(
      id: 'DEMO-MODE',
      name: 'CardioCore-C3 Demo',
      model: 'Simulated ESP32-C3',
      macAddress: '00:00:00:00:00:00',
      batteryLevel: 78,
      isConnected: true,
      signalQuality: 'DEMO',
      lastSyncTime: 'Now',
      firmwareVersion: 'v1.1.0-demo',
    );
    state = state.copyWith(isPairing: false, device: demoDevice);
  }

  Future<void> disconnectDevice() async {
    if (_repository != null) {
      await _repository.disconnectDevice();
    }
    if (state.device != null) {
      state = state.copyWith(
        device: state.device!.copyWith(
          isConnected: false,
          lastSyncTime: 'Offline',
          signalQuality: 'OFFLINE',
        ),
      );
    }
  }

  void disconnect() => disconnectDevice();

  Future<void> reconnectDevice() async {
    if (state.device != null) {
      await pairDevice(state.device!.id);
    }
  }

  void setBatteryLevel(int? battery) {
    if (state.device != null) {
      state = state.copyWith(
        device: state.device!.copyWith(
          batteryLevel: battery,
          clearBatteryLevel: battery == null,
        ),
      );
    }
  }

  @override
  void dispose() {
    _deviceSub?.cancel();
    _scanSub?.cancel();
    _connSub?.cancel();
    _errorSub?.cancel();
    super.dispose();
  }
}

final wearableProvider = StateNotifierProvider<WearableNotifier, WearableState>((ref) {
  final mode = ref.watch(appModeProvider);
  final repo = ref.watch(wearableRepositoryProvider);
  return WearableNotifier(repo, mode.isDemo);
});
