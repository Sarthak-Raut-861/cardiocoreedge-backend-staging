import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/health_models.dart';
import '../ble/wearable_repository.dart';
import 'app_mode_provider.dart';
import 'ble_provider.dart';

class HealthState {
  final HealthMetricsModel metrics;
  final List<ECGRecording> recordings;
  final bool isLoading;
  final String lastUpdated;

  const HealthState({
    required this.metrics,
    required this.recordings,
    this.isLoading = false,
    this.lastUpdated = 'Just now',
  });

  HealthState copyWith({
    HealthMetricsModel? metrics,
    List<ECGRecording>? recordings,
    bool? isLoading,
    String? lastUpdated,
  }) {
    return HealthState(
      metrics: metrics ?? this.metrics,
      recordings: recordings ?? this.recordings,
      isLoading: isLoading ?? this.isLoading,
      lastUpdated: lastUpdated ?? this.lastUpdated,
    );
  }

  factory HealthState.initial({bool isDemo = true}) {
    return HealthState(
      metrics: isDemo ? HealthMetricsModel.mock() : HealthMetricsModel.empty(),
      recordings: isDemo ? [ECGRecording.mock()] : const [],
      isLoading: false,
      lastUpdated: isDemo ? 'Just now' : 'Awaiting sensor',
    );
  }
}

class HealthNotifier extends StateNotifier<HealthState> {
  final WearableRepository? _repository;
  StreamSubscription? _metricsSub;

  HealthNotifier([this._repository, bool isDemo = true])
      : super(HealthState.initial(isDemo: isDemo)) {
    if (_repository != null) {
      _metricsSub = _repository.liveMetricsStream.listen((metrics) {
        state = state.copyWith(metrics: metrics, lastUpdated: metrics.timestamp);
      });
    }
  }

  void updateMetrics(HealthMetricsModel metrics) {
    state = state.copyWith(metrics: metrics, lastUpdated: metrics.timestamp);
  }

  void updateVitals({
    int? heartRate,
    int? hrv,
    int? spo2,
    String? activityLevel,
    double? motionIndex,
  }) {
    final updated = state.metrics.copyWith(
      heartRate: heartRate,
      hrv: hrv,
      spo2: spo2,
      activityLevel: activityLevel,
      motionIndex: motionIndex,
      timestamp: 'Just now',
    );
    state = state.copyWith(metrics: updated, lastUpdated: 'Just now');
  }

  void addECGRecording(ECGRecording recording) {
    state = state.copyWith(recordings: [recording, ...state.recordings]);
  }

  Future<void> fetchMetrics() async {
    state = state.copyWith(isLoading: true);
    await Future.delayed(const Duration(milliseconds: 300));
    state = state.copyWith(
      isLoading: false,
      lastUpdated: 'Just now',
    );
  }

  @override
  void dispose() {
    _metricsSub?.cancel();
    super.dispose();
  }
}

final healthProvider = StateNotifierProvider<HealthNotifier, HealthState>((ref) {
  final mode = ref.watch(appModeProvider);
  final repo = ref.watch(wearableRepositoryProvider);
  return HealthNotifier(repo, mode.isDemo);
});
