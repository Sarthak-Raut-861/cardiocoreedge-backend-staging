import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_flutter/core/ble/ble_service.dart';
import 'package:mobile_flutter/core/ble/wearable_repository.dart';
import 'package:mobile_flutter/core/network/backend_api_client.dart';
import 'package:mobile_flutter/core/sync/offline_telemetry_queue.dart';
import 'package:mobile_flutter/core/sync/telemetry_sync_service.dart';

class _CapturingTransport implements HttpTransport {
  int sendCount = 0;

  @override
  Future<HttpResponseData> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    String? body,
    required Duration connectTimeout,
    required Duration requestTimeout,
  }) async {
    sendCount += 1;
    return HttpResponseData(statusCode: 200, body: jsonEncode({'ok': true}));
  }

  @override
  void close() {}
}

void main() {
  test('Phase D2.7 offline queue scopes queued telemetry to backend URL and patient email', () async {
    final tmpDir = await Directory.systemTemp.createTemp('cc_d27_scope_');
    try {
      final queue = OfflineTelemetryQueue(overrideDir: tmpDir);
      queue.savedBaseUrl = 'http://10.28.43.224:8001';
      queue.savedUserId = 13;
      queue.savedUserEmail = 'patient_a@test.local';
      await queue.enqueue(
        const TelemetryBatchPayload(
          batchId: 'b-pat-a-1',
          deviceId: 'esp32',
          sessionId: 'sess-1',
          sequenceNumber: 1,
          startTimestamp: 100.0,
          endTimestamp: 105.0,
          mobileReceivedTimestamp: 105.1,
          signalQuality: 'GOOD',
          ecgSamples: [1.0, 2.0, 3.0],
          sampleCount: 3,
          packetCount: 1,
          sensorAvailability: {'ecg': true},
          ownerBackendUrl: 'http://10.28.43.224:8001',
          ownerUserId: 13,
          ownerUserEmail: 'patient_a@test.local',
        ),
      );

      final transport = _CapturingTransport();
      final client = BackendApiClient(
        config: const BackendConfig(baseUrl: 'https://staging.example.com', allowLocalHttp: false),
        transport: transport,
      )..setToken('tok-other');

      final repo = WearableRepository(MockBleService());
      final sync = TelemetrySyncService(
        wearableRepository: repo,
        apiClient: client,
        queue: queue,
      );

      // Mismatched server/account MUST NOT upload Patient A batches!
      final flushed = await sync.flushQueue();
      expect(flushed, isFalse);
      expect(transport.sendCount, 0);
      expect(queue.pendingCount, 1);

      // Mismatched immutable user_id on matching server MUST STILL block even if email matches!
      client.updateConfig(const BackendConfig(baseUrl: 'http://10.28.43.224:8001', allowLocalHttp: true));
      queue.savedUserId = 99;
      final blockedById = await sync.flushQueue();
      expect(blockedById, isFalse);
      expect(transport.sendCount, 0);

      // Unresolved active account identity (savedUserId == null) MUST reject upload even if email matches!
      queue.savedUserId = null;
      final blockedUnresolved = await sync.flushQueue();
      expect(blockedUnresolved, isFalse);
      expect(transport.sendCount, 0);
      expect(queue.pendingCount, 1);

      // Restoring matching server origin & immutable user_id permits flush
      queue.savedUserId = 13;
      final ok = await sync.flushQueue();
      expect(ok, isTrue);
      expect(transport.sendCount, 1);
      expect(queue.pendingCount, 0);

      // Legacy / unattributed queue entry (missing ownerUserId or ownerBackendUrl) MUST be held safely!
      await queue.enqueue(
        const TelemetryBatchPayload(
          batchId: 'b-legacy-unscoped',
          deviceId: 'esp32',
          sessionId: 'sess-legacy',
          sequenceNumber: 1,
          startTimestamp: 110.0,
          endTimestamp: 115.0,
          mobileReceivedTimestamp: 115.1,
          signalQuality: 'UNKNOWN',
          ecgSamples: [1.0, 2.0],
          sampleCount: 2,
          packetCount: 1,
          sensorAvailability: {'ecg': true},
        ),
      );
      final blockedLegacy = await sync.flushQueue();
      expect(blockedLegacy, isFalse);
      expect(transport.sendCount, 1);
      expect(queue.pendingCount, 0);
      expect(queue.quarantinedCount, 1);
    } finally {
      await tmpDir.delete(recursive: true);
    }
  });
}
