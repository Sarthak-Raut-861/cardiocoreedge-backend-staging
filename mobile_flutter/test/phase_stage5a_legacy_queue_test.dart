import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_flutter/core/ble/ble_models.dart';
import 'package:mobile_flutter/core/ble/ble_service.dart';
import 'package:mobile_flutter/core/ble/wearable_repository.dart';
import 'package:mobile_flutter/core/network/backend_api_client.dart';
import 'package:mobile_flutter/core/state/backend_sync_provider.dart';
import 'package:mobile_flutter/core/sync/offline_telemetry_queue.dart';
import 'package:mobile_flutter/core/sync/telemetry_sync_service.dart';

class _RoutingMockTransport implements HttpTransport {
  final Future<HttpResponseData> Function(
    String method,
    Uri uri,
    Map<String, String> headers,
    String? body,
  ) handler;

  _RoutingMockTransport(this.handler);

  @override
  Future<HttpResponseData> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    String? body,
    required Duration connectTimeout,
    required Duration requestTimeout,
  }) {
    return handler(method, uri, headers, body);
  }

  @override
  void close() {}
}

Map<String, dynamic> _legacyBatchJson(int seq) => {
      'schemaVersion': '1.1.0',
      'batchId': 'esp32c3-mxhy3z7h_seq_$seq',
      'deviceId': '10:00:3B:CB:E0:12',
      'sessionId': 'esp32c3-mxhy3z7h',
      'sequenceNumber': seq,
      'startTimestamp': 1730000000.0 + seq * 5,
      'endTimestamp': 1730000005.0 + seq * 5,
      'mobileReceivedTimestamp': 1730000005.1 + seq * 5,
      'signalQuality': 'UNKNOWN',
      'ecgSamples': [10.0, -5.0, 15.0],
      'ecgUnit': 'adc_counts',
      'ecgSampleRate': 250.0,
      'sampleCount': 3,
      'packetCount': 1,
      'sensorAvailability': {'ecg': true, 'motion': true},
    };

void main() {
  test('Full 360/360 legacy queue quarantines losslessly with backup and unblocks cloud uploads + restart idempotency', () async {
    final tmpDir = await Directory.systemTemp.createTemp('cc_s5a_legacy360_');
    try {
      // Seed exact pre-Stage-5A device state: 360 unattributed batches + historical 101/373 counters
      final metaFile = File('${tmpDir.path}/sync_meta_v1.json');
      await metaFile.writeAsString(jsonEncode({
        'baseUrl': 'https://cardiocoreedge-api.onrender.com',
        'token': 'tok-pat-2',
        'userId': 2,
        'userEmail': 'staging.patient1@cardiocore.test',
        'userName': 'Staging Patient One',
        'uploadedBatches': 101,
        'uploadedSamples': 125000,
        'droppedBatches': 373,
        'droppedSamples': 461275,
        'lastSyncedAtIso': '2026-12-10T10:00:00Z',
        'uploadIntervalSeconds': 5,
      }));
      final qFile = File('${tmpDir.path}/telemetry_queue_v1.json');
      await qFile.writeAsString(
        jsonEncode([for (int i = 475; i < 835; i++) _legacyBatchJson(i)]),
      );

      final uploadedBatchIds = <String>[];
      final transport = _RoutingMockTransport((method, uri, headers, body) async {
        if (uri.path == '/api/health') {
          return const HttpResponseData(statusCode: 200, body: '{"ok":true,"protocol_version":"1.1.0","telemetry_batches":0}');
        }
        if (uri.path == '/api/me') {
          return const HttpResponseData(statusCode: 200, body: '{"user_id":2,"email":"staging.patient1@cardiocore.test","name":"Staging Patient One"}');
        }
        if (uri.path == '/api/telemetry/batch') {
          final parsed = jsonDecode(body ?? '{}') as Map<String, dynamic>;
          uploadedBatchIds.add(parsed['batchId'].toString());
          return const HttpResponseData(statusCode: 200, body: '{"ok":true,"status":"ACK"}');
        }
        return const HttpResponseData(statusCode: 200, body: '{"ok":true,"batches":[],"measurements":[]}');
      });

      final client = BackendApiClient(
        config: const BackendConfig.cloudStaging(),
        transport: transport,
        retryBaseDelay: const Duration(milliseconds: 2),
      );
      final queue = OfflineTelemetryQueue(maxQueueBatches: 360, overrideDir: tmpDir);
      final mockBle = MockBleService();
      final repo = WearableRepository(mockBle);
      final sync = TelemetrySyncService(
        wearableRepository: repo,
        apiClient: client,
        queue: queue,
        isWearableMode: true,
      );
      await sync.start();
      final notifier = BackendSyncNotifier(client, queue, sync);
      await Future<void>.delayed(const Duration(milliseconds: 40));

      // All 360 legacy batches moved out of active queue into quarantine + lossless backup created
      expect(queue.pendingCount, 0);
      expect(queue.quarantinedCount, 360);
      expect(queue.quarantinedSamples, 360 * 3);
      expect(notifier.state.pendingCount, 0);
      expect(notifier.state.quarantinedCount, 360);
      expect(notifier.state.uploadedBatches, 0); // Historical 101 MUST NOT leak into cloud count
      expect(notifier.state.droppedBatches, 0);  // Historical 373 MUST NOT leak into cloud count
      expect(notifier.state.historicalUploadedBatches, 101);
      expect(notifier.state.historicalDroppedBatches, 373);

      final backupFile = File('${tmpDir.path}/legacy_telemetry_backup_v1.json');
      expect(await backupFile.exists(), isTrue);
      final backupJson = jsonDecode(await backupFile.readAsString()) as Map<String, dynamic>;
      expect(backupJson['quarantinedCount'], 360);
      expect(backupJson['historicalCounters']['uploadedBatches'], 101);
      expect(backupJson['historicalCounters']['droppedBatches'], 373);

      // Duplicate legacy batch enqueue MUST be rejected without polluting active or quarantine queues
      expect(await queue.enqueue(TelemetryBatchPayload.fromStorageJson(_legacyBatchJson(475)), quarantineIfUnattributed: true), isFalse);
      expect(queue.quarantinedCount, 360);

      // Capture a brand-new cloud bench batch -> acquires immutable cloud owner & uploads cleanly!
      mockBle.injectEcgBatch(
        BleEcgBatch(
          timestamp: DateTime.now(),
          samples: List<double>.filled(25, 42.0),
          unit: BleEcgUnit.adcCounts,
          sampleRate: 250,
          sequenceNumber: 1,
          signalQuality: BleSignalQuality.good,
          isLeadOff: false,
          isSaturated: false,
          deviceTimestampMs: 1000,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await notifier.syncNow();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(uploadedBatchIds.length, 1);
      expect(uploadedBatchIds.single.startsWith('esp32c3-'), isTrue);
      expect(uploadedBatchIds.single.contains('mxhy3z7h'), isFalse);
      expect(notifier.state.uploadedBatches, 1);
      expect(notifier.state.uploadedSamples, 25);
      expect(notifier.state.pendingCount, 0);
      expect(notifier.state.quarantinedCount, 360);
      expect(notifier.state.historicalUploadedBatches, 101);
      expect(notifier.state.lastError, isNull);

      notifier.dispose();
      await sync.dispose();
      repo.dispose();
      mockBle.dispose();

      // Restart simulation: counters, quarantine, backup stay idempotent and intact
      final restartedQueue = OfflineTelemetryQueue(maxQueueBatches: 360, overrideDir: tmpDir);
      await restartedQueue.load();
      expect(restartedQueue.pendingCount, 0);
      expect(restartedQueue.quarantinedCount, 360);
      expect(restartedQueue.uploadedBatches, 1);
      expect(restartedQueue.uploadedSamples, 25);
      expect(restartedQueue.historicalUploadedBatches, 101);
      expect(restartedQueue.historicalDroppedBatches, 373);
    } finally {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    }
  });

  test('Server switching, account switching, per-scope overflow, and 401 session expiry never leak or block active scope', () async {
    final tmpDir = await Directory.systemTemp.createTemp('cc_s5a_switching_');
    try {
      final uploads = <String>[];
      int cloudAuthStatus = 200;

      final transport = _RoutingMockTransport((method, uri, headers, body) async {
        if (uri.path == '/api/health') {
          return const HttpResponseData(statusCode: 200, body: '{"ok":true,"protocol_version":"1.1.0"}');
        }
        if (uri.path == '/api/auth/login') {
          final email = (jsonDecode(body ?? '{}') as Map<String, dynamic>)['email'];
          if (email == 'lan.user@local.test') {
            return const HttpResponseData(statusCode: 200, body: '{"token":"tok-lan-1","user_id":1,"email":"lan.user@local.test","name":"LAN User"}');
          }
          if (email == 'staging.patient5@cardiocore.test') {
            return const HttpResponseData(statusCode: 200, body: '{"token":"tok-cloud-5","user_id":5,"email":"staging.patient5@cardiocore.test","name":"Cloud Five"}');
          }
          return const HttpResponseData(statusCode: 200, body: '{"token":"tok-cloud-2","user_id":2,"email":"staging.patient1@cardiocore.test","name":"Cloud Two"}');
        }
        if (uri.path == '/api/telemetry/batch') {
          if (uri.host == 'cardiocoreedge-api.onrender.com' && cloudAuthStatus == 401) {
            return const HttpResponseData(statusCode: 401, body: '{"detail":"Session expired"}');
          }
          final parsed = jsonDecode(body ?? '{}') as Map<String, dynamic>;
          uploads.add('${uri.host}|${headers["Authorization"]}|${parsed["batchId"]}');
          return const HttpResponseData(statusCode: 200, body: '{"ok":true,"status":"ACK"}');
        }
        return const HttpResponseData(statusCode: 200, body: '{"ok":true,"batches":[],"measurements":[]}');
      });

      final client = BackendApiClient(
        config: const BackendConfig.cloudStaging(),
        transport: transport,
        retryBaseDelay: const Duration(milliseconds: 2),
      );
      final queue = OfflineTelemetryQueue(maxQueueBatches: 2, overrideDir: tmpDir);
      final mockBle = MockBleService();
      final repo = WearableRepository(mockBle);
      final sync = TelemetrySyncService(wearableRepository: repo, apiClient: client, queue: queue, isWearableMode: true);
      await sync.start();
      final notifier = BackendSyncNotifier(client, queue, sync);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      TelemetryBatchPayload makeOwned(String id, int seq, String origin, int uid, String email) => TelemetryBatchPayload(
            batchId: id,
            deviceId: 'esp32',
            sessionId: 'sess-$uid',
            sequenceNumber: seq,
            startTimestamp: 100.0 + seq * 5,
            endTimestamp: 105.0 + seq * 5,
            mobileReceivedTimestamp: 105.1 + seq * 5,
            signalQuality: 'GOOD',
            ecgSamples: const [1.0, 2.0, 3.0],
            sampleCount: 3,
            packetCount: 1,
            sensorAvailability: const {'ecg': true},
            ownerBackendUrl: origin,
            ownerUserId: uid,
            ownerUserEmail: email,
          );

      // Seed 2 offline batches for Cloud uid=2 + 2 quarantined legacy batches
      await queue.enqueue(makeOwned('cloud-u2-1', 1, 'https://cardiocoreedge-api.onrender.com', 2, 'staging.patient1@cardiocore.test'));
      await queue.enqueue(makeOwned('cloud-u2-2', 2, 'https://cardiocoreedge-api.onrender.com', 2, 'staging.patient1@cardiocore.test'));
      await queue.enqueue(TelemetryBatchPayload.fromStorageJson(_legacyBatchJson(900)), quarantineIfUnattributed: true);
      expect(queue.quarantinedCount, 1);
      expect(queue.pendingCount, 2);

      // Enqueue a batch for Cloud uid=5 -> quarantined legacy & uid=2 scope MUST NOT trigger eviction for uid=5!
      await queue.enqueue(makeOwned('cloud-u5-1', 1, 'https://cardiocoreedge-api.onrender.com', 5, 'staging.patient5@cardiocore.test'));
      expect(queue.pendingCount, 3);
      expect(queue.droppedBatches, 0);

      // Sign in as Cloud uid=5 -> uid=5 uploads ONLY cloud-u5-1 without head-of-line blocking by uid=2 or legacy!
      await notifier.login(email: 'staging.patient5@cardiocore.test', password: 'Password5!');
      expect(uploads, ['cardiocoreedge-api.onrender.com|Bearer tok-cloud-5|cloud-u5-1']);
      expect(notifier.state.uploadedBatches, 1);
      expect(notifier.state.otherScopePendingCount, 2);

      // Switch server URL to LAN -> clears Cloud token cleanly while keeping Cloud uid=2 offline batches intact!
      await notifier.setBackendUrl('http://10.28.43.224:8001');
      expect(notifier.state.isAuthenticated, isFalse);
      expect(client.hasToken, isFalse);

      await notifier.login(email: 'lan.user@local.test', password: 'LanPassword1!');
      await queue.enqueue(makeOwned('lan-u1-1', 1, 'http://10.28.43.224:8001', 1, 'lan.user@local.test'));
      await notifier.syncNow();
      expect(uploads.last, '10.28.43.224|Bearer tok-lan-1|lan-u1-1');
      expect(notifier.state.uploadedBatches, 1);
      expect(notifier.state.otherScopePendingCount, 2); // cloud-u2 batches never sent to LAN!

      // Switch back to Cloud, sign in as uid=2 while expired 401 hits first upload, then recover cleanly!
      await notifier.setBackendUrl('https://cardiocoreedge-api.onrender.com');
      cloudAuthStatus = 401;
      await notifier.login(email: 'staging.patient1@cardiocore.test', password: 'Password2!');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(notifier.state.isAuthenticated, isFalse);
      expect(notifier.state.reachabilityStatus, BackendReachabilityStatus.authRequired);
      expect(queue.countPendingForScope('https://cardiocoreedge-api.onrender.com', 2), 2);

      // Re-login after 401 expiry -> pending cloud-u2 batches drain cleanly!
      cloudAuthStatus = 200;
      await notifier.login(email: 'staging.patient1@cardiocore.test', password: 'Password2!');
      expect(notifier.state.isAuthenticated, isTrue);
      expect(notifier.state.uploadedBatches, 2);
      expect(notifier.state.pendingCount, 0);
      expect(notifier.state.quarantinedCount, 1);

      notifier.dispose();
      await sync.dispose();
      repo.dispose();
      mockBle.dispose();
    } finally {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    }
  });

  test('Concurrent saveMeta, enqueue, quarantine export, and restart recovery avoid tmp races cleanly', () async {
    final tmpDir = await Directory.systemTemp.createTemp('cc_s5b3_concurrency_');
    try {
      final queue = OfflineTelemetryQueue(overrideDir: tmpDir)
        ..savedBaseUrl = 'https://cardiocoreedge-api.onrender.com'
        ..savedToken = 'tok-conc'
        ..savedUserId = 2
        ..savedUserEmail = 'staging.patient1@cardiocore.test'
        ..savedUserName = 'Staging Patient One';

      await queue.enqueue(TelemetryBatchPayload.fromStorageJson(_legacyBatchJson(801)), quarantineIfUnattributed: true);

      final futures = <Future<void>>[];
      for (int i = 0; i < 20; i++) {
        queue.savedToken = i == 19 ? 'final-concurrent-token' : 'tok-$i';
        futures.add(queue.saveMeta());
        futures.add(
          queue.enqueue(
            TelemetryBatchPayload(
              batchId: 'conc-b-$i',
              deviceId: 'esp32',
              sessionId: 'esp32c3-conc',
              sequenceNumber: i + 1,
              startTimestamp: 100.0 + i * 5,
              endTimestamp: 105.0 + i * 5,
              mobileReceivedTimestamp: 105.1 + i * 5,
              signalQuality: 'GOOD',
              ecgSamples: const [10.0, -5.0, 8.0],
              sampleCount: 3,
              packetCount: 1,
              sensorAvailability: const {'ecg': true},
              ownerBackendUrl: 'https://cardiocoreedge-api.onrender.com',
              ownerUserId: 2,
              ownerUserEmail: 'staging.patient1@cardiocore.test',
            ),
          ),
        );
        if (i % 4 == 0) {
          futures.add(queue.exportQuarantinedLegacyBackup().then((_) {}));
        }
      }
      await Future.wait(futures);

      final leftoverTmps = tmpDir.listSync().where((e) => e.path.endsWith('.tmp')).toList();
      expect(leftoverTmps, isEmpty);

      final restarted = OfflineTelemetryQueue(overrideDir: tmpDir);
      await restarted.load();
      expect(restarted.savedToken, 'final-concurrent-token');
      expect(restarted.savedUserId, 2);
      expect(restarted.quarantinedCount, 1);
      expect(restarted.pendingCount, 20);
      expect(restarted.legacyBackupFilePath, isNotNull);
      expect(await File(restarted.legacyBackupFilePath!).exists(), isTrue);
    } finally {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    }
  });
}
