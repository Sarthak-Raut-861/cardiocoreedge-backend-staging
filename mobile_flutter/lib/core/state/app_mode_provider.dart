import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The operating mode of CardioCore.
enum AppMode {
  /// Demo Mode: MockBleService streams realistic simulated telemetry.
  /// No Bluetooth hardware or permissions required.
  demo,

  /// Wearable Mode: FlutterBluePlusBleService connects to a physical ESP32-C3.
  /// Requires Bluetooth permissions and physical hardware.
  wearable,
}

/// Global app mode provider.
/// Updated during onboarding mode-selection screen.
final appModeProvider = StateProvider<AppMode>((ref) => AppMode.demo);

extension AppModeExt on AppMode {
  bool get isDemo => this == AppMode.demo;
  bool get isWearable => this == AppMode.wearable;

  String get displayName => switch (this) {
        AppMode.demo => 'Demo Mode',
        AppMode.wearable => 'Wearable Mode',
      };

  String get subtitle => switch (this) {
        AppMode.demo => 'Simulated cardiovascular telemetry — no hardware required',
        AppMode.wearable => 'Live data from CardioCore ESP32-C3 Edge Sensor',
      };
}
