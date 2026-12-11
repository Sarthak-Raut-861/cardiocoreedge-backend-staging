import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/health_models.dart';

class AlertState {
  final List<AlertModel> alerts;
  final int unreadCount;

  const AlertState({
    required this.alerts,
    required this.unreadCount,
  });

  AlertState copyWith({
    List<AlertModel>? alerts,
    int? unreadCount,
  }) {
    return AlertState(
      alerts: alerts ?? this.alerts,
      unreadCount: unreadCount ?? this.unreadCount,
    );
  }

  factory AlertState.initial() {
    final list = [
      const AlertModel(
        id: 'alt-01',
        level: AlertLevel.informational,
        title: 'Baseline Calibration Completed',
        message: 'Your 7-day personal baseline is now active. CardioCore will now compare your daily vitals to your unique personal normal.',
        acknowledged: false,
        timestamp: 'Today, 06:00 AM',
      ),
      const AlertModel(
        id: 'alt-02',
        level: AlertLevel.attention,
        title: 'Resting Heart Rate Elevation',
        message: 'Resting heart rate was 6 bpm higher during today’s late afternoon rest interval compared to baseline norm.',
        acknowledged: false,
        timestamp: 'Yesterday, 04:15 PM',
      ),
    ];
    return AlertState(
      alerts: list,
      unreadCount: list.where((a) => !a.acknowledged).length,
    );
  }
}

class AlertNotifier extends StateNotifier<AlertState> {
  AlertNotifier() : super(AlertState.initial());

  void acknowledgeAlert(String id) {
    final updated = state.alerts.map((a) {
      if (a.id == id) {
        return a.copyWith(acknowledged: true);
      }
      return a;
    }).toList();

    state = state.copyWith(
      alerts: updated,
      unreadCount: updated.where((a) => !a.acknowledged).length,
    );
  }

  void dismissAlert(String id) {
    final updated = state.alerts.where((a) => a.id != id).toList();
    state = state.copyWith(
      alerts: updated,
      unreadCount: updated.where((a) => !a.acknowledged).length,
    );
  }

  void addAlert(AlertModel alert) {
    final updated = [alert, ...state.alerts];
    state = state.copyWith(
      alerts: updated,
      unreadCount: updated.where((a) => !a.acknowledged).length,
    );
  }
}

final alertProvider = StateNotifierProvider<AlertNotifier, AlertState>((ref) {
  return AlertNotifier();
});
