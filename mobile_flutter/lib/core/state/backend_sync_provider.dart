import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../ble/ecg_signal_processor.dart';
import '../ble/ppg_signal_processor.dart';
import '../network/backend_api_client.dart';
import '../sync/offline_telemetry_queue.dart';
import '../sync/telemetry_sync_service.dart';
import 'app_mode_provider.dart';
import 'ble_provider.dart';

enum BackendReachabilityStatus {
  unconfigured,
  checking,
  connected,
  synchronizing,
  offlineQueued,
  authRequired,
}

class BackendSyncState {
  final String baseUrl;
  final bool isAuthenticated;
  final String? userName;
  final String? userEmail;
  final bool isBackendReachable;
  final BackendReachabilityStatus reachabilityStatus;
  final String? healthMessage;
  final bool isSyncing;
  final int pendingCount;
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
  final int uploadIntervalSeconds;
  final List<Map<String, dynamic>> recentStoredBatches;
  final Map<String, dynamic>? telemetrySummary;
  final AuthoritativeDerivedEcg? latestDerivedEcg;
  final AuthoritativeDerivedPpg? latestDerivedPpg;

  const BackendSyncState({
    this.baseUrl = '',
    this.isAuthenticated = false,
    this.userName,
    this.userEmail,
    this.isBackendReachable = false,
    this.reachabilityStatus = BackendReachabilityStatus.unconfigured,
    this.healthMessage,
    this.isSyncing = false,
    this.pendingCount = 0,
    this.otherScopePendingCount = 0,
    this.quarantinedCount = 0,
    this.quarantinedSamples = 0,
    this.uploadedBatches = 0,
    this.uploadedSamples = 0,
    this.droppedBatches = 0,
    this.droppedSamples = 0,
    this.historicalUploadedBatches = 0,
    this.historicalUploadedSamples = 0,
    this.historicalDroppedBatches = 0,
    this.historicalDroppedSamples = 0,
    this.legacyBackupPath,
    this.lastDropReason,
    this.lastSyncedAtIso,
    this.lastError,
    this.uploadIntervalSeconds = 5,
    this.recentStoredBatches = const [],
    this.telemetrySummary,
    this.latestDerivedEcg,
    this.latestDerivedPpg,
  });

  bool get isCloudHttps => baseUrl.trim().toLowerCase().startsWith('https://');

  String get reachabilityLabel => switch (reachabilityStatus) {
        BackendReachabilityStatus.checking =>
          isCloudHttps ? 'Waking / checking cloud server' : 'Checking connection',
        BackendReachabilityStatus.connected => isCloudHttps ? 'Connected (Cloud HTTPS)' : 'Connected',
        BackendReachabilityStatus.synchronizing => 'Synchronizing',
        BackendReachabilityStatus.offlineQueued => 'Offline — queued locally',
        BackendReachabilityStatus.authRequired => 'Authentication required',
        BackendReachabilityStatus.unconfigured => 'Server not configured',
      };

  BackendSyncState copyWith({
    String? baseUrl,
    bool? isAuthenticated,
    String? userName,
    String? userEmail,
    bool clearUser = false,
    bool? isBackendReachable,
    BackendReachabilityStatus? reachabilityStatus,
    String? healthMessage,
    bool? isSyncing,
    int? pendingCount,
    int? otherScopePendingCount,
    int? quarantinedCount,
    int? quarantinedSamples,
    int? uploadedBatches,
    int? uploadedSamples,
    int? droppedBatches,
    int? droppedSamples,
    int? historicalUploadedBatches,
    int? historicalUploadedSamples,
    int? historicalDroppedBatches,
    int? historicalDroppedSamples,
    String? legacyBackupPath,
    String? lastDropReason,
    String? lastSyncedAtIso,
    String? lastError,
    bool clearError = false,
    int? uploadIntervalSeconds,
    List<Map<String, dynamic>>? recentStoredBatches,
    Map<String, dynamic>? telemetrySummary,
    AuthoritativeDerivedEcg? latestDerivedEcg,
    AuthoritativeDerivedPpg? latestDerivedPpg,
  }) {
    return BackendSyncState(
      baseUrl: baseUrl ?? this.baseUrl,
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      userName: clearUser ? null : (userName ?? this.userName),
      userEmail: clearUser ? null : (userEmail ?? this.userEmail),
      isBackendReachable: isBackendReachable ?? this.isBackendReachable,
      reachabilityStatus: reachabilityStatus ?? this.reachabilityStatus,
      healthMessage: healthMessage ?? this.healthMessage,
      isSyncing: isSyncing ?? this.isSyncing,
      pendingCount: pendingCount ?? this.pendingCount,
      otherScopePendingCount: otherScopePendingCount ?? this.otherScopePendingCount,
      quarantinedCount: quarantinedCount ?? this.quarantinedCount,
      quarantinedSamples: quarantinedSamples ?? this.quarantinedSamples,
      uploadedBatches: uploadedBatches ?? this.uploadedBatches,
      uploadedSamples: uploadedSamples ?? this.uploadedSamples,
      droppedBatches: droppedBatches ?? this.droppedBatches,
      droppedSamples: droppedSamples ?? this.droppedSamples,
      historicalUploadedBatches: historicalUploadedBatches ?? this.historicalUploadedBatches,
      historicalUploadedSamples: historicalUploadedSamples ?? this.historicalUploadedSamples,
      historicalDroppedBatches: historicalDroppedBatches ?? this.historicalDroppedBatches,
      historicalDroppedSamples: historicalDroppedSamples ?? this.historicalDroppedSamples,
      legacyBackupPath: legacyBackupPath ?? this.legacyBackupPath,
      lastDropReason: lastDropReason ?? this.lastDropReason,
      lastSyncedAtIso: lastSyncedAtIso ?? this.lastSyncedAtIso,
      lastError: clearError ? null : (lastError ?? this.lastError),
      uploadIntervalSeconds: uploadIntervalSeconds ?? this.uploadIntervalSeconds,
      recentStoredBatches: recentStoredBatches ?? this.recentStoredBatches,
      telemetrySummary: telemetrySummary ?? this.telemetrySummary,
      latestDerivedEcg: latestDerivedEcg ?? this.latestDerivedEcg,
      latestDerivedPpg: latestDerivedPpg ?? this.latestDerivedPpg,
    );
  }
}

final backendApiClientProvider = Provider<BackendApiClient>((ref) {
  final client = BackendApiClient(
    config: const BackendConfig.cloudStaging(),
    retryBaseDelay: const Duration(milliseconds: 1200),
  );
  ref.onDispose(client.dispose);
  return client;
});

final offlineQueueProvider = Provider<OfflineTelemetryQueue>((ref) {
  return OfflineTelemetryQueue();
});

final telemetrySyncServiceProvider = Provider<TelemetrySyncService>((ref) {
  final repo = ref.watch(wearableRepositoryProvider);
  final client = ref.watch(backendApiClientProvider);
  final queue = ref.watch(offlineQueueProvider);
  final mode = ref.watch(appModeProvider);

  final service = TelemetrySyncService(
    wearableRepository: repo,
    apiClient: client,
    queue: queue,
    isWearableMode: mode.isWearable,
  );
  service.start();
  ref.onDispose(() {
    service.dispose();
  });
  return service;
});

class BackendSyncNotifier extends StateNotifier<BackendSyncState> {
  final BackendApiClient _client;
  final OfflineTelemetryQueue _queue;
  final TelemetrySyncService _syncService;
  StreamSubscription<SyncStatusSnapshot>? _sub;
  int _healthProbeSeq = 0;
  bool _disposed = false;

  BackendSyncNotifier(this._client, this._queue, this._syncService)
      : super(const BackendSyncState()) {
    _init();
  }

  Future<void> _init() async {
    await _queue.load();
    if (_disposed) return;

    if (_queue.savedBaseUrl.isNotEmpty) {
      try {
        _client.setBaseUrl(_queue.savedBaseUrl);
      } catch (_) {}
    } else if (_client.isConfigured) {
      _queue.savedBaseUrl = _client.config.baseUrl;
    }
    if ((_queue.savedToken ?? '').isNotEmpty) {
      _client.setToken(_queue.savedToken);
    }

    final hasUrl = _client.isConfigured;
    _emitScopeStateFromQueue(
      reachabilityStatus: hasUrl
          ? BackendReachabilityStatus.checking
          : BackendReachabilityStatus.unconfigured,
    );

    _sub = _syncService.statusStream.listen((snap) {
      if (_disposed) return;
      final hasUrlNow = _client.isConfigured;
      final isAuthNow = _client.hasToken;
      bool nextReachable = state.isBackendReachable;
      BackendReachabilityStatus nextStatus = state.reachabilityStatus;

      if (!hasUrlNow) {
        nextReachable = false;
        nextStatus = BackendReachabilityStatus.unconfigured;
      } else if (snap.isSyncing) {
        nextStatus = BackendReachabilityStatus.synchronizing;
      } else if (snap.lastErrorKind == ApiErrorKind.authentication) {
        _healthProbeSeq++;
        nextReachable = true;
        nextStatus = BackendReachabilityStatus.authRequired;
        if (_client.hasToken) {
          _client.setToken(null);
          _queue.savedToken = null;
          unawaited(_queue.saveMeta());
        }
      } else if (snap.lastUploadReachable == true) {
        // Newer live upload proved reachability; invalidate older in-flight health probes.
        _healthProbeSeq++;
        nextReachable = true;
        nextStatus = isAuthNow
            ? BackendReachabilityStatus.connected
            : BackendReachabilityStatus.authRequired;
      } else if (snap.lastUploadReachable == false) {
        _healthProbeSeq++;
        nextReachable = false;
        nextStatus = BackendReachabilityStatus.offlineQueued;
      }

      state = state.copyWith(
        isAuthenticated: isAuthNow && snap.lastErrorKind != ApiErrorKind.authentication,
        isBackendReachable: nextReachable,
        reachabilityStatus: nextStatus,
        healthMessage: nextStatus == BackendReachabilityStatus.connected &&
                (state.healthMessage == null || state.healthMessage!.isEmpty)
            ? 'Connected (live sync active)'
            : state.healthMessage,
        isSyncing: snap.isSyncing,
        pendingCount: snap.pendingCount,
        otherScopePendingCount: snap.otherScopePendingCount,
        quarantinedCount: snap.quarantinedCount,
        quarantinedSamples: snap.quarantinedSamples,
        uploadedBatches: snap.uploadedBatches,
        uploadedSamples: snap.uploadedSamples,
        droppedBatches: snap.droppedBatches,
        droppedSamples: snap.droppedSamples,
        historicalUploadedBatches: snap.historicalUploadedBatches,
        historicalUploadedSamples: snap.historicalUploadedSamples,
        historicalDroppedBatches: snap.historicalDroppedBatches,
        historicalDroppedSamples: snap.historicalDroppedSamples,
        legacyBackupPath: snap.legacyBackupPath,
        lastDropReason: snap.lastDropReason,
        lastSyncedAtIso: snap.lastSyncedAtIso,
        lastError: snap.lastError,
        clearError: snap.lastError == null,
        latestDerivedEcg: snap.latestDerivedEcg ?? state.latestDerivedEcg,
      );
    });

    if (hasUrl) {
      final healthy = await checkHealth();
      if (_disposed) return;
      if (healthy && _client.hasToken) {
        try {
          final me = await _client.getMe();
          if (_disposed) return;
          final uid = (me['user_id'] as num?)?.toInt();
          if (uid != null) {
            _queue.savedUserId = uid;
            _queue.savedUserEmail = me['email']?.toString() ?? _queue.savedUserEmail;
            _queue.savedUserName = me['name']?.toString() ?? _queue.savedUserName;
            await _queue.saveMeta();
            state = state.copyWith(
              isAuthenticated: true,
              userName: _queue.savedUserName,
              userEmail: _queue.savedUserEmail,
              reachabilityStatus: BackendReachabilityStatus.connected,
            );
          }
        } on ApiException catch (e) {
          if (_disposed) return;
          if (e.errorKind == ApiErrorKind.authentication || e.statusCode == 401) {
            await _handleSessionExpired(
              'Session expired or invalidated — sign in again to resume sync.',
            );
          }
        } catch (_) {
          // Transient errors stay fail-closed in TelemetrySyncService.flushQueue().
        }
      }
    }
  }

  Future<void> _handleSessionExpired(String message) async {
    _client.setToken(null);
    _queue.savedToken = null;
    await _queue.saveMeta();
    if (_disposed) return;
    state = state.copyWith(
      isAuthenticated: false,
      isBackendReachable: true,
      reachabilityStatus: BackendReachabilityStatus.authRequired,
      lastError: message,
    );
  }

  void _emitScopeStateFromQueue({
    BackendReachabilityStatus? reachabilityStatus,
    bool? isBackendReachable,
    bool clearError = false,
    bool clearUser = false,
    List<Map<String, dynamic>>? recentStoredBatches,
    Map<String, dynamic>? telemetrySummary,
  }) {
    final origin = OfflineTelemetryQueue.normalizeOrigin(_client.config.baseUrl);
    final uid = _queue.savedUserId;
    final email = _queue.savedUserEmail;
    final hasResolvedScope = origin.isNotEmpty && uid != null;
    final activePending = hasResolvedScope
        ? _queue.countPendingForScope(origin, uid, email: email)
        : 0;
    final otherScopePending =
        hasResolvedScope ? _queue.countOtherScopePending(origin, uid, email: email) : _queue.pendingCount;

    state = BackendSyncState(
      baseUrl: _client.config.baseUrl,
      isAuthenticated: _client.hasToken,
      userName: clearUser ? null : _queue.savedUserName,
      userEmail: clearUser ? null : _queue.savedUserEmail,
      isBackendReachable: isBackendReachable ?? state.isBackendReachable,
      reachabilityStatus: reachabilityStatus ?? state.reachabilityStatus,
      healthMessage: state.healthMessage,
      isSyncing: state.isSyncing,
      pendingCount: activePending,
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
      lastError: clearError ? null : state.lastError,
      uploadIntervalSeconds: _queue.uploadIntervalSeconds,
      recentStoredBatches: recentStoredBatches ?? state.recentStoredBatches,
      telemetrySummary: telemetrySummary ?? state.telemetrySummary,
      latestDerivedEcg: state.latestDerivedEcg,
      latestDerivedPpg: state.latestDerivedPpg,
    );
  }

  Future<bool> setBackendUrl(String rawUrl) async {
    _healthProbeSeq++;
    final prevOrigin = OfflineTelemetryQueue.normalizeOrigin(_client.config.baseUrl);
    try {
      _client.setBaseUrl(rawUrl);
      final nextOrigin = OfflineTelemetryQueue.normalizeOrigin(_client.config.baseUrl);
      final serverSwitched = prevOrigin.isNotEmpty && nextOrigin != prevOrigin;
      _queue.savedBaseUrl = _client.config.baseUrl;
      if (serverSwitched) {
        _client.setToken(null);
        _queue.savedToken = null;
        _queue.savedUserId = null;
        _queue.savedUserEmail = null;
        _queue.savedUserName = null;
      }
      await _queue.saveMeta();
      if (_disposed) return false;
      final hasUrl = _client.isConfigured;
      _emitScopeStateFromQueue(
        clearError: true,
        clearUser: serverSwitched,
        isBackendReachable: false,
        reachabilityStatus: hasUrl
            ? BackendReachabilityStatus.checking
            : BackendReachabilityStatus.unconfigured,
        recentStoredBatches: serverSwitched ? const [] : null,
        telemetrySummary: serverSwitched ? null : null,
      );
      return await checkHealth();
    } on ApiException catch (e) {
      if (!_disposed) {
        state = state.copyWith(
          lastError: e.message,
          isBackendReachable: false,
          reachabilityStatus: BackendReachabilityStatus.unconfigured,
          healthMessage: e.message,
        );
      }
      return false;
    }
  }

  Future<void> setUploadIntervalSeconds(int seconds) async {
    final clamped = seconds.clamp(2, 60);
    _queue.uploadIntervalSeconds = clamped;
    _syncService.setUploadIntervalSeconds(clamped);
    await _queue.saveMeta();
    if (!_disposed) {
      state = state.copyWith(uploadIntervalSeconds: clamped);
    }
  }

  Future<bool> checkHealth() async {
    if (!_client.isConfigured) {
      if (!_disposed) {
        state = state.copyWith(
          isBackendReachable: false,
          reachabilityStatus: BackendReachabilityStatus.unconfigured,
          healthMessage:
              'Enter Cloud URL (${BackendConfig.cloudStagingUrl}) or laptop LAN IPv4 URL.',
        );
      }
      return false;
    }

    final probeSeq = ++_healthProbeSeq;
    final probeUrl = _client.config.baseUrl;
    if (!_disposed) {
      state = state.copyWith(
        reachabilityStatus: BackendReachabilityStatus.checking,
        healthMessage: _client.config.isCloudHttps
            ? 'Checking cloud backend (Render Free cold start may take up to 50s)...'
            : 'Checking backend connection...',
      );
    }

    try {
      final res = await _client.checkHealth();
      if (_disposed || probeSeq != _healthProbeSeq || probeUrl != _client.config.baseUrl) {
        return state.isBackendReachable;
      }
      final ok = res['ok'] == true;
      state = state.copyWith(
        isBackendReachable: ok,
        reachabilityStatus: ok
            ? (_client.hasToken
                ? BackendReachabilityStatus.connected
                : BackendReachabilityStatus.authRequired)
            : BackendReachabilityStatus.offlineQueued,
        healthMessage:
            'Connected (protocol v${res['protocol_version'] ?? "1.1.0"} • ${res['telemetry_batches'] ?? 0} batches stored)',
        clearError: true,
      );
      return ok;
    } on ApiException catch (e) {
      if (_disposed || probeSeq != _healthProbeSeq || probeUrl != _client.config.baseUrl) {
        return state.isBackendReachable;
      }
      state = state.copyWith(
        isBackendReachable: false,
        reachabilityStatus: BackendReachabilityStatus.offlineQueued,
        healthMessage: e.message,
        lastError: e.message,
      );
      return false;
    }
  }

  Future<bool> login({required String email, required String password}) async {
    _healthProbeSeq++;
    try {
      final res = await _client.login(email: email, password: password);
      _queue.savedBaseUrl = _client.config.baseUrl;
      _queue.savedToken = res['token']?.toString();
      _queue.savedUserId = (res['user_id'] as num?)?.toInt();
      _queue.savedEmailOrEmpty(res['email']?.toString(), res['name']?.toString());
      await _queue.saveMeta();
      _emitScopeStateFromQueue(
        isBackendReachable: true,
        reachabilityStatus: BackendReachabilityStatus.connected,
        clearError: true,
        recentStoredBatches: const [],
        telemetrySummary: null,
      );
      await syncNow();
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(
        lastError: e.message,
        isBackendReachable: e.errorKind == ApiErrorKind.authentication,
        reachabilityStatus: e.errorKind == ApiErrorKind.authentication
            ? BackendReachabilityStatus.authRequired
            : BackendReachabilityStatus.offlineQueued,
      );
      return false;
    }
  }

  Future<bool> signup({
    required String email,
    required String name,
    required String password,
  }) async {
    _healthProbeSeq++;
    try {
      final res = await _client.signup(email: email, name: name, password: password);
      _queue.savedBaseUrl = _client.config.baseUrl;
      _queue.savedToken = res['token']?.toString();
      _queue.savedUserId = (res['user_id'] as num?)?.toInt();
      _queue.savedEmailOrEmpty(res['email']?.toString(), res['name']?.toString());
      await _queue.saveMeta();
      _emitScopeStateFromQueue(
        isBackendReachable: true,
        reachabilityStatus: BackendReachabilityStatus.connected,
        clearError: true,
        recentStoredBatches: const [],
        telemetrySummary: null,
      );
      await syncNow();
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(
        lastError: e.message,
        isBackendReachable: e.errorKind == ApiErrorKind.authentication,
        reachabilityStatus: e.errorKind == ApiErrorKind.authentication
            ? BackendReachabilityStatus.authRequired
            : BackendReachabilityStatus.offlineQueued,
      );
      return false;
    }
  }

  Future<void> logout() async {
    await _client.logout();
    _queue.savedToken = null;
    _queue.savedUserId = null;
    _queue.savedUserEmail = null;
    _queue.savedUserName = null;
    await _queue.saveMeta();
    _emitScopeStateFromQueue(
      clearUser: true,
      clearError: true,
      reachabilityStatus: _client.isConfigured
          ? (state.isBackendReachable
              ? BackendReachabilityStatus.authRequired
              : BackendReachabilityStatus.offlineQueued)
          : BackendReachabilityStatus.unconfigured,
      recentStoredBatches: const [],
    );
  }

  Future<void> syncNow() async {
    await _syncService.flushCurrentBufferAndSync();
    await fetchHistoryAndSummary();
  }

  Future<void> fetchHistoryAndSummary() async {
    if (!_client.isConfigured || !_client.hasToken) return;
    final probeSeq = ++_healthProbeSeq;
    final probeUrl = _client.config.baseUrl;
    try {
      final results = await Future.wait([
        _client.getRecentTelemetry(limit: 20),
        _client.getTelemetrySummary(),
        _client.getDerivedEcgMeasurements(limit: 8).catchError((_) => <String, dynamic>{}),
        _client.getDerivedPpgMeasurements(limit: 6).catchError((_) => <String, dynamic>{}),
      ]);
      if (_disposed || probeSeq != _healthProbeSeq || probeUrl != _client.config.baseUrl) {
        return;
      }
      final recentList = (results[0]['batches'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      AuthoritativeDerivedEcg? mergedDerived = state.latestDerivedEcg;
      final measList = (results[2]['measurements'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (measList.isNotEmpty) {
        final hrRow = measList.cast<Map<String, dynamic>?>().firstWhere(
              (m) => m?['measurement_type'] == 'heart_rate',
              orElse: () => null,
            );
        final hrvRow = measList.cast<Map<String, dynamic>?>().firstWhere(
              (m) => m?['measurement_type'] == 'hrv_rmssd',
              orElse: () => null,
            );
        final sqiRow = measList.cast<Map<String, dynamic>?>().firstWhere(
              (m) => m?['measurement_type'] == 'ecg_sqi',
              orElse: () => null,
            );
        mergedDerived = AuthoritativeDerivedEcg(
          sqi: (sqiRow?['signal_quality'] ?? hrRow?['signal_quality'] ?? mergedDerived?.sqi ?? 'UNKNOWN').toString().toUpperCase(),
          sqiScore: (sqiRow?['value'] as num?)?.toDouble() ?? mergedDerived?.sqiScore,
          heartRateBpm: (hrRow?['value'] as num?)?.round() ?? mergedDerived?.heartRateBpm,
          rejectionReason: (hrRow?['rejection_reason'] as String?) ?? mergedDerived?.rejectionReason,
          algorithmVersion: (hrRow?['algorithm_version'] ?? mergedDerived?.algorithmVersion ?? 'pan_tompkins_250hz_v1.0.0').toString(),
          hrvRmssdMs: (hrvRow?['value'] as num?)?.toDouble() ?? mergedDerived?.hrvRmssdMs,
          hrvSdnnMs: (hrvRow?['secondary_value'] as num?)?.toDouble() ?? mergedDerived?.hrvSdnnMs,
          hrvWindowClass: (hrvRow?['window_type'] as String?) ?? mergedDerived?.hrvWindowClass,
          hrvDurationSeconds: (hrvRow?['window_duration_s'] as num?)?.toDouble() ?? mergedDerived?.hrvDurationSeconds,
          hrvRejectionReason: (hrvRow?['rejection_reason'] as String?) ?? mergedDerived?.hrvRejectionReason,
          sessionId: (hrRow?['session_id'] as String?) ?? (hrvRow?['session_id'] as String?) ?? mergedDerived?.sessionId,
        );
      }
      AuthoritativeDerivedPpg? mergedPpg = state.latestDerivedPpg;
      final ppgList = (results[3]['measurements'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (ppgList.isNotEmpty) {
        final prRow = ppgList.cast<Map<String, dynamic>?>().firstWhere(
              (m) => m?['measurement_type'] == 'pulse_rate',
              orElse: () => null,
            );
        final spRow = ppgList.cast<Map<String, dynamic>?>().firstWhere(
              (m) => m?['measurement_type'] == 'spo2_experimental',
              orElse: () => null,
            );
        final sqRow = ppgList.cast<Map<String, dynamic>?>().firstWhere(
              (m) => m?['measurement_type'] == 'ppg_sqi',
              orElse: () => null,
            );
        mergedPpg = AuthoritativeDerivedPpg(
          sqi: (sqRow?['signal_quality'] ?? prRow?['signal_quality'] ?? 'UNKNOWN').toString().toUpperCase(),
          sqiScore: (sqRow?['value'] as num?)?.toDouble(),
          fingerDetected: (prRow?['value'] as num?) != null || spRow?['value'] != null,
          pulseRateBpm: (prRow?['value'] as num?)?.round(),
          perfusionIndexPct: (sqRow?['secondary_value'] as num?)?.toDouble(),
          ratioOfRatiosR: (spRow?['secondary_value'] as num?)?.toDouble(),
          experimentalSpo2Pct: (spRow?['value'] as num?)?.toDouble(),
          calibrationStatus: (spRow?['calibration_status'] ?? 'UNCALIBRATED_EXPERIMENTAL').toString(),
          rejectionReason: (prRow?['rejection_reason'] as String?) ?? (spRow?['rejection_reason'] as String?),
          algorithmVersion: (prRow?['algorithm_version'] ?? 'ppg_spo2_r_v1.0.0').toString(),
        );
      }
      state = state.copyWith(
        recentStoredBatches: recentList,
        telemetrySummary: results[1],
        latestDerivedEcg: mergedDerived,
        latestDerivedPpg: mergedPpg,
        isBackendReachable: true,
        reachabilityStatus: BackendReachabilityStatus.connected,
        clearError: true,
      );
    } on ApiException catch (e) {
      if (_disposed || probeSeq != _healthProbeSeq || probeUrl != _client.config.baseUrl) {
        return;
      }
      if (e.errorKind == ApiErrorKind.authentication || e.statusCode == 401) {
        await _handleSessionExpired('Session expired — sign in again to resume sync.');
        return;
      }
      state = state.copyWith(
        lastError: e.message,
        isBackendReachable: false,
        reachabilityStatus: BackendReachabilityStatus.offlineQueued,
      );
    }
  }

  Future<int?> applyRetention({double maxAgeDays = 30.0}) async {
    if (!_client.isConfigured || !_client.hasToken) return null;
    try {
      final res = await _client.applyRetention(maxAgeDays: maxAgeDays);
      await fetchHistoryAndSummary();
      return (res['deleted_batches'] as num?)?.toInt() ?? 0;
    } on ApiException catch (e) {
      state = state.copyWith(lastError: e.message);
      return null;
    }
  }

  Future<int?> deleteAllTelemetry() async {
    if (!_client.isConfigured || !_client.hasToken) return null;
    try {
      final res = await _client.deleteAllTelemetry();
      await fetchHistoryAndSummary();
      return (res['deleted_batches'] as num?)?.toInt() ?? 0;
    } on ApiException catch (e) {
      state = state.copyWith(lastError: e.message);
      return null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _healthProbeSeq++;
    _sub?.cancel();
    super.dispose();
  }
}

extension _QueueUserHelper on OfflineTelemetryQueue {
  void savedEmailOrEmpty(String? email, String? name) {
    savedUserEmail = email;
    savedUserName = name;
  }
}

final backendSyncProvider =
    StateNotifierProvider<BackendSyncNotifier, BackendSyncState>((ref) {
  final client = ref.watch(backendApiClientProvider);
  final queue = ref.watch(offlineQueueProvider);
  final syncService = ref.watch(telemetrySyncServiceProvider);
  return BackendSyncNotifier(client, queue, syncService);
});
