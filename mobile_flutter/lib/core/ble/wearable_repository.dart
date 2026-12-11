import 'dart:async';
import '../models/health_models.dart';
import 'ble_constants.dart';
import 'ble_models.dart';
import 'ble_service.dart';
import 'ecg_sequence_tracker.dart';

/// Wearable Repository bridging BLE hardware streams with Riverpod application state.
/// Measures received packet rates and sequence gaps independently on the phone.
/// Never fabricates missing sensor measurements or skin temperature.
class WearableRepository {
  final BleService _bleService;

  // Stream Controllers
  final _deviceStateController = StreamController<WearableDeviceModel?>.broadcast();
  final _metricsController = StreamController<HealthMetricsModel>.broadcast();
  final _liveEcgBufferController = StreamController<List<double>>.broadcast();
  final _liveEcgBatchController = StreamController<BleEcgBatch>.broadcast();
  final _livePpgBatchController = StreamController<BlePpgBatch>.broadcast();
  final _livePpgRedController = StreamController<List<double>>.broadcast();
  final _livePpgIrController = StreamController<List<double>>.broadcast();
  final _diagnosticsController = StreamController<WearableDiagnostics>.broadcast();

  // ECG Rolling Buffer (Keeps latest 250 samples = 1 full second at 250 Hz)
  static const int maxEcgBufferSize = 250;
  final List<double> _ecgBuffer = [];
  static const int maxPpgBufferSize = 250; // 5 seconds at 50 Hz
  final List<double> _ppgRedBuffer = [];
  final List<double> _ppgIrBuffer = [];
  BleEcgUnit _lastEcgUnit = BleEcgUnit.adcCounts;

  // Active Device State — initialized empty, populated strictly from received packets
  WearableDeviceModel? _currentDevice;
  HealthMetricsModel _currentMetrics = HealthMetricsModel.empty();
  WearableDiagnostics _diagnostics = const WearableDiagnostics();

  // Independent Phone-Side Rate & Continuity Tracking
  int _packetsReceived = 0;
  int _packetsThisSecond = 0;
  int _packetsPerSec = 0;

  int _ecgPacketsThisSec = 0;
  int _ecgSamplesThisSec = 0;
  int _motionPacketsThisSec = 0;
  int _heartbeatPacketsThisSec = 0;
  int _unifiedPacketsThisSec = 0;

  DateTime? _connectedAt;
  Timer? _rateTimer;
  final List<StreamSubscription> _subscriptions = [];
  final EcgSequenceTracker _ecgSeqTracker = EcgSequenceTracker();
  int _sessionEpoch = 0;
  int? _lastHeartbeatUptimeS;

  WearableRepository(this._bleService) {
    _initStreams();
    _startRateMeter();
  }

  BleService get bleService => _bleService;
  WearableDeviceModel? get currentDevice => _currentDevice;
  HealthMetricsModel get currentMetrics => _currentMetrics;
  WearableDiagnostics get currentDiagnostics => _diagnostics;
  List<double> get currentEcgBuffer => List.unmodifiable(_ecgBuffer);
  BleEcgUnit get lastEcgUnit => _lastEcgUnit;
  int get packetsPerSec => _packetsPerSec;
  int get totalPackets => _packetsReceived;

  Stream<WearableDeviceModel?> get deviceStream => _deviceStateController.stream;
  Stream<HealthMetricsModel> get liveMetricsStream => _metricsController.stream;
  Stream<List<double>> get liveEcgWaveformStream => _liveEcgBufferController.stream;
  Stream<BleEcgBatch> get liveEcgBatchStream => _liveEcgBatchController.stream;
  Stream<BlePpgBatch> get livePpgBatchStream => _livePpgBatchController.stream;
  Stream<List<double>> get livePpgRedStream => _livePpgRedController.stream;
  Stream<List<double>> get livePpgIrStream => _livePpgIrController.stream;
  Stream<WearableDiagnostics> get diagnosticsStream => _diagnosticsController.stream;
  Stream<BleConnectionStatus> get connectionStatusStream => _bleService.connectionStateStream;
  Stream<List<BleScanResult>> get scanResultsStream => _bleService.scanResultsStream;
  Stream<String?> get errorStream => _bleService.errorStream;

  void _emitDiagnostics() {
    if (!_diagnosticsController.isClosed) {
      _diagnosticsController.add(_diagnostics);
    }
  }

  void _startRateMeter() {
    _rateTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _packetsPerSec = _packetsThisSecond;
      _packetsThisSecond = 0;

      final uptime = _connectedAt != null
          ? DateTime.now().difference(_connectedAt!).inSeconds
          : 0;

      _diagnostics = _diagnostics.copyWith(
        connectionStatus: _bleService.connectionStatus,
        negotiatedMtu: _bleService.negotiatedMtu,
        clearMtu: _bleService.negotiatedMtu == null,
        ecgPacketsPerSec: _ecgPacketsThisSec,
        ecgSamplesPerSec: _ecgSamplesThisSec,
        motionPacketsPerSec: _motionPacketsThisSec,
        heartbeatPacketsPerSec: _heartbeatPacketsThisSec,
        unifiedPacketsPerSec: _unifiedPacketsThisSec,
        connectionUptimeSeconds: uptime,
        reconnectAttempts: _bleService.reconnectAttempts,
      );

      _ecgPacketsThisSec = 0;
      _ecgSamplesThisSec = 0;
      _motionPacketsThisSec = 0;
      _heartbeatPacketsThisSec = 0;
      _unifiedPacketsThisSec = 0;

      _emitDiagnostics();
    });
  }

  void _recordPacket() {
    _packetsReceived++;
    _packetsThisSecond++;
  }

  int? _sqiToPct(BleSignalQuality sqi) {
    switch (sqi) {
      case BleSignalQuality.good:
        return 95;
      case BleSignalQuality.fair:
        return 70;
      case BleSignalQuality.poor:
        return 30;
      case BleSignalQuality.unknown:
        return null;
    }
  }

  String _sqiToLabel(BleSignalQuality sqi) {
    switch (sqi) {
      case BleSignalQuality.good:
        return 'GOOD';
      case BleSignalQuality.fair:
        return 'FAIR';
      case BleSignalQuality.poor:
        return 'POOR';
      case BleSignalQuality.unknown:
        return 'UNKNOWN';
    }
  }

  void _initStreams() {
    // 1. Connection State changes
    _subscriptions.add(_bleService.connectionStateStream.listen((status) {
      final isConnected =
          status == BleConnectionStatus.connected || status == BleConnectionStatus.streaming;

      if (isConnected && _connectedAt == null) {
        _connectedAt = DateTime.now();
      } else if (status == BleConnectionStatus.disconnected) {
        _connectedAt = null;
      }

      if (_currentDevice != null) {
        _currentDevice = _currentDevice!.copyWith(
          isConnected: isConnected,
          lastSyncTime: isConnected
              ? 'Just now'
              : (status == BleConnectionStatus.reconnecting ? 'Reconnecting...' : 'Offline'),
          negotiatedMtu: _bleService.negotiatedMtu,
          signalQuality: isConnected
              ? _currentDevice!.signalQuality
              : (status == BleConnectionStatus.reconnecting ? 'RECONNECTING' : 'OFFLINE'),
        );
        if (!_deviceStateController.isClosed) {
          _deviceStateController.add(_currentDevice);
        }
      }

      _diagnostics = _diagnostics.copyWith(
        connectionStatus: status,
        negotiatedMtu: _bleService.negotiatedMtu,
        clearMtu: _bleService.negotiatedMtu == null,
        reconnectAttempts: _bleService.reconnectAttempts,
        connectionUptimeSeconds:
            _connectedAt != null ? DateTime.now().difference(_connectedAt!).inSeconds : 0,
      );
      _emitDiagnostics();

      if (!isConnected && status == BleConnectionStatus.disconnected) {
        _ecgBuffer.clear();
        _ecgSeqTracker.resetForRebootOrSession();
        _sessionEpoch++;
        _lastHeartbeatUptimeS = null;
        _currentMetrics = HealthMetricsModel.empty();
        if (!_metricsController.isClosed) {
          _metricsController.add(_currentMetrics);
        }
      }
    }));

    // 2. Heartbeat / Ping stream (19B10001)
    _subscriptions.add(_bleService.heartbeatStream.listen((hb) {
      _recordPacket();
      _heartbeatPacketsThisSec++;
      final now = DateTime.now();
      if (_lastHeartbeatUptimeS != null && hb.uptimeSeconds < _lastHeartbeatUptimeS!) {
        _ecgSeqTracker.resetForRebootOrSession();
        _sessionEpoch++;
      }
      _lastHeartbeatUptimeS = hb.uptimeSeconds;

      if (_currentDevice != null) {
        _currentDevice = _currentDevice!.copyWith(
          firmwareVersion: hb.firmwareVersion,
          batteryLevel: hb.batteryPct,
          clearBatteryLevel: hb.batteryPct == null,
          isLeadOff: hb.isLeadOff,
          isSaturated: hb.isAdcSaturated,
          negotiatedMtu: _bleService.negotiatedMtu,
          lastSyncTime: 'Just now',
        );
        if (!_deviceStateController.isClosed) {
          _deviceStateController.add(_currentDevice);
        }
      }
      _currentMetrics = _currentMetrics.copyWith(
        isLeadOff: hb.isLeadOff,
        isSaturated: hb.isAdcSaturated,
        timestamp: 'Just now',
      );
      if (!_metricsController.isClosed) {
        _metricsController.add(_currentMetrics);
      }

      _diagnostics = _diagnostics.copyWith(
        negotiatedMtu: _bleService.negotiatedMtu,
        totalHeartbeatPackets: _diagnostics.totalHeartbeatPackets + 1,
        lastPacketAt: now,
        lastDeviceTimestampMs: hb.timestampMs,
        deviceUptimeSeconds: hb.uptimeSeconds,
        isLeadOff: hb.isLeadOff,
        isSaturated: hb.isAdcSaturated,
        hasEcg: hb.isEcgActive,
        hasMotion: hb.isImuActive,
        hasSpo2: hb.isSpo2Active,
        hasBattery: hb.isBatteryActive && hb.batteryPct != null,
      );
      _emitDiagnostics();
    }));

    // 3. Battery stream (only when battery hardware reports valid 0..100%)
    _subscriptions.add(_bleService.batteryStream.listen((battery) {
      _recordPacket();
      if (_currentDevice != null) {
        _currentDevice = _currentDevice!.copyWith(
          batteryLevel: battery.level,
          lastSyncTime: 'Just now',
        );
        if (!_deviceStateController.isClosed) {
          _deviceStateController.add(_currentDevice);
        }
      }
      _diagnostics = _diagnostics.copyWith(
        hasBattery: true,
        lastPacketAt: battery.timestamp,
      );
      _emitDiagnostics();
    }));

    // 4. Heart Rate stream (unavailable in Phase B/C real hardware; active in Demo / Phase E)
    _subscriptions.add(_bleService.heartRateStream.listen((hr) {
      _recordPacket();
      _currentMetrics = _currentMetrics.copyWith(
        heartRate: hr.bpm,
        hrv: hr.hrvRmssd,
        signalQuality: _sqiToPct(hr.signalQuality) ?? _currentMetrics.signalQuality,
        timestamp: 'Just now',
      );
      if (!_metricsController.isClosed) {
        _metricsController.add(_currentMetrics);
      }
      _diagnostics = _diagnostics.copyWith(
        hasHeartRate: true,
        hasHrv: hr.hrvRmssd != null,
        lastPacketAt: hr.timestamp,
      );
      _emitDiagnostics();
    }));

    // 5. SpO2 stream (optional / disabled for MAX30100)
    _subscriptions.add(_bleService.spo2Stream.listen((spo2) {
      _recordPacket();
      _currentMetrics = _currentMetrics.copyWith(
        spo2: spo2.spo2,
        heartRate: spo2.pulseRate,
        timestamp: 'Just now',
      );
      if (!_metricsController.isClosed) {
        _metricsController.add(_currentMetrics);
      }
      _diagnostics = _diagnostics.copyWith(
        hasSpo2: true,
        lastPacketAt: spo2.timestamp,
      );
      _emitDiagnostics();
    }));

    // 5b. Raw Dual-Wavelength PPG Stream (Phase F 19B10005, 88B)
    _subscriptions.add(_bleService.ppgStream.listen((ppg) {
      _recordPacket();
      _ppgRedBuffer.addAll(ppg.redSamples);
      _ppgIrBuffer.addAll(ppg.irSamples);
      if (_ppgRedBuffer.length > maxPpgBufferSize) {
        _ppgRedBuffer.removeRange(0, _ppgRedBuffer.length - maxPpgBufferSize);
      }
      if (_ppgIrBuffer.length > maxPpgBufferSize) {
        _ppgIrBuffer.removeRange(0, _ppgIrBuffer.length - maxPpgBufferSize);
      }
      if (!_livePpgBatchController.isClosed) {
        _livePpgBatchController.add(ppg);
      }
      if (!_livePpgRedController.isClosed) {
        _livePpgRedController.add(List.from(_ppgRedBuffer));
      }
      if (!_livePpgIrController.isClosed) {
        _livePpgIrController.add(List.from(_ppgIrBuffer));
      }
      _diagnostics = _diagnostics.copyWith(
        hasSpo2: ppg.sensorConnected,
        lastPacketAt: ppg.timestamp,
      );
      _emitDiagnostics();
    }));

    // 6. Motion stream (MPU6050 19B10007)
    _subscriptions.add(_bleService.motionStream.listen((motion) {
      _recordPacket();
      _motionPacketsThisSec++;
      _currentMetrics = _currentMetrics.copyWith(
        activityLevel: motion.activityLevel,
        motionIndex: motion.motionIndex,
        ax: motion.ax,
        ay: motion.ay,
        az: motion.az,
        accelMagnitudeG: motion.magnitudeG,
        timestamp: 'Just now',
      );
      if (!_metricsController.isClosed) {
        _metricsController.add(_currentMetrics);
      }

      _diagnostics = _diagnostics.copyWith(
        totalMotionPackets: _diagnostics.totalMotionPackets + 1,
        lastPacketAt: motion.timestamp,
        lastDeviceTimestampMs: motion.deviceTimestampMs,
        axMg: motion.axMg,
        ayMg: motion.ayMg,
        azMg: motion.azMg,
        accelMagnitudeMg: motion.magnitudeMg,
        motionIntensityMg: motion.motionIntensityMg,
        activityLevel: motion.activityLevel,
        hasMotion: true,
      );
      _emitDiagnostics();
    }));

    // 7. Continuous 250 Hz Lead-I ECG batches (AD8232 19B10004)
    _subscriptions.add(_bleService.ecgStream.listen((batch) {
      // Detect genuine ECG-stream clock rewind (>1s excluding uint32 49.7d rollover) -> reboot reset.
      final prevEcgTs = _ecgSeqTracker.lastAcceptedDeviceTimestampMs;
      if (prevEcgTs != null &&
          batch.deviceTimestampMs != null &&
          !(prevEcgTs > 0xFFFF0000 && batch.deviceTimestampMs! < 60000) &&
          batch.deviceTimestampMs! + 1000 < prevEcgTs) {
        _ecgSeqTracker.resetForRebootOrSession();
        _sessionEpoch++;
      }

      final eval = _ecgSeqTracker.evaluate(
        batch,
        deviceId: _bleService.connectedDeviceId ?? 'unknown',
        characteristicId: BleConstants.ecgStreamCharUuid,
        epoch: _sessionEpoch,
      );

      if (eval.isDuplicate) {
        _diagnostics = _diagnostics.copyWith(
          duplicateEcgPacketsIgnored: _diagnostics.duplicateEcgPacketsIgnored + 1,
        );
        _emitDiagnostics();
        return;
      }

      if (eval.isOutOfOrder) {
        _diagnostics = _diagnostics.copyWith(
          outOfOrderEcgPackets: _diagnostics.outOfOrderEcgPackets + 1,
        );
        _emitDiagnostics();
        return;
      }

      _recordPacket();
      _ecgPacketsThisSec++;
      _ecgSamplesThisSec += batch.samples.length;
      _lastEcgUnit = batch.unit;

      final int seqGaps = _diagnostics.ecgSequenceGaps + eval.gapCountAdded;
      final int missedPackets = _diagnostics.ecgMissedPackets + eval.missedPacketsAdded;

      double? batchMin;
      double? batchMax;
      for (final s in batch.samples) {
        if (batchMin == null || s < batchMin) batchMin = s;
        if (batchMax == null || s > batchMax) batchMax = s;
      }

      _ecgBuffer.addAll(batch.samples);
      if (_ecgBuffer.length > maxEcgBufferSize) {
        _ecgBuffer.removeRange(0, _ecgBuffer.length - maxEcgBufferSize);
      }
      if (!_liveEcgBufferController.isClosed) {
        _liveEcgBufferController.add(List.from(_ecgBuffer));
      }
      if (!_liveEcgBatchController.isClosed) {
        _liveEcgBatchController.add(batch);
      }

      _currentMetrics = _currentMetrics.copyWith(
        isLeadOff: batch.isLeadOff,
        isSaturated: batch.isSaturated,
        signalQuality: _sqiToPct(batch.signalQuality),
        timestamp: 'Just now',
      );
      if (!_metricsController.isClosed) {
        _metricsController.add(_currentMetrics);
      }

      if (_currentDevice != null) {
        _currentDevice = _currentDevice!.copyWith(
          isLeadOff: batch.isLeadOff,
          isSaturated: batch.isSaturated,
          signalQuality: _sqiToLabel(batch.signalQuality),
          negotiatedMtu: _bleService.negotiatedMtu,
          lastSyncTime: 'Just now',
        );
        if (!_deviceStateController.isClosed) {
          _deviceStateController.add(_currentDevice);
        }
      }

      _diagnostics = _diagnostics.copyWith(
        negotiatedMtu: _bleService.negotiatedMtu,
        totalEcgPackets: _diagnostics.totalEcgPackets + 1,
        totalEcgSamples: _diagnostics.totalEcgSamples + batch.samples.length,
        lastEcgSequence: batch.sequenceNumber,
        ecgSequenceGaps: seqGaps,
        ecgMissedPackets: missedPackets,
        lastPacketAt: batch.timestamp,
        lastDeviceTimestampMs: batch.deviceTimestampMs,
        ecgBufferLength: _ecgBuffer.length,
        lastEcgMin: batchMin,
        lastEcgMax: batchMax,
        isLeadOff: batch.isLeadOff,
        isSaturated: batch.isSaturated,
        signalQuality: batch.signalQuality,
        hasEcg: true,
      );
      _emitDiagnostics();
    }));

    // 8. Unified composite telemetry stream (19B10008 — no skin temperature)
    _subscriptions.add(_bleService.unifiedTelemetryStream.listen((packet) {
      _recordPacket();
      _unifiedPacketsThisSec++;
      _currentMetrics = _currentMetrics.copyWith(
        heartRate: packet.heartRate,
        clearHeartRate: packet.heartRate == null,
        hrv: packet.hrvRmssd,
        clearHrv: packet.hrvRmssd == null,
        spo2: packet.spo2,
        clearSpo2: packet.spo2 == null,
        activityLevel: packet.motion?.activityLevel,
        motionIndex: packet.motion?.motionIndex,
        ax: packet.motion?.ax,
        ay: packet.motion?.ay,
        az: packet.motion?.az,
        accelMagnitudeG: packet.motion?.magnitudeG,
        signalQuality: _sqiToPct(packet.signalQuality),
        isLeadOff: packet.isLeadOff,
        isSaturated: packet.isSaturated,
        timestamp: 'Just now',
      );
      if (!_metricsController.isClosed) {
        _metricsController.add(_currentMetrics);
      }

      if (_currentDevice != null) {
        _currentDevice = _currentDevice!.copyWith(
          batteryLevel: packet.battery,
          clearBatteryLevel: packet.battery == null,
          isLeadOff: packet.isLeadOff,
          isSaturated: packet.isSaturated,
          signalQuality: _sqiToLabel(packet.signalQuality),
          negotiatedMtu: _bleService.negotiatedMtu,
          lastSyncTime: 'Just now',
        );
        if (!_deviceStateController.isClosed) {
          _deviceStateController.add(_currentDevice);
        }
      }

      if (packet.ecgSamples != null && packet.ecgSamples!.isNotEmpty) {
        _ecgBuffer.addAll(packet.ecgSamples!);
        if (_ecgBuffer.length > maxEcgBufferSize) {
          _ecgBuffer.removeRange(0, _ecgBuffer.length - maxEcgBufferSize);
        }
        if (!_liveEcgBufferController.isClosed) {
          _liveEcgBufferController.add(List.from(_ecgBuffer));
        }
      }

      _diagnostics = _diagnostics.copyWith(
        totalUnifiedPackets: _diagnostics.totalUnifiedPackets + 1,
        lastPacketAt: packet.timestamp,
        lastDeviceTimestampMs: packet.deviceTimestampMs,
        isLeadOff: packet.isLeadOff,
        isSaturated: packet.isSaturated,
        signalQuality: packet.signalQuality,
        axMg: packet.motion?.axMg,
        ayMg: packet.motion?.ayMg,
        azMg: packet.motion?.azMg,
        accelMagnitudeMg: packet.motion?.magnitudeMg,
        motionIntensityMg: packet.motion?.motionIntensityMg,
        activityLevel: packet.motion?.activityLevel,
        hasHeartRate: packet.heartRate != null,
        hasHrv: packet.hrvRmssd != null,
        hasSpo2: packet.spo2 != null,
        hasBattery: packet.battery != null,
        hasMotion: packet.motion != null || _diagnostics.hasMotion,
      );
      _emitDiagnostics();
    }));
  }

  Future<void> startScan({Duration? timeout}) => _bleService.startScan(timeout: timeout);
  Future<void> stopScan() => _bleService.stopScan();

  void _resetCounters() {
    _ecgBuffer.clear();
    _ppgRedBuffer.clear();
    _ppgIrBuffer.clear();
    _ecgSeqTracker.resetForRebootOrSession();
    _sessionEpoch++;
    _lastHeartbeatUptimeS = null;
    _currentMetrics = HealthMetricsModel.empty();
    _ecgPacketsThisSec = 0;
    _ecgSamplesThisSec = 0;
    _motionPacketsThisSec = 0;
    _heartbeatPacketsThisSec = 0;
    _unifiedPacketsThisSec = 0;
    _diagnostics = const WearableDiagnostics();
  }

  Future<bool> connectDevice(String deviceId, {String? deviceName}) async {
    _resetCounters();
    final success = await _bleService.connect(deviceId, deviceName: deviceName);
    if (success) {
      _connectedAt ??= DateTime.now();
      _currentDevice = WearableDeviceModel(
        id: deviceId,
        name: deviceName ?? BleConstants.defaultDeviceName,
        model: 'ESP32-C3 SuperMini',
        macAddress: deviceId,
        batteryLevel: null, // Never fabricate battery; populated only if hardware reports 0..100
        isConnected: true,
        signalQuality: 'UNKNOWN',
        lastSyncTime: 'Just now',
        firmwareVersion: 'v1.1',
        negotiatedMtu: _bleService.negotiatedMtu,
      );
      _diagnostics = _diagnostics.copyWith(
        connectionStatus: _bleService.connectionStatus,
        negotiatedMtu: _bleService.negotiatedMtu,
      );
      if (!_deviceStateController.isClosed) {
        _deviceStateController.add(_currentDevice);
      }
      if (!_metricsController.isClosed) {
        _metricsController.add(_currentMetrics);
      }
      _emitDiagnostics();
    }
    return success;
  }

  Future<void> disconnectDevice() async {
    await _bleService.disconnect();
    _connectedAt = null;
    _resetCounters();
    if (_currentDevice != null) {
      _currentDevice = _currentDevice!.copyWith(
        isConnected: false,
        lastSyncTime: 'Offline',
        signalQuality: 'OFFLINE',
      );
      if (!_deviceStateController.isClosed) {
        _deviceStateController.add(_currentDevice);
      }
    }
    if (!_metricsController.isClosed) {
      _metricsController.add(_currentMetrics);
    }
    _emitDiagnostics();
  }

  void dispose() {
    _rateTimer?.cancel();
    for (final s in _subscriptions) {
      s.cancel();
    }
    _subscriptions.clear();
    _deviceStateController.close();
    _metricsController.close();
    _liveEcgBufferController.close();
    _liveEcgBatchController.close();
    _livePpgBatchController.close();
    _livePpgRedController.close();
    _livePpgIrController.close();
    _diagnosticsController.close();
  }
}
