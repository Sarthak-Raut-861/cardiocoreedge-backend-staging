// ignore_for_file: prefer_initializing_formals
import 'dart:async';
import '../ble/ble_constants.dart';
import '../ble/ble_models.dart';
import '../ble/ecg_sequence_tracker.dart';
import '../ble/ecg_signal_processor.dart';
import '../ble/wearable_repository.dart';
import '../network/backend_api_client.dart';
import 'offline_telemetry_queue.dart';

class SyncStatusSnapshot {
  final bool isWearableMode;
  final bool isSyncing;
  final int pendingCount;
  final int activePendingCount;
  final int otherScopePendingCount;
  final int quarantinedCount;
  final int quarantinedSamples;
  final int uploadedBatches;
  final int uploadedSamples;
  final int droppedBatches;
  final int droppedSamples;
  final int historicalUploadedBatches;
  final int historicalUploadedSamples;
  final int historicalDroppedBatches;
  final int historicalDroppedSamples;
  final String? legacyBackupPath;
  final String? lastDropReason;
  final String? lastSyncedAtIso;
  final String? lastError;
  final int consecutiveFailures;
  final String activeSessionId;
  final int bufferedSamples;
  final bool? lastUploadReachable;
  final ApiErrorKind? lastErrorKind;
  final AuthoritativeDerivedEcg? latestDerivedEcg;

  const SyncStatusSnapshot({
    required this.isWearableMode,
    required this.isSyncing,
    required this.pendingCount,
    this.activePendingCount = 0,
    this.otherScopePendingCount = 0,
    this.quarantinedCount = 0,
    this.quarantinedSamples = 0,
    required this.uploadedBatches,
    required this.uploadedSamples,
    required this.droppedBatches,
    required this.droppedSamples,
    this.historicalUploadedBatches = 0,
    this.historicalUploadedSamples = 0,
    this.historicalDroppedBatches = 0,
    this.historicalDroppedSamples = 0,
    this.legacyBackupPath,
    this.lastDropReason,
    this.lastSyncedAtIso,
    this.lastError,
    this.consecutiveFailures = 0,
    required this.activeSessionId,
    this.bufferedSamples = 0,
    this.lastUploadReachable,
    this.lastErrorKind,
    this.latestDerivedEcg,
  });
}

/// Non-blocking Wearable -> Offline Queue -> FastAPI telemetry synchronization pipeline.
/// Runs strictly in Wearable Mode; never ingests simulated Demo Mode streams.
class TelemetrySyncService {
  final WearableRepository _wearableRepo;
  final BackendApiClient _apiClient;
  final OfflineTelemetryQueue _queue;

  bool _isWearableMode;
  int _uploadIntervalSeconds;
  String _sessionId;
  int _nextSequence = 0;

  // Working 5-second accumulator
  final List<double> _ecgBuffer = [];
  final List<int> _gattSeqs = [];
  int _ecgGapsInBatch = 0;
  final EcgSequenceTracker _ecgSeqTracker = EcgSequenceTracker();
  int _seqEpoch = 0;
  bool _isLeadOff = false;
  bool _isSaturated = false;
  BleSignalQuality _worstSqi = BleSignalQuality.unknown;
  String _ecgUnit = 'adc_counts';
  double _sampleRate = 250.0;
  double? _batchStartUtc;
  double? _latestDeviceTimestampS;
  int? _lastEcgDeviceTsMs;
  int? _lastMotionDeviceTsMs;
  int? _lastHeartbeatDeviceTsMs;
  int? _lastUnifiedDeviceTsMs;
  bool _rebootDetectedInBatch = false;
  int? _latestUptimeS;
  String? _firmwareVersion;
  BleMotion? _latestMotion;
  Map<String, bool> _sensorAvailability = const {
    'ecg': false,
    'motion': false,
    'hr': false,
    'hrv': false,
    'spo2': false,
    'battery': false,
    'skin_temp': false,
  };

  bool _isFlushingQueue = false;
  int _consecutiveFailures = 0;
  String? _lastError;
  bool? _lastUploadReachable;
  ApiErrorKind? _lastErrorKind;
  AuthoritativeDerivedEcg? _latestDerivedEcg;

  Timer? _batchTimer;
  Timer? _retryTimer;
  final List<StreamSubscription> _subs = [];
  final _statusController = StreamController<SyncStatusSnapshot>.broadcast();

  TelemetrySyncService({
    required WearableRepository wearableRepository,
    required BackendApiClient apiClient,
    required OfflineTelemetryQueue queue,
    bool isWearableMode = false,
    int uploadIntervalSeconds = 5,
  })  : _wearableRepo = wearableRepository,
        _apiClient = apiClient,
        _queue = queue,
        _isWearableMode = isWearableMode,
        _uploadIntervalSeconds = uploadIntervalSeconds.clamp(2, 60),
        _sessionId = _newSessionId();

  static String _newSessionId() {
    final ts = DateTime.now().toUtc().millisecondsSinceEpoch.toRadixString(36);
    return 'esp32c3-$ts';
  }

  Stream<SyncStatusSnapshot> get statusStream => _statusController.stream;
  String get activeSessionId => _sessionId;
  int get bufferedSamplesCount => _ecgBuffer.length;

  String _activeOrigin() {
    final fromClient = _normalizeBackendOrigin(_apiClient.config.baseUrl);
    if (fromClient.isNotEmpty) return fromClient;
    return _normalizeBackendOrigin(_queue.savedBaseUrl);
  }

  SyncStatusSnapshot snapshot() {
    final origin = _activeOrigin();
    final uid = _queue.savedUserId;
    final email = _queue.savedUserEmail;
    final hasResolvedScope = origin.isNotEmpty && uid != null;
    final activePending = hasResolvedScope
        ? _queue.countPendingForScope(origin, uid, email: email)
        : _queue.pendingCount;
    final otherScopePending =
        hasResolvedScope ? _queue.countOtherScopePending(origin, uid, email: email) : 0;

    return SyncStatusSnapshot(
      isWearableMode: _isWearableMode,
      isSyncing: _isFlushingQueue,
      pendingCount: activePending,
      activePendingCount: activePending,
      otherScopePendingCount: otherScopePending,
      quarantinedCount: _queue.quarantinedCount,
      quarantinedSamples: _queue.quarantinedSamples,
      uploadedBatches: _queue.uploadedBatches,
      uploadedSamples: _queue.uploadedSamples,
      droppedBatches: _queue.droppedBatches,
      droppedSamples: _queue.droppedSamples,
      historicalUploadedBatches: _queue.historicalUploadedBatches,
      historicalUploadedSamples: _queue.historicalUploadedSamples,
      historicalDroppedBatches: _queue.historicalDroppedBatches,
      historicalDroppedSamples: _queue.historicalDroppedSamples,
      legacyBackupPath: _queue.legacyBackupFilePath,
      lastDropReason: _queue.lastDropReason,
      lastSyncedAtIso: _queue.lastSyncedAtIso,
      lastError: _lastError,
      consecutiveFailures: _consecutiveFailures,
      activeSessionId: _sessionId,
      bufferedSamples: _ecgBuffer.length,
      lastUploadReachable: _lastUploadReachable,
      lastErrorKind: _lastErrorKind,
      latestDerivedEcg: _latestDerivedEcg,
    );
  }

  void _emitStatus() {
    if (!_statusController.isClosed) {
      _statusController.add(snapshot());
    }
  }

  Future<void> start() async {
    await _queue.load();
    if (_queue.savedBaseUrl.isNotEmpty && !_apiClient.isConfigured) {
      try {
        _apiClient.setBaseUrl(_queue.savedBaseUrl);
      } catch (_) {}
    } else if (_queue.savedBaseUrl.isEmpty && _apiClient.isConfigured) {
      _queue.savedBaseUrl = _apiClient.config.baseUrl;
    }
    if ((_queue.savedToken ?? '').isNotEmpty && !_apiClient.hasToken) {
      _apiClient.setToken(_queue.savedToken);
    }
    _uploadIntervalSeconds = _queue.uploadIntervalSeconds.clamp(2, 60);

    _listenStreams();
    _restartBatchTimer();
    _emitStatus();
  }

  void setWearableMode(bool enabled) {
    if (_isWearableMode == enabled) return;
    _isWearableMode = enabled;
    _resetWorkingAccumulator();
    _ecgSeqTracker.resetForRebootOrSession();
    _seqEpoch++;
    _lastEcgDeviceTsMs = null;
    _lastMotionDeviceTsMs = null;
    _lastHeartbeatDeviceTsMs = null;
    _lastUnifiedDeviceTsMs = null;
    _latestUptimeS = null;
    if (enabled) {
      _sessionId = _newSessionId();
      _nextSequence = 0;
    }
    _emitStatus();
  }

  void setUploadIntervalSeconds(int seconds) {
    _uploadIntervalSeconds = seconds.clamp(2, 60);
    _restartBatchTimer();
  }

  void _restartBatchTimer() {
    _batchTimer?.cancel();
    _batchTimer = Timer.periodic(
      Duration(seconds: _uploadIntervalSeconds),
      (_) => flushCurrentBufferAndSync(),
    );
  }

  void _listenStreams() {
    _subs.add(_wearableRepo.liveEcgBatchStream.listen(_onEcgBatch));
    _subs.add(_wearableRepo.bleService.motionStream.listen(_onMotion));
    _subs.add(_wearableRepo.bleService.heartbeatStream.listen(_onHeartbeat));
    _subs.add(_wearableRepo.bleService.unifiedTelemetryStream.listen(_onUnified));
    _subs.add(_wearableRepo.connectionStatusStream.listen((status) {
      if (status == BleConnectionStatus.disconnected) {
        _ecgSeqTracker.resetForRebootOrSession();
        _seqEpoch++;
        _lastEcgDeviceTsMs = null;
        _lastMotionDeviceTsMs = null;
        flushCurrentBufferAndSync();
      }
    }));
  }

  /// Checks per-stream timestamp rewind (>1s backward jump, ignoring 49.7-day uint32 rollover).
  bool _isSameStreamClockRewind(int? prevMs, int currentMs) {
    if (prevMs == null) return false;
    final isUint32Wrap = prevMs > 0xFFFF0000 && currentMs < 60000;
    if (isUint32Wrap) return false;
    return currentMs + 1000 < prevMs;
  }

  void _confirmDeviceReboot() {
    _rebootDetectedInBatch = true;
    _ecgSeqTracker.resetForRebootOrSession();
    _seqEpoch++;
  }

  void _onEcgBatch(BleEcgBatch batch) {
    if (!_isWearableMode) return; // Keep Demo Mode strictly isolated

    final devTsMs = batch.deviceTimestampMs;
    if (devTsMs != null) {
      if (_isSameStreamClockRewind(_lastEcgDeviceTsMs, devTsMs)) {
        _confirmDeviceReboot();
      }
      _lastEcgDeviceTsMs = devTsMs;
      _latestDeviceTimestampS = devTsMs / 1000.0;
    }

    final eval = _ecgSeqTracker.evaluate(
      batch,
      deviceId: _wearableRepo.currentDevice?.id ?? 'CardioCore-C3',
      characteristicId: BleConstants.ecgStreamCharUuid,
      epoch: _seqEpoch,
    );
    if (!eval.accepted) {
      // Duplicate or delayed out-of-order packet: do not append to waveform/upload queue.
      return;
    }

    final nowUtc = DateTime.now().toUtc().millisecondsSinceEpoch / 1000.0;
    _batchStartUtc ??= nowUtc;

    _ecgUnit = batch.unit == BleEcgUnit.adcCounts ? 'adc_counts' : 'normalized';
    _sampleRate = batch.sampleRate.toDouble();
    _ecgBuffer.addAll(batch.samples);
    _gattSeqs.add(batch.sequenceNumber);
    _ecgGapsInBatch += eval.gapCountAdded;

    if (batch.isLeadOff) _isLeadOff = true;
    if (batch.isSaturated) {
      _isSaturated = true;
      _worstSqi = BleSignalQuality.poor;
    } else if (_worstSqi != BleSignalQuality.poor) {
      _worstSqi = batch.signalQuality;
    }

    _sensorAvailability = {
      ..._sensorAvailability,
      'ecg': true,
    };

    // Safety cap: flush immediately if >2000 samples (~8 seconds) accumulate
    if (_ecgBuffer.length >= 2000) {
      flushCurrentBufferAndSync();
    }
  }

  void _onMotion(BleMotion motion) {
    if (!_isWearableMode) return;
    final nowUtc = DateTime.now().toUtc().millisecondsSinceEpoch / 1000.0;
    _batchStartUtc ??= nowUtc;
    final devTsMs = motion.deviceTimestampMs;
    if (devTsMs != null) {
      // Independent motion clock tracking; never triggers reboot against buffered ECG timestamps.
      if (_isSameStreamClockRewind(_lastMotionDeviceTsMs, devTsMs)) {
        _lastMotionDeviceTsMs = devTsMs;
      } else {
        _lastMotionDeviceTsMs = devTsMs;
      }
      _latestDeviceTimestampS = devTsMs / 1000.0;
    }
    _latestMotion = motion;
    _sensorAvailability = {
      ..._sensorAvailability,
      'motion': true,
    };
  }

  void _onHeartbeat(BleHeartbeat hb) {
    if (!_isWearableMode) return;
    _firmwareVersion = hb.firmwareVersion;
    final uptimeRewound = _latestUptimeS != null && hb.uptimeSeconds < _latestUptimeS!;
    final hbClockRewound = _isSameStreamClockRewind(_lastHeartbeatDeviceTsMs, hb.timestampMs);
    if (uptimeRewound || hbClockRewound) {
      _confirmDeviceReboot();
    }
    _lastHeartbeatDeviceTsMs = hb.timestampMs;
    _latestDeviceTimestampS = hb.timestampMs / 1000.0;
    _latestUptimeS = hb.uptimeSeconds;
    _sensorAvailability = {
      'ecg': hb.isEcgActive,
      'motion': hb.isImuActive,
      'hr': false, // Deferred to Phase E
      'hrv': false, // Deferred to Phase E
      'spo2': hb.isSpo2Active,
      'battery': hb.isBatteryActive && hb.batteryPct != null,
      'skin_temp': false, // Permanently removed
    };
  }

  void _onUnified(BleTelemetryPacket packet) {
    if (!_isWearableMode) return;
    final devTsMs = packet.deviceTimestampMs;
    if (devTsMs != null) {
      if (_isSameStreamClockRewind(_lastUnifiedDeviceTsMs, devTsMs)) {
        _confirmDeviceReboot();
      }
      _lastUnifiedDeviceTsMs = devTsMs;
      _latestDeviceTimestampS = devTsMs / 1000.0;
    }
  }

  String _sqiToWireString(BleSignalQuality sqi) {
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

  void _resetWorkingAccumulator() {
    _ecgBuffer.clear();
    _gattSeqs.clear();
    _ecgGapsInBatch = 0;
    _isLeadOff = false;
    _isSaturated = false;
    _worstSqi = BleSignalQuality.unknown;
    _batchStartUtc = null;
    _rebootDetectedInBatch = false;
  }

  static String _normalizeBackendOrigin(String rawUrl) {
    final clean = rawUrl.trim();
    if (clean.isEmpty) return '';
    try {
      final uri = Uri.parse(clean);
      if (uri.hasScheme && uri.host.isNotEmpty) {
        final portPart = uri.hasPort ? ':${uri.port}' : '';
        return '${uri.scheme.toLowerCase()}://${uri.host.toLowerCase()}$portPart';
      }
    } catch (_) {}
    return clean.replaceAll(RegExp(r'/+$'), '').toLowerCase();
  }

  /// Seals the current window into a persistent queue batch and flushes async.
  Future<void> flushCurrentBufferAndSync() async {
    if (!_isWearableMode) return;

    final hasData = _ecgBuffer.isNotEmpty || _latestMotion != null;
    if (hasData) {
      final nowUtc = DateTime.now().toUtc().millisecondsSinceEpoch / 1000.0;
      final startUtc = _batchStartUtc ?? nowUtc;
      final endUtc = nowUtc >= startUtc ? nowUtc : startUtc;
      final seq = ++_nextSequence;
      final dev = _wearableRepo.currentDevice;
      final deviceId = dev?.id ?? 'CardioCore-C3';
      final sqiStr = _isSaturated
          ? 'POOR'
          : (_ecgBuffer.isNotEmpty ? _sqiToWireString(_worstSqi) : 'UNKNOWN');

      final ownerOrigin = _activeOrigin();
      final ownerUserId = _queue.savedUserId;
      final isAttributed = ownerOrigin.isNotEmpty && ownerUserId != null;

      final batch = TelemetryBatchPayload(
        schemaVersion: '1.1.0',
        batchId: '${_sessionId}_seq_$seq',
        deviceId: deviceId,
        deviceName: dev?.name ?? 'CardioCore-C3',
        sessionId: _sessionId,
        sequenceNumber: seq,
        startTimestamp: startUtc,
        endTimestamp: endUtc,
        deviceTimestamp: _latestDeviceTimestampS,
        mobileReceivedTimestamp: nowUtc,
        signalQuality: sqiStr,
        ecgSamples: List<double>.from(_ecgBuffer),
        ecgUnit: _ecgUnit,
        ecgSampleRate: _sampleRate,
        sampleCount: _ecgBuffer.length,
        packetCount: _gattSeqs.isNotEmpty ? _gattSeqs.length : 1,
        isLeadOff: _isLeadOff,
        isSaturated: _isSaturated,
        sensorAvailability: Map<String, bool>.from(_sensorAvailability),
        firmwareVersion: _firmwareVersion ?? dev?.firmwareVersion,
        negotiatedMtu: dev?.negotiatedMtu ?? _wearableRepo.bleService.negotiatedMtu,
        deviceUptimeSeconds: _latestUptimeS,
        deviceRebootDetected: _rebootDetectedInBatch,
        ecgSequenceNumbers: List<int>.from(_gattSeqs),
        ecgSequenceGaps: _ecgGapsInBatch,
        motionAxMg: _latestMotion?.axMg,
        motionAyMg: _latestMotion?.ayMg,
        motionAzMg: _latestMotion?.azMg,
        accelMagnitudeMg: _latestMotion?.magnitudeMg,
        motionIndex: _latestMotion?.motionIndex,
        activityLevel: _latestMotion?.activityLevel,
        ownerBackendUrl: ownerOrigin,
        ownerUserId: ownerUserId,
        ownerUserEmail: (_queue.savedUserEmail ?? '').isNotEmpty ? _queue.savedUserEmail : null,
      );

      _resetWorkingAccumulator();
      _latestMotion = null;
      await _queue.enqueue(batch, quarantineIfUnattributed: !isAttributed);
      _emitStatus();
    }

    await flushQueue();
  }

  Future<bool> flushQueue() async {
    await _queue.load();
    if (_isFlushingQueue) {
      return false;
    }

    final currentOrigin = _activeOrigin();
    final currentUserId = _queue.savedUserId;
    final currentEmail = (_queue.savedUserEmail ?? '').trim().toLowerCase();

    if (!_apiClient.isConfigured || !_apiClient.hasToken || currentOrigin.isEmpty || currentUserId == null) {
      if (_queue.pendingCount > 0 && currentOrigin.isNotEmpty && currentUserId == null) {
        _lastError =
            'Ownership guard: active server or immutable account identity is unresolved; sign in to resume uploads.';
        _emitStatus();
      }
      return false;
    }

    if (_queue.savedBaseUrl != currentOrigin) {
      _queue.savedBaseUrl = currentOrigin;
    }

    _isFlushingQueue = true;
    _emitStatus();

    try {
      // Quarantine any unattributed legacy entries so they cannot block cloud uploads
      // or consume active queue capacity, while keeping lossless JSON backup intact.
      final quarantinedNow = await _queue.quarantineUnattributedBatches();

      int uploadedThisFlush = 0;
      while (true) {
        final next = _queue.peekNextForScope(
          origin: currentOrigin,
          userId: currentUserId,
          email: currentEmail,
        );
        if (next == null) break;

        try {
          final ack = await _apiClient.uploadTelemetryBatch(next.toApiJson(), maxAttempts: 2);
          await _queue.markUploaded(next.batchId);
          uploadedThisFlush += 1;
          final derivedRaw = ack['derivedEcg'];
          if (derivedRaw is Map) {
            _latestDerivedEcg = AuthoritativeDerivedEcg.fromAckJson(
              Map<String, dynamic>.from(derivedRaw),
              sessionId: next.sessionId,
            );
          }
          _consecutiveFailures = 0;
          _lastError = null;
          _lastUploadReachable = true;
          _lastErrorKind = null;
          _emitStatus();
        } on ApiException catch (e) {
          await _queue.incrementRetry(next.batchId);
          _consecutiveFailures += 1;
          _lastError = e.message;
          _lastErrorKind = e.errorKind;
          _lastUploadReachable = (e.statusCode == 401 || e.statusCode == 403);

          if (e.statusCode == 401) {
            _lastError = 'Session expired — sign in again to resume uploads.';
            _emitStatus();
            return false;
          }
          _scheduleRetry();
          _emitStatus();
          return false;
        }
      }

      if (uploadedThisFlush == 0) {
        final otherScope =
            _queue.countOtherScopePending(currentOrigin, currentUserId, email: currentEmail);
        if (otherScope > 0) {
          _lastError =
              'Scope guard: holding $otherScope pending batch(es) owned by another server/account (zero cross-scope upload).';
          _emitStatus();
          return false;
        }
        if (quarantinedNow > 0) {
          _lastError =
              'Legacy unattributed batch moved to quarantine (${_queue.quarantinedCount} quarantined; never assigned to active account).';
          _emitStatus();
          return false;
        }
      }
      return true;
    } finally {
      _isFlushingQueue = false;
      _emitStatus();
    }
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    final backoffSec = (_consecutiveFailures <= 0)
        ? 2
        : (2 * (1 << (_consecutiveFailures - 1).clamp(0, 5))).clamp(2, 60);
    _retryTimer = Timer(Duration(seconds: backoffSec), () {
      flushQueue();
    });
  }

  Future<void> dispose() async {
    _batchTimer?.cancel();
    _retryTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await _statusController.close();
  }
}
