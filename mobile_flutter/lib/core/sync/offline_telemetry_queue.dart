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

/// Per-(serverOrigin, userId) telemetry upload & drop counters so historical local
/// tests never bleed into cloud staging or other user/server diagnostics.
class ScopedUploadStats {
  int uploadedBatches;
  int uploadedSamples;
  int droppedBatches;
  int droppedSamples;
  String? lastDropReason;
  String? lastSyncedAtIso;

  ScopedUploadStats({
    this.uploadedBatches = 0,
    this.uploadedSamples = 0,
    this.droppedBatches = 0,
    this.droppedSamples = 0,
    this.lastDropReason,
    this.lastSyncedAtIso,
  });

  Map<String, dynamic> toJson() => {
        'uploadedBatches': uploadedBatches,
        'uploadedSamples': uploadedSamples,
        'droppedBatches': droppedBatches,
        'droppedSamples': droppedSamples,
        if (lastDropReason != null) 'lastDropReason': lastDropReason,
        if (lastSyncedAtIso != null) 'lastSyncedAtIso': lastSyncedAtIso,
      };

  factory ScopedUploadStats.fromJson(Map<String, dynamic> raw) => ScopedUploadStats(
        uploadedBatches: (raw['uploadedBatches'] as num?)?.toInt() ?? 0,
        uploadedSamples: (raw['uploadedSamples'] as num?)?.toInt() ?? 0,
        droppedBatches: (raw['droppedBatches'] as num?)?.toInt() ?? 0,
        droppedSamples: (raw['droppedSamples'] as num?)?.toInt() ?? 0,
        lastDropReason: raw['lastDropReason']?.toString(),
        lastSyncedAtIso: raw['lastSyncedAtIso']?.toString(),
      );
}

/// Persistent FIFO queue backed by atomic JSON file writes in Android internal
/// files directory (or injected test directory), with isolated legacy quarantine,
/// lossless backup export, and per-(server, user) upload counters.
class OfflineTelemetryQueue {
  static const _storageChannel = MethodChannel('com.example.mobile_flutter/storage');
  static const int currentMetaSchemaVersion = 2;

  final int maxQueueBatches;
  final Directory? overrideDir;

  final List<TelemetryBatchPayload> _pending = [];
  final List<TelemetryBatchPayload> _quarantined = [];
  final Map<String, ScopedUploadStats> _scopedStats = {};

  int metaSchemaVersion = currentMetaSchemaVersion;
  int historicalUploadedBatches = 0;
  int historicalUploadedSamples = 0;
  int historicalDroppedBatches = 0;
  int historicalDroppedSamples = 0;
  String? historicalLastSyncedAtIso;
  String? legacyBackupFilePath;

  String savedBaseUrl = '';
  String? savedToken;
  int? savedUserId;
  String? savedUserEmail;
  String? savedUserName;
  int uploadIntervalSeconds = 5;

  Directory? _resolvedDir;
  bool _loaded = false;
  final Map<String, Future<void>> _writeChains = {};
  int _writeSeq = 0;

  OfflineTelemetryQueue({
    this.maxQueueBatches = 360, // ~30 min @ 5s/batch per active scope
    this.overrideDir,
  });

  static String normalizeOrigin(String? rawUrl) {
    final clean = (rawUrl ?? '').trim();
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

  static String scopeKey(String? origin, int? userId) {
    final norm = normalizeOrigin(origin);
    return '$norm|${userId?.toString() ?? 'anon'}';
  }

  static bool isUnattributedBatch(TelemetryBatchPayload batch) {
    return normalizeOrigin(batch.ownerBackendUrl).isEmpty || batch.ownerUserId == null;
  }

  String get currentScopeKey => scopeKey(savedBaseUrl, savedUserId);

  ScopedUploadStats _statsForKey(String key) =>
      _scopedStats.putIfAbsent(key, () => ScopedUploadStats());

  ScopedUploadStats get _currentStats => _scopedStats[currentScopeKey] ?? ScopedUploadStats();

  int get uploadedBatches => _currentStats.uploadedBatches;
  int get uploadedSamples => _currentStats.uploadedSamples;
  int get droppedBatches => _currentStats.droppedBatches;
  int get droppedSamples => _currentStats.droppedSamples;
  String? get lastDropReason => _currentStats.lastDropReason;
  String? get lastSyncedAtIso => _currentStats.lastSyncedAtIso;

  List<TelemetryBatchPayload> get pendingBatches => List.unmodifiable(_pending);
  List<TelemetryBatchPayload> get quarantinedBatches => List.unmodifiable(_quarantined);
  int get pendingCount => _pending.length;
  int get quarantinedCount => _quarantined.length;
  int get quarantinedSamples => _quarantined.fold<int>(0, (sum, b) => sum + b.sampleCount);
  bool get hasUnattributedPending => _pending.any(isUnattributedBatch);

  int countPendingForScope(String origin, int? userId, {String? email}) {
    final normOrigin = normalizeOrigin(origin);
    final normEmail = (email ?? '').trim().toLowerCase();
    return _pending
        .where((b) => _matchesScope(b, origin: normOrigin, userId: userId, email: normEmail))
        .length;
  }

  int countOtherScopePending(String origin, int? userId, {String? email}) {
    final normOrigin = normalizeOrigin(origin);
    final normEmail = (email ?? '').trim().toLowerCase();
    return _pending
        .where((b) =>
            !isUnattributedBatch(b) &&
            !_matchesScope(b, origin: normOrigin, userId: userId, email: normEmail))
        .length;
  }

  static bool _matchesScope(
    TelemetryBatchPayload batch, {
    required String origin,
    required int? userId,
    String email = '',
  }) {
    if (origin.isEmpty || userId == null) return false;
    final bOrigin = normalizeOrigin(batch.ownerBackendUrl);
    if (bOrigin != origin || batch.ownerUserId != userId) return false;
    final bEmail = (batch.ownerUserEmail ?? '').trim().toLowerCase();
    if (email.isNotEmpty && bEmail.isNotEmpty && bEmail != email) return false;
    return true;
  }

  TelemetryBatchPayload? peekNextForScope({
    required String origin,
    required int? userId,
    String? email,
  }) {
    final normOrigin = normalizeOrigin(origin);
    final normEmail = (email ?? '').trim().toLowerCase();
    for (final b in _pending) {
      if (_matchesScope(b, origin: normOrigin, userId: userId, email: normEmail)) {
        return b;
      }
    }
    return null;
  }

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

  Future<File> _quarantineFile() async {
    final dir = await _getDir();
    return File('${dir.path}/quarantined_legacy_queue_v1.json');
  }

  Future<File> _legacyBackupFile() async {
    final dir = await _getDir();
    return File('${dir.path}/legacy_telemetry_backup_v1.json');
  }

  Future<File> _metaFile() async {
    final dir = await _getDir();
    return File('${dir.path}/sync_meta_v1.json');
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;

    bool hasPriorAppMeta = false;
    bool migratedFromV1 = false;

    try {
      final mf = await _metaFile();
      if (await mf.exists()) {
        final raw = jsonDecode(await mf.readAsString());
        if (raw is Map<String, dynamic>) {
          final loadedVer = (raw['metaSchemaVersion'] as num?)?.toInt() ?? 1;
          savedBaseUrl = (raw['baseUrl'] ?? '').toString();
          savedToken = raw['token']?.toString();
          savedUserId = (raw['userId'] as num?)?.toInt();
          savedUserEmail = raw['userEmail']?.toString();
          savedUserName = raw['userName']?.toString();
          uploadIntervalSeconds = (raw['uploadIntervalSeconds'] as num?)?.toInt() ?? 5;
          legacyBackupFilePath = raw['legacyBackupFilePath']?.toString();

          final rawScopes = raw['scopedStats'];
          if (rawScopes is Map) {
            for (final entry in rawScopes.entries) {
              if (entry.value is Map) {
                _scopedStats[entry.key.toString()] =
                    ScopedUploadStats.fromJson(Map<String, dynamic>.from(entry.value as Map));
              }
            }
          }

          if (loadedVer < currentMetaSchemaVersion) {
            migratedFromV1 = true;
            historicalUploadedBatches = (raw['uploadedBatches'] as num?)?.toInt() ?? 0;
            historicalUploadedSamples = (raw['uploadedSamples'] as num?)?.toInt() ?? 0;
            historicalDroppedBatches = (raw['droppedBatches'] as num?)?.toInt() ?? 0;
            historicalDroppedSamples = (raw['droppedSamples'] as num?)?.toInt() ?? 0;
            historicalLastSyncedAtIso = raw['lastSyncedAtIso']?.toString();

            // Preserve anonymous unscoped test totals ONLY when no server/user was configured yet
            if (savedBaseUrl.isEmpty &&
                savedUserId == null &&
                (historicalUploadedBatches > 0 || historicalDroppedBatches > 0)) {
              _scopedStats[scopeKey('', null)] = ScopedUploadStats(
                uploadedBatches: historicalUploadedBatches,
                uploadedSamples: historicalUploadedSamples,
                droppedBatches: historicalDroppedBatches,
                droppedSamples: historicalDroppedSamples,
                lastDropReason: raw['lastDropReason']?.toString(),
                lastSyncedAtIso: historicalLastSyncedAtIso,
              );
              historicalUploadedBatches = 0;
              historicalUploadedSamples = 0;
              historicalDroppedBatches = 0;
              historicalDroppedSamples = 0;
              historicalLastSyncedAtIso = null;
            }
            hasPriorAppMeta = savedBaseUrl.isNotEmpty ||
                savedUserId != null ||
                historicalUploadedBatches > 0 ||
                historicalDroppedBatches > 0;
          } else {
            historicalUploadedBatches = (raw['historicalUploadedBatches'] as num?)?.toInt() ?? 0;
            historicalUploadedSamples = (raw['historicalUploadedSamples'] as num?)?.toInt() ?? 0;
            historicalDroppedBatches = (raw['historicalDroppedBatches'] as num?)?.toInt() ?? 0;
            historicalDroppedSamples = (raw['historicalDroppedSamples'] as num?)?.toInt() ?? 0;
            historicalLastSyncedAtIso = raw['historicalLastSyncedAtIso']?.toString();
            hasPriorAppMeta = savedBaseUrl.isNotEmpty || savedUserId != null;
          }
        }
      }
    } catch (_) {}

    try {
      final qtf = await _quarantineFile();
      if (await qtf.exists()) {
        final raw = jsonDecode(await qtf.readAsString());
        if (raw is List) {
          _quarantined.clear();
          for (final item in raw) {
            if (item is Map<String, dynamic>) {
              _quarantined.add(TelemetryBatchPayload.fromStorageJson(item));
            }
          }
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

    if (hasPriorAppMeta && hasUnattributedPending) {
      await quarantineUnattributedBatches();
    } else if (migratedFromV1) {
      await saveMeta();
    }
  }

  /// Losslessly exports any unattributed batches to `legacy_telemetry_backup_v1.json`,
  /// moves them into `quarantined_legacy_queue_v1.json`, and removes them from
  /// the active upload queue so they never block cloud sync or trigger eviction.
  Future<int> quarantineUnattributedBatches() async {
    await load();
    final legacyItems = _pending.where(isUnattributedBatch).toList();
    if (legacyItems.isEmpty) return 0;

    final seenIds = _quarantined.map((b) => b.batchId).toSet();
    final seenSeqs = _quarantined.map((b) => '${b.sessionId}|${b.sequenceNumber}').toSet();
    for (final b in legacyItems) {
      final seqKey = '${b.sessionId}|${b.sequenceNumber}';
      if (!seenIds.contains(b.batchId) && !seenSeqs.contains(seqKey)) {
        _quarantined.add(b);
        seenIds.add(b.batchId);
        seenSeqs.add(seqKey);
      }
    }
    _pending.removeWhere(isUnattributedBatch);

    await exportQuarantinedLegacyBackup();
    await _saveQuarantine();
    await _saveQueue();
    await saveMeta();
    return legacyItems.length;
  }

  /// Exports a durable, non-destructive JSON backup of all quarantined batches
  /// and historical upload/drop counters without overwriting earlier backup items.
  Future<File> exportQuarantinedLegacyBackup() async {
    await load();
    final bf = await _legacyBackupFile();
    final existingById = <String, Map<String, dynamic>>{};
    if (await bf.exists()) {
      try {
        final raw = jsonDecode(await bf.readAsString());
        if (raw is Map<String, dynamic> && raw['batches'] is List) {
          for (final item in raw['batches'] as List) {
            if (item is Map && item['batchId'] != null) {
              existingById[item['batchId'].toString()] = Map<String, dynamic>.from(item);
            }
          }
        }
      } catch (_) {}
    }
    for (final b in _quarantined) {
      existingById[b.batchId] = b.toStorageJson();
    }
    final payload = {
      'backupSchemaVersion': 1,
      'exportedAtIso': DateTime.now().toUtc().toIso8601String(),
      'quarantinedCount': existingById.length,
      'historicalCounters': {
        'uploadedBatches': historicalUploadedBatches,
        'uploadedSamples': historicalUploadedSamples,
        'droppedBatches': historicalDroppedBatches,
        'droppedSamples': historicalDroppedSamples,
        'lastSyncedAtIso': historicalLastSyncedAtIso,
      },
      'batches': existingById.values.toList(),
    };
    await _atomicWrite(bf, jsonEncode(payload));
    legacyBackupFilePath = bf.path;
    return bf;
  }

  Future<void> _atomicWrite(File target, String content) {
    final key = target.path;
    final prev = _writeChains[key] ?? Future<void>.value();
    final next = prev.catchError((_) {}).then((_) async {
      final tmp = File('${target.path}.${++_writeSeq}.tmp');
      try {
        await tmp.writeAsString(content, flush: true);
        if (await target.exists()) {
          await target.delete();
        }
        await tmp.rename(target.path);
      } finally {
        if (await tmp.exists()) {
          try {
            await tmp.delete();
          } catch (_) {}
        }
      }
    });
    _writeChains[key] = next;
    return next;
  }

  /// Waits for any serialized in-flight file writes to finish cleanly.
  Future<void> flushPendingWrites() async {
    final pending = _writeChains.values.toList();
    if (pending.isEmpty) return;
    await Future.wait(pending.map((f) => f.catchError((_) {})));
  }

  Future<void> saveMeta() async {
    final mf = await _metaFile();
    await _atomicWrite(
      mf,
      jsonEncode({
        'metaSchemaVersion': currentMetaSchemaVersion,
        'baseUrl': savedBaseUrl,
        'token': savedToken,
        'userId': savedUserId,
        'userEmail': savedUserEmail,
        'userName': savedUserName,
        'uploadIntervalSeconds': uploadIntervalSeconds,
        'legacyBackupFilePath': legacyBackupFilePath,
        'historicalUploadedBatches': historicalUploadedBatches,
        'historicalUploadedSamples': historicalUploadedSamples,
        'historicalDroppedBatches': historicalDroppedBatches,
        'historicalDroppedSamples': historicalDroppedSamples,
        'historicalLastSyncedAtIso': historicalLastSyncedAtIso,
        'scopedStats': _scopedStats.map((k, v) => MapEntry(k, v.toJson())),
      }),
    );
  }

  Future<void> _saveQueue() async {
    final qf = await _queueFile();
    final serialized = jsonEncode(_pending.map((b) => b.toStorageJson()).toList());
    await _atomicWrite(qf, serialized);
  }

  Future<void> _saveQuarantine() async {
    final qtf = await _quarantineFile();
    final serialized = jsonEncode(_quarantined.map((b) => b.toStorageJson()).toList());
    await _atomicWrite(qtf, serialized);
  }

  /// Adds a batch to the persistent queue (or quarantines unattributed batches if
  /// [quarantineIfUnattributed] is true), deduplicating by batchId or
  /// (sessionId, sequenceNumber) and isolating FIFO capacity per (server, user) scope.
  Future<bool> enqueue(
    TelemetryBatchPayload batch, {
    bool quarantineIfUnattributed = false,
  }) async {
    await load();
    final isDupPending = _pending.any(
      (b) =>
          b.batchId == batch.batchId ||
          (b.sessionId == batch.sessionId &&
              b.sequenceNumber == batch.sequenceNumber &&
              scopeKey(b.ownerBackendUrl, b.ownerUserId) ==
                  scopeKey(batch.ownerBackendUrl, batch.ownerUserId)),
    );
    final isDupQuarantined = _quarantined.any(
      (b) =>
          b.batchId == batch.batchId ||
          (b.sessionId == batch.sessionId && b.sequenceNumber == batch.sequenceNumber),
    );
    if (isDupPending || isDupQuarantined) return false;

    if (quarantineIfUnattributed && isUnattributedBatch(batch)) {
      _quarantined.add(batch);
      await exportQuarantinedLegacyBackup();
      await _saveQuarantine();
      await saveMeta();
      return true;
    }

    final batchScope = scopeKey(batch.ownerBackendUrl, batch.ownerUserId);
    final stats = _statsForKey(batchScope);
    bool dropped = false;
    while (_pending.where((b) => scopeKey(b.ownerBackendUrl, b.ownerUserId) == batchScope).length >=
        maxQueueBatches) {
      final evictIdx =
          _pending.indexWhere((b) => scopeKey(b.ownerBackendUrl, b.ownerUserId) == batchScope);
      if (evictIdx < 0) break;
      final evicted = _pending.removeAt(evictIdx);
      stats.droppedBatches += 1;
      stats.droppedSamples += evicted.sampleCount;
      stats.lastDropReason =
          'Local queue capacity ($maxQueueBatches batches) exceeded; evicted batch #${evicted.sequenceNumber}.';
      dropped = true;
    }

    _pending.add(batch);
    await _saveQueue();
    if (dropped) {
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
    final batchScope = scopeKey(removed.ownerBackendUrl, removed.ownerUserId);
    final stats = _statsForKey(batchScope);
    stats.uploadedBatches += 1;
    stats.uploadedSamples += removed.sampleCount;
    stats.lastSyncedAtIso = DateTime.now().toUtc().toIso8601String();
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
