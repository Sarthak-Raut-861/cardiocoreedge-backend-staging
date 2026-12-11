import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';

/// Serialized 5-second telemetry batch adhering to FastAPI schema v1.1.0.
class TelemetryBatchPayload {
  final String schemaVersion;
  final String batchId;
  final String deviceId;
  final String? deviceName;
  final String sessionId;
  final int sequenceNumber;
  final double startTimestamp;
  final double endTimestamp;
  final double? deviceTimestamp;
  final double mobileReceivedTimestamp;
  final String signalQuality;
  final List<double> ecgSamples;
  final String ecgUnit;
  final double ecgSampleRate;
  final int sampleCount;
  final int packetCount;
  final bool isUrgent;
  final bool isLeadOff;
  final bool isSaturated;
  final Map<String, bool> sensorAvailability;
  final String? firmwareVersion;
  final int? negotiatedMtu;
  final int? deviceUptimeSeconds;
  final bool deviceRebootDetected;
  final List<int> ecgSequenceNumbers;
  final int ecgSequenceGaps;
  final int? motionAxMg;
  final int? motionAyMg;
  final int? motionAzMg;
  final int? accelMagnitudeMg;
  final double? motionIndex;
  final String? activityLevel;
  final int retryCount;
  final String? ownerBackendUrl;
  final int? ownerUserId;
  final String? ownerUserEmail;

  const TelemetryBatchPayload({
    this.schemaVersion = '1.1.0',
    required this.batchId,
    required this.deviceId,
    this.deviceName,
    required this.sessionId,
    required this.sequenceNumber,
    required this.startTimestamp,
    required this.endTimestamp,
    this.deviceTimestamp,
    required this.mobileReceivedTimestamp,
    required this.signalQuality,
    required this.ecgSamples,
    this.ecgUnit = 'adc_counts',
    this.ecgSampleRate = 250.0,
    required this.sampleCount,
    required this.packetCount,
    this.isUrgent = false,
    this.isLeadOff = false,
    this.isSaturated = false,
    required this.sensorAvailability,
    this.firmwareVersion,
    this.negotiatedMtu,
    this.deviceUptimeSeconds,
    this.deviceRebootDetected = false,
    this.ecgSequenceNumbers = const [],
    this.ecgSequenceGaps = 0,
    this.motionAxMg,
    this.motionAyMg,
    this.motionAzMg,
    this.accelMagnitudeMg,
    this.motionIndex,
    this.activityLevel,
    this.retryCount = 0,
    this.ownerBackendUrl,
    this.ownerUserId,
    this.ownerUserEmail,
  });

  TelemetryBatchPayload copyWith({int? retryCount}) {
    return TelemetryBatchPayload(
      schemaVersion: schemaVersion,
      batchId: batchId,
      deviceId: deviceId,
      deviceName: deviceName,
      sessionId: sessionId,
      sequenceNumber: sequenceNumber,
      startTimestamp: startTimestamp,
      endTimestamp: endTimestamp,
      deviceTimestamp: deviceTimestamp,
      mobileReceivedTimestamp: mobileReceivedTimestamp,
      signalQuality: signalQuality,
      ecgSamples: ecgSamples,
      ecgUnit: ecgUnit,
      ecgSampleRate: ecgSampleRate,
      sampleCount: sampleCount,
      packetCount: packetCount,
      isUrgent: isUrgent,
      isLeadOff: isLeadOff,
      isSaturated: isSaturated,
      sensorAvailability: sensorAvailability,
      firmwareVersion: firmwareVersion,
      negotiatedMtu: negotiatedMtu,
      deviceUptimeSeconds: deviceUptimeSeconds,
      deviceRebootDetected: deviceRebootDetected,
      ecgSequenceNumbers: ecgSequenceNumbers,
      ecgSequenceGaps: ecgSequenceGaps,
      motionAxMg: motionAxMg,
      motionAyMg: motionAyMg,
      motionAzMg: motionAzMg,
      accelMagnitudeMg: accelMagnitudeMg,
      motionIndex: motionIndex,
      activityLevel: activityLevel,
      retryCount: retryCount ?? this.retryCount,
      ownerBackendUrl: ownerBackendUrl,
      ownerUserId: ownerUserId,
      ownerUserEmail: ownerUserEmail,
    );
  }

  /// Exact JSON body expected by POST /api/telemetry/batch.
  Map<String, dynamic> toApiJson() {
    final hasMotion = motionAxMg != null || motionIndex != null || activityLevel != null;
    return {
      'schemaVersion': schemaVersion,
      'batchId': batchId,
      'deviceId': deviceId,
      if (deviceName != null) 'deviceName': deviceName,
      'sessionId': sessionId,
      'sequenceNumber': sequenceNumber,
      'startTimestamp': startTimestamp,
      'endTimestamp': endTimestamp,
      if (deviceTimestamp != null) 'deviceTimestamp': deviceTimestamp,
      'mobileReceivedTimestamp': mobileReceivedTimestamp,
      'signalQuality': signalQuality,
      'ecgSamples': ecgSamples,
      'ecgUnit': ecgUnit,
      'ecgSampleRate': ecgSampleRate,
      'sampleCount': sampleCount,
      'packetCount': packetCount,
      'isUrgent': isUrgent,
      'isLeadOff': isLeadOff,
      'isSaturated': isSaturated,
      'sensorAvailability': sensorAvailability,
      if (firmwareVersion != null) 'firmwareVersion': firmwareVersion,
      if (negotiatedMtu != null) 'negotiatedMtu': negotiatedMtu,
      if (deviceUptimeSeconds != null) 'deviceUptimeSeconds': deviceUptimeSeconds,
      'deviceRebootDetected': deviceRebootDetected,
      'ecgSequenceNumbers': ecgSequenceNumbers,
      'ecgSequenceGaps': ecgSequenceGaps,
      if (hasMotion)
        'motion': {
          if (activityLevel != null) 'activityLevel': activityLevel,
          if (motionIndex != null) 'motionIndex': motionIndex,
          if (motionAxMg != null) 'axMg': motionAxMg,
          if (motionAyMg != null) 'ayMg': motionAyMg,
          if (motionAzMg != null) 'azMg': motionAzMg,
          if (accelMagnitudeMg != null) 'accelMagnitudeMg': accelMagnitudeMg,
          'unit': 'mg',
        },
    };
  }

  Map<String, dynamic> toStorageJson() => {
        ...toApiJson(),
        'retryCount': retryCount,
        if (ownerBackendUrl != null) 'ownerBackendUrl': ownerBackendUrl,
        if (ownerUserId != null) 'ownerUserId': ownerUserId,
        if (ownerUserEmail != null) 'ownerUserEmail': ownerUserEmail,
      };

  factory TelemetryBatchPayload.fromStorageJson(Map<String, dynamic> j) {
    final m = j['motion'] is Map ? Map<String, dynamic>.from(j['motion'] as Map) : null;
    final availRaw = j['sensorAvailability'] is Map
        ? Map<String, dynamic>.from(j['sensorAvailability'] as Map)
        : <String, dynamic>{};
    return TelemetryBatchPayload(
      schemaVersion: (j['schemaVersion'] ?? '1.1.0').toString(),
      batchId: (j['batchId'] ?? '').toString(),
      deviceId: (j['deviceId'] ?? '').toString(),
      deviceName: j['deviceName']?.toString(),
      sessionId: (j['sessionId'] ?? '').toString(),
      sequenceNumber: (j['sequenceNumber'] as num?)?.toInt() ?? 0,
      startTimestamp: (j['startTimestamp'] as num?)?.toDouble() ?? 0.0,
      endTimestamp: (j['endTimestamp'] as num?)?.toDouble() ?? 0.0,
      deviceTimestamp: (j['deviceTimestamp'] as num?)?.toDouble(),
      mobileReceivedTimestamp: (j['mobileReceivedTimestamp'] as num?)?.toDouble() ?? 0.0,
      signalQuality: (j['signalQuality'] ?? 'UNKNOWN').toString(),
      ecgSamples: (j['ecgSamples'] as List? ?? const [])
          .map((e) => (e as num).toDouble())
          .toList(),
      ecgUnit: (j['ecgUnit'] ?? 'adc_counts').toString(),
      ecgSampleRate: (j['ecgSampleRate'] as num?)?.toDouble() ?? 250.0,
      sampleCount: (j['sampleCount'] as num?)?.toInt() ?? 0,
      packetCount: (j['packetCount'] as num?)?.toInt() ?? 0,
      isUrgent: j['isUrgent'] == true,
      isLeadOff: j['isLeadOff'] == true,
      isSaturated: j['isSaturated'] == true,
      sensorAvailability: availRaw.map((k, v) => MapEntry(k, v == true)),
      firmwareVersion: j['firmwareVersion']?.toString(),
      negotiatedMtu: (j['negotiatedMtu'] as num?)?.toInt(),
      deviceUptimeSeconds: (j['deviceUptimeSeconds'] as num?)?.toInt(),
      deviceRebootDetected: j['deviceRebootDetected'] == true,
      ecgSequenceNumbers: (j['ecgSequenceNumbers'] as List? ?? const [])
          .map((e) => (e as num).toInt())
          .toList(),
      ecgSequenceGaps: (j['ecgSequenceGaps'] as num?)?.toInt() ?? 0,
      motionAxMg: (m?['axMg'] as num?)?.toInt(),
      motionAyMg: (m?['ayMg'] as num?)?.toInt(),
      motionAzMg: (m?['azMg'] as num?)?.toInt(),
      accelMagnitudeMg: (m?['accelMagnitudeMg'] as num?)?.toInt(),
      motionIndex: (m?['motionIndex'] as num?)?.toDouble(),
      activityLevel: m?['activityLevel']?.toString(),
      retryCount: (j['retryCount'] as num?)?.toInt() ?? 0,
      ownerBackendUrl: j['ownerBackendUrl']?.toString(),
      ownerUserId: (j['ownerUserId'] as num?)?.toInt(),
      ownerUserEmail: j['ownerUserEmail']?.toString(),
    );
  }
}

/// Persistent FIFO queue backed by atomic JSON file writes in Android internal
/// files directory (or injected test directory).
class OfflineTelemetryQueue {
  static const _storageChannel = MethodChannel('com.example.mobile_flutter/storage');

  final int maxQueueBatches;
  final Directory? overrideDir;

  final List<TelemetryBatchPayload> _pending = [];
  int uploadedBatches = 0;
  int uploadedSamples = 0;
  int droppedBatches = 0;
  int droppedSamples = 0;
  String? lastDropReason;
  String? lastSyncedAtIso;
  String savedBaseUrl = '';
  String? savedToken;
  int? savedUserId;
  String? savedUserEmail;
  String? savedUserName;
  int uploadIntervalSeconds = 5;

  Directory? _resolvedDir;
  bool _loaded = false;

  OfflineTelemetryQueue({
    this.maxQueueBatches = 360, // ~30 min @ 5s/batch
    this.overrideDir,
  });

  List<TelemetryBatchPayload> get pendingBatches => List.unmodifiable(_pending);
  int get pendingCount => _pending.length;

  Future<Directory> _getDir() async {
    if (_resolvedDir != null) return _resolvedDir!;
    if (overrideDir != null) {
      if (!await overrideDir!.exists()) {
        await overrideDir!.create(recursive: true);
      }
      _resolvedDir = overrideDir;
      return _resolvedDir!;
    }
    try {
      final path = await _storageChannel.invokeMethod<String>('getFilesDir');
      if (path != null && path.isNotEmpty) {
        final d = Directory(path);
        if (!await d.exists()) await d.create(recursive: true);
        _resolvedDir = d;
        return d;
      }
    } catch (_) {
      // Fallback for desktop / unit test runtime
    }
    final fallback = Directory('${Directory.systemTemp.path}/cardiocore_sync');
    if (!await fallback.exists()) await fallback.create(recursive: true);
    _resolvedDir = fallback;
    return fallback;
  }

  Future<File> _queueFile() async {
    final dir = await _getDir();
    return File('${dir.path}/telemetry_queue_v1.json');
  }

  Future<File> _metaFile() async {
    final dir = await _getDir();
    return File('${dir.path}/sync_meta_v1.json');
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;

    try {
      final mf = await _metaFile();
      if (await mf.exists()) {
        final raw = jsonDecode(await mf.readAsString());
        if (raw is Map<String, dynamic>) {
          savedBaseUrl = (raw['baseUrl'] ?? '').toString();
          savedToken = raw['token']?.toString();
          savedUserId = (raw['userId'] as num?)?.toInt();
          savedUserEmail = raw['userEmail']?.toString();
          savedUserName = raw['userName']?.toString();
          uploadedBatches = (raw['uploadedBatches'] as num?)?.toInt() ?? 0;
          uploadedSamples = (raw['uploadedSamples'] as num?)?.toInt() ?? 0;
          droppedBatches = (raw['droppedBatches'] as num?)?.toInt() ?? 0;
          droppedSamples = (raw['droppedSamples'] as num?)?.toInt() ?? 0;
          lastDropReason = raw['lastDropReason']?.toString();
          lastSyncedAtIso = raw['lastSyncedAtIso']?.toString();
          uploadIntervalSeconds = (raw['uploadIntervalSeconds'] as num?)?.toInt() ?? 5;
        }
      }
    } catch (_) {}

    try {
      final qf = await _queueFile();
      if (await qf.exists()) {
        final raw = jsonDecode(await qf.readAsString());
        if (raw is List) {
          _pending.clear();
          for (final item in raw) {
            if (item is Map<String, dynamic>) {
              _pending.add(TelemetryBatchPayload.fromStorageJson(item));
            }
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _atomicWrite(File target, String content) async {
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    if (await target.exists()) {
      await target.delete();
    }
    await tmp.rename(target.path);
  }

  Future<void> saveMeta() async {
    final mf = await _metaFile();
    await _atomicWrite(
      mf,
      jsonEncode({
        'baseUrl': savedBaseUrl,
        'token': savedToken,
        'userId': savedUserId,
        'userEmail': savedUserEmail,
        'userName': savedUserName,
        'uploadedBatches': uploadedBatches,
        'uploadedSamples': uploadedSamples,
        'droppedBatches': droppedBatches,
        'droppedSamples': droppedSamples,
        'lastDropReason': lastDropReason,
        'lastSyncedAtIso': lastSyncedAtIso,
        'uploadIntervalSeconds': uploadIntervalSeconds,
      }),
    );
  }

  Future<void> _saveQueue() async {
    final qf = await _queueFile();
    final serialized = jsonEncode(_pending.map((b) => b.toStorageJson()).toList());
    await _atomicWrite(qf, serialized);
  }

  /// Adds a batch to the persistent queue, deduplicating by batchId or
  /// (sessionId, sequenceNumber), and evicting oldest batches explicitly if full.
  Future<bool> enqueue(TelemetryBatchPayload batch) async {
    await load();
    final isDup = _pending.any(
      (b) =>
          b.batchId == batch.batchId ||
          (b.sessionId == batch.sessionId && b.sequenceNumber == batch.sequenceNumber),
    );
    if (isDup) return false;

    while (_pending.length >= maxQueueBatches) {
      final evicted = _pending.removeAt(0);
      droppedBatches += 1;
      droppedSamples += evicted.sampleCount;
      lastDropReason =
          'Local queue capacity ($maxQueueBatches batches) exceeded; evicted batch #${evicted.sequenceNumber}.';
    }

    _pending.add(batch);
    await _saveQueue();
    if (droppedBatches > 0) {
      await saveMeta();
    }
    return true;
  }

  TelemetryBatchPayload? peekHead() => _pending.isNotEmpty ? _pending.first : null;

  Future<void> markUploaded(String batchId) async {
    await load();
    final idx = _pending.indexWhere((b) => b.batchId == batchId);
    if (idx < 0) return;
    final removed = _pending.removeAt(idx);
    uploadedBatches += 1;
    uploadedSamples += removed.sampleCount;
    lastSyncedAtIso = DateTime.now().toUtc().toIso8601String();
    await _saveQueue();
    await saveMeta();
  }

  Future<void> incrementRetry(String batchId) async {
    await load();
    final idx = _pending.indexWhere((b) => b.batchId == batchId);
    if (idx < 0) return;
    _pending[idx] = _pending[idx].copyWith(retryCount: _pending[idx].retryCount + 1);
    await _saveQueue();
  }

  Future<void> clearPending() async {
    await load();
    _pending.clear();
    await _saveQueue();
  }
}
