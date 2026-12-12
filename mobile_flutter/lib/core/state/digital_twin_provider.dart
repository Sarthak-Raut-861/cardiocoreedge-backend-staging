import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/health_models.dart';
import '../network/backend_api_client.dart';
import 'app_mode_provider.dart';
import 'backend_sync_provider.dart';

class DigitalTwinState {
  final bool isDemo;
  final DigitalTwinModel? twin;
  final List<InsightModel> insights;
  final bool isCalibrating;
  final int calibrationProgress; // 0 - 100
  final String selectedScenario;
  final bool isSimulating;
  final bool isLoadingRemote;
  final String lastSyncedAt;
  final String sufficiencyStatus; // INSUFFICIENT_DATA | PARTIAL_HARDWARE_ONLY | READY
  final String sufficiencyReason;
  final bool capableOfBiomarkers;
  final List<String> measuredChannels;
  final List<String> unavailableChannels;
  final Map<String, Map<String, dynamic>> baselineChannels;
  final Map<String, dynamic> factorProvenance;
  final Map<String, dynamic> phaseHIntelligence;
  final int warmupRequired;
  final String? error;

  const DigitalTwinState({
    this.isDemo = true,
    required this.twin,
    required this.insights,
    this.isCalibrating = false,
    this.calibrationProgress = 100,
    this.selectedScenario = 'stable',
    this.isSimulating = false,
    this.isLoadingRemote = false,
    this.lastSyncedAt = 'Just now',
    this.sufficiencyStatus = 'READY',
    this.sufficiencyReason = '',
    this.capableOfBiomarkers = true,
    this.measuredChannels = const [],
    this.unavailableChannels = const [],
    this.baselineChannels = const {},
    this.factorProvenance = const {
      'total_factors': 72,
      'active_factors': 70,
      'retired_factors': 2,
      'retired_ids': ['F34', 'F35'],
    },
    this.phaseHIntelligence = const {},
    this.warmupRequired = 14,
    this.error,
  });

  DigitalTwinState copyWith({
    bool? isDemo,
    DigitalTwinModel? twin,
    bool clearTwin = false,
    List<InsightModel>? insights,
    bool? isCalibrating,
    int? calibrationProgress,
    String? selectedScenario,
    bool? isSimulating,
    bool? isLoadingRemote,
    String? lastSyncedAt,
    String? sufficiencyStatus,
    String? sufficiencyReason,
    bool? capableOfBiomarkers,
    List<String>? measuredChannels,
    List<String>? unavailableChannels,
    Map<String, Map<String, dynamic>>? baselineChannels,
    Map<String, dynamic>? factorProvenance,
    Map<String, dynamic>? phaseHIntelligence,
    int? warmupRequired,
    String? error,
    bool clearError = false,
  }) {
    return DigitalTwinState(
      isDemo: isDemo ?? this.isDemo,
      twin: clearTwin ? null : (twin ?? this.twin),
      insights: insights ?? this.insights,
      isCalibrating: isCalibrating ?? this.isCalibrating,
      calibrationProgress: calibrationProgress ?? this.calibrationProgress,
      selectedScenario: selectedScenario ?? this.selectedScenario,
      isSimulating: isSimulating ?? this.isSimulating,
      isLoadingRemote: isLoadingRemote ?? this.isLoadingRemote,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      sufficiencyStatus: sufficiencyStatus ?? this.sufficiencyStatus,
      sufficiencyReason: sufficiencyReason ?? this.sufficiencyReason,
      capableOfBiomarkers: capableOfBiomarkers ?? this.capableOfBiomarkers,
      measuredChannels: measuredChannels ?? this.measuredChannels,
      unavailableChannels: unavailableChannels ?? this.unavailableChannels,
      baselineChannels: baselineChannels ?? this.baselineChannels,
      factorProvenance: factorProvenance ?? this.factorProvenance,
      phaseHIntelligence: phaseHIntelligence ?? this.phaseHIntelligence,
      warmupRequired: warmupRequired ?? this.warmupRequired,
      error: clearError ? null : (error ?? this.error),
    );
  }

  factory DigitalTwinState.initial({bool isDemo = true}) {
    if (!isDemo) {
      return const DigitalTwinState(
        isDemo: false,
        twin: null,
        insights: [],
        isCalibrating: false,
        calibrationProgress: 0,
        lastSyncedAt: 'Not synced',
        sufficiencyStatus: 'INSUFFICIENT_DATA',
        sufficiencyReason:
            'Connect CardioCore-C3 and sync telemetry with backend. Validated HR/HRV await Phase E; SpO2 is disabled.',
        capableOfBiomarkers: false,
        measuredChannels: [],
        unavailableChannels: [
          'resting_heart_rate',
          'hrv_rmssd',
          'spo2',
          'battery',
          'skin_temperature (removed)',
        ],
      );
    }

    return DigitalTwinState(
      isDemo: true,
      twin: DigitalTwinModel.mock(),
      insights: [
        InsightModel.mock(),
        const InsightModel(
          id: 'ins-02',
          category: 'TWIN',
          title: 'Stable Baseline Concordance',
          whatChanged:
              'Your resting heart rate and nocturnal SpO2 have closely tracked your normal range over the past 5 consecutive days.',
          whyItMatters:
              'Consistent biological parameters indicate low systemic strain and healthy circadian autonomic oscillation.',
          suggestedAction:
              'Maintain your current activity cadence and regular sleep timing.',
          severity: 'positive',
          timestamp: 'Yesterday at 09:00 PM',
        ),
      ],
      isCalibrating: false,
      calibrationProgress: 100,
      selectedScenario: 'stable',
      isSimulating: false,
      lastSyncedAt: 'Just now (Demo Mode)',
      sufficiencyStatus: 'READY',
      sufficiencyReason: 'Simulated 40-factor Demo Digital Twin active (isolated from real backend).',
      capableOfBiomarkers: true,
      measuredChannels: const [
        'ecg_ad8232',
        'imu_mpu6050',
        'ppg_optical_demo',
        'resting_heart_rate',
        'hrv_rmssd',
        'spo2',
        'lipids_panel',
        'clinical_profile',
      ],
      unavailableChannels: const ['skin_temperature (removed)'],
      baselineChannels: const {
        'motion_index': {'n': 86, 'mean': 0.03, 'std': 0.01},
        'resting_heart_rate': {'n': 42, 'mean': 72.0, 'std': 3.4},
        'hrv_rmssd': {'n': 42, 'mean': 49.4, 'std': 6.2},
        'spo2': {'n': 42, 'mean': 98.2, 'std': 0.5},
      },
      factorProvenance: const {
        'total_factors': 72,
        'active_factors': 70,
        'retired_factors': 2,
        'retired_ids': ['F34', 'F35'],
        'current_scope_count': 40,
        'future_scope_count': 32,
        'directly_measured_count': 6,
        'laboratory_measured_count': 7,
        'patient_reported_count': 13,
        'mathematically_derived_count': 13,
        'model_estimated_count': 1,
      },
      phaseHIntelligence: const {
        'mode': 'SIMULATED_DEMO',
        'anomaly_status': 'NORMAL',
        'biomarker_freshness': 'FRESH',
        'summary': 'Synthetic baseline healthy (82/100 CV Index, 108 mg/dL LDL-C, 1.4 mg/L hs-CRP).',
      },
    );
  }

  int get cvScore => twin?.currentState.cvStateScore ?? 0;
  double get riskScore => twin?.riskScore ?? 0.0;
  String get riskCategory => twin?.riskCategory ?? 'UNAVAILABLE';
  double get thrombosisRisk => twin?.thrombosisRisk ?? 0.0;
  String get trajectory => twin?.currentState.dailyTrajectory ?? 'Unavailable';
  bool get isCalibrated => isDemo ? calibrationProgress >= 100 : capableOfBiomarkers;
  int get collectedSamples {
    if (isDemo) return (calibrationProgress * warmupRequired / 100).round();
    final imuN = (baselineChannels['motion_index']?['n'] as num?)?.toInt() ?? 0;
    return imuN;
  }

  String get freshness {
    if (isDemo) return 'DEMO';
    if (capableOfBiomarkers) return 'LIVE';
    return sufficiencyStatus;
  }
}

class DigitalTwinNotifier extends StateNotifier<DigitalTwinState> {
  final BackendApiClient? _apiClient;
  final bool _isDemo;

  DigitalTwinNotifier([this._apiClient, this._isDemo = true])
      : super(DigitalTwinState.initial(isDemo: _isDemo));

  void setScenario(String scenario) {
    if (!_isDemo) return;
    simulateScenario(scenario);
  }

  Future<void> refreshTwin() async {
    if (_isDemo) {
      state = state.copyWith(lastSyncedAt: 'Just now');
      return;
    }
    await syncFromBackend();
  }

  Future<void> syncFromBackend() async {
    if (_isDemo || _apiClient == null) return;
    if (!_apiClient.isConfigured || !_apiClient.hasToken) {
      state = state.copyWith(
        error: 'Configure backend URL and sign in under Settings to synchronize Digital Twin.',
      );
      return;
    }

    state = state.copyWith(isLoadingRemote: true, clearError: true);
    try {
      final res = await _apiClient.getCurrentTwin();
      final bl = res['baseline'] is Map
          ? Map<String, dynamic>.from(res['baseline'] as Map)
          : <String, dynamic>{};
      final rawChannels = bl['channels'] is Map
          ? Map<String, dynamic>.from(bl['channels'] as Map)
          : <String, dynamic>{};
      final channels = rawChannels.map(
        (k, v) => MapEntry(k, Map<String, dynamic>.from(v as Map)),
      );
      final warmup = (bl['warmup_samples'] as num?)?.toInt() ?? 14;
      final suff = res['sufficiency'] is Map
          ? Map<String, dynamic>.from(res['sufficiency'] as Map)
          : <String, dynamic>{};
      final prov = res['factor_provenance'] is Map
          ? Map<String, dynamic>.from(res['factor_provenance'] as Map)
          : state.factorProvenance;
      final phaseH = res['phase_h_intelligence'] is Map
          ? Map<String, dynamic>.from(res['phase_h_intelligence'] as Map)
          : <String, dynamic>{};

      final twinJson = res['twin_state'] is Map
          ? Map<String, dynamic>.from(res['twin_state'] as Map)
          : null;
      final capable = suff['capable_of_biomarker_inference'] == true && twinJson != null;

      DigitalTwinModel? mappedTwin;
      if (capable) {
        final cvd = (twinJson['cvd_score'] as num?)?.toDouble() ?? 0.0;
        final ctr = (twinJson['ctr'] as num?)?.toDouble() ?? 0.0;
        final rhr = (channels['resting_heart_rate']?['mean'] as num?)?.round() ?? 0;
        final hrv = (channels['hrv_rmssd']?['mean'] as num?)?.round() ?? 0;
        final spo2 = (channels['spo2']?['mean'] as num?)?.toDouble();
        mappedTwin = DigitalTwinModel(
          personalBaseline: BaselineMetricsModel(
            restingHr: rhr,
            hrvRmssd: hrv,
            spo2: spo2,
            confidenceScore: 80,
            calibrationDays: (channels['resting_heart_rate']?['n'] as num?)?.toInt() ?? 0,
            isCalibrated: bl['overall_status'] == 'READY',
          ),
          currentState: CurrentTwinStateModel(
            restingHr: rhr,
            hrvRmssd: hrv,
            spo2: spo2,
            cvStateScore: (100 - cvd * 85).round().clamp(10, 99),
            cvStateLabel: (twinJson['cvd_category'] ?? 'UNKNOWN').toString().toUpperCase(),
            dailyTrajectory: 'Synced',
          ),
          riskScore: cvd,
          riskCategory: (twinJson['cvd_category'] ?? 'UNKNOWN').toString().toUpperCase(),
          thrombosisRisk: ctr,
          lastUpdated: 'Just now',
        );
      }

      final imuN = (channels['motion_index']?['n'] as num?)?.toInt() ?? 0;
      final progress = ((imuN / warmup) * 100).round().clamp(0, 100);

      state = state.copyWith(
        isLoadingRemote: false,
        twin: mappedTwin,
        clearTwin: !capable,
        capableOfBiomarkers: capable,
        sufficiencyStatus: (suff['status'] ?? 'INSUFFICIENT_DATA').toString(),
        sufficiencyReason: (suff['reason'] ?? '').toString(),
        measuredChannels: List<String>.from(suff['measured_channels'] as List? ?? const []),
        unavailableChannels: List<String>.from(suff['unavailable_channels'] as List? ?? const []),
        baselineChannels: channels,
        factorProvenance: prov,
        phaseHIntelligence: phaseH,
        warmupRequired: warmup,
        calibrationProgress: progress,
        lastSyncedAt: DateTime.now().toLocal().toIso8601String().substring(11, 19),
      );
    } on ApiException catch (e) {
      state = state.copyWith(isLoadingRemote: false, error: e.message);
    }
  }

  Future<void> assimilateNow() async {
    if (_isDemo || _apiClient == null) return;
    if (!_apiClient.isConfigured || !_apiClient.hasToken) {
      state = state.copyWith(error: 'Sign in to backend before running assimilation.');
      return;
    }
    state = state.copyWith(isLoadingRemote: true, clearError: true);
    try {
      await _apiClient.assimilateTelemetry(windowSeconds: 300);
      await syncFromBackend();
    } on ApiException catch (e) {
      state = state.copyWith(isLoadingRemote: false, error: e.message);
    }
  }

  Future<void> resetWearableBaseline() async {
    if (_isDemo || _apiClient == null) return;
    if (!_apiClient.isConfigured || !_apiClient.hasToken) return;
    state = state.copyWith(isLoadingRemote: true, clearError: true);
    try {
      await _apiClient.resetBaseline();
      await syncFromBackend();
    } on ApiException catch (e) {
      state = state.copyWith(isLoadingRemote: false, error: e.message);
    }
  }

  Future<bool> recordLabResult({
    required String biomarkerKey,
    required double value,
    String sourceName = 'mobile_entry',
    String? notes,
  }) async {
    if (_isDemo || _apiClient == null) return false;
    if (!_apiClient.isConfigured || !_apiClient.hasToken) {
      state = state.copyWith(error: 'Sign in to backend before recording laboratory results.');
      return false;
    }
    state = state.copyWith(isLoadingRemote: true, clearError: true);
    try {
      await _apiClient.recordTwinLab(
        biomarkerKey: biomarkerKey,
        value: value,
        sourceName: sourceName,
        notes: notes,
      );
      await syncFromBackend();
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(isLoadingRemote: false, error: e.message);
      return false;
    }
  }

  Future<void> startCalibration() async {
    if (!_isDemo) {
      await assimilateNow();
      return;
    }
    state = state.copyWith(isCalibrating: true, calibrationProgress: 0);

    for (int i = 10; i <= 100; i += 15) {
      await Future.delayed(const Duration(milliseconds: 300));
      if (!mounted) return;
      state = state.copyWith(calibrationProgress: i);
    }

    state = state.copyWith(
      isCalibrating: false,
      calibrationProgress: 100,
      twin: (state.twin ?? DigitalTwinModel.mock()).copyWith(
        personalBaseline: const BaselineMetricsModel(
          restingHr: 68,
          hrvRmssd: 52,
          spo2: 98.5,
          systolicBp: 120,
          confidenceScore: 98,
          calibrationDays: 7,
          isCalibrated: true,
        ),
      ),
    );
  }

  Future<void> simulateScenario(String scenario) async {
    if (!_isDemo || state.twin == null) return;
    state = state.copyWith(isSimulating: true, selectedScenario: scenario);
    await Future.delayed(const Duration(milliseconds: 800));

    double newRisk = 0.18;
    String newLabel = 'STABLE';
    int newScore = 82;

    if (scenario == 'high_stress' || scenario == 'declining') {
      newRisk = 0.34;
      newLabel = 'ATTENTION';
      newScore = 68;
    } else if (scenario == 'aerobic_training' || scenario == 'improving') {
      newRisk = 0.12;
      newLabel = 'OPTIMAL';
      newScore = 92;
    }

    state = state.copyWith(
      isSimulating: false,
      twin: state.twin!.copyWith(
        riskScore: newRisk,
        currentState: CurrentTwinStateModel(
          restingHr: state.twin!.currentState.restingHr,
          hrvRmssd: state.twin!.currentState.hrvRmssd,
          spo2: state.twin!.currentState.spo2,
          cvStateScore: newScore,
          cvStateLabel: newLabel,
          dailyTrajectory:
              (scenario == 'high_stress' || scenario == 'declining') ? 'Declining' : 'Improving',
        ),
      ),
    );
  }
}

final digitalTwinProvider =
    StateNotifierProvider<DigitalTwinNotifier, DigitalTwinState>((ref) {
  final mode = ref.watch(appModeProvider);
  final apiClient = ref.watch(backendApiClientProvider);
  return DigitalTwinNotifier(apiClient, mode.isDemo);
});
