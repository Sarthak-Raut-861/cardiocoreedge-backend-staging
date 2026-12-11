import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../ble/ble_models.dart';
import '../ble/ble_service.dart';
import '../ble/wearable_repository.dart';
import 'app_mode_provider.dart';

/// BLE Service Provider — picks Mock or Physical based on AppMode.
/// In Demo Mode: MockBleService (no Bluetooth hardware needed).
/// In Wearable Mode: FlutterBluePlusBleService (physical ESP32-C3 SuperMini).
final bleServiceProvider = Provider<BleService>((ref) {
  final mode = ref.watch(appModeProvider);
  if (mode.isDemo) {
    final mock = MockBleService();
    ref.onDispose(() => mock.dispose());
    return mock;
  } else {
    final service = FlutterBluePlusBleService();
    ref.onDispose(() => service.dispose());
    return service;
  }
});

/// Wearable Repository Provider
final wearableRepositoryProvider = Provider<WearableRepository>((ref) {
  final bleService = ref.watch(bleServiceProvider);
  final repo = WearableRepository(bleService);
  ref.onDispose(() => repo.dispose());
  return repo;
});

/// Stream of real-time 250 Hz Lead-I ECG waveform buffer
final liveEcgStreamProvider = StreamProvider<List<double>>((ref) {
  final repo = ref.watch(wearableRepositoryProvider);
  return repo.liveEcgWaveformStream;
});

/// Stream of latest decoded ECG batch metadata (units, lead-off, saturation, SQI)
final liveEcgBatchProvider = StreamProvider<BleEcgBatch>((ref) {
  final repo = ref.watch(wearableRepositoryProvider);
  return repo.liveEcgBatchStream;
});

/// Stream of Phase F dual-wavelength PPG batches (empty/idle until MAX30102 enabled)
final livePpgBatchProvider = StreamProvider<BlePpgBatch>((ref) {
  final repo = ref.watch(wearableRepositoryProvider);
  return repo.livePpgBatchStream;
});

final livePpgRedStreamProvider = StreamProvider<List<double>>((ref) {
  final repo = ref.watch(wearableRepositoryProvider);
  return repo.livePpgRedStream;
});

final livePpgIrStreamProvider = StreamProvider<List<double>>((ref) {
  final repo = ref.watch(wearableRepositoryProvider);
  return repo.livePpgIrStream;
});

/// Stream of phone-measured wearable diagnostics & packet rates
final wearableDiagnosticsProvider = StreamProvider<WearableDiagnostics>((ref) {
  final repo = ref.watch(wearableRepositoryProvider);
  return repo.diagnosticsStream;
});

/// Stream of BLE connection state
final bleConnectionStateProvider = StreamProvider<BleConnectionStatus>((ref) {
  final repo = ref.watch(wearableRepositoryProvider);
  return repo.connectionStatusStream;
});

/// Stream of nearby BLE peripherals discovered during scanning
final bleScanResultsProvider = StreamProvider<List<BleScanResult>>((ref) {
  final repo = ref.watch(wearableRepositoryProvider);
  return repo.scanResultsStream;
});

/// Stream of BLE adapter / permission / MTU errors
final bleErrorProvider = StreamProvider<String?>((ref) {
  final repo = ref.watch(wearableRepositoryProvider);
  return repo.errorStream;
});
