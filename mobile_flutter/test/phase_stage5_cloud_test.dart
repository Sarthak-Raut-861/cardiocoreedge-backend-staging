import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_flutter/core/ble/ble_service.dart';
import 'package:mobile_flutter/core/ble/wearable_repository.dart';
import 'package:mobile_flutter/core/network/backend_api_client.dart';
import 'package:mobile_flutter/core/state/backend_sync_provider.dart';
import 'package:mobile_flutter/core/state/digital_twin_provider.dart';
import 'package:mobile_flutter/core/sync/offline_telemetry_queue.dart';
import 'package:mobile_flutter/core/sync/telemetry_sync_service.dart';

class _FnHttpTransport implements HttpTransport {
  final Future<HttpResponseData> Function(
    String method,
    Uri uri,
    Map<String, String> headers,
    String? body,
  ) handler;

  _FnHttpTransport(this.handler);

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

void main() {
  test('Cloud staging config targets Render HTTPS with cold-start timeouts while retaining local LAN HTTP', () {
    const cloudCfg = BackendConfig.cloudStaging();
    expect(cloudCfg.baseUrl, 'https://cardiocoreedge-api.onrender.com');
    expect(cloudCfg.isCloudHttps, isTrue);
    expect(cloudCfg.connectTimeout.inSeconds, greaterThanOrEqualTo(15));
    expect(cloudCfg.requestTimeout.inSeconds, greaterThanOrEqualTo(35));

    // Plain HTTP to public cloud host MUST be rejected; HTTPS accepted; RFC1918 LAN HTTP allowed in hybrid mode
    expect(
      () => BackendApiClient.normalizeAndValidateUrl(
        'http://cardiocoreedge-api.onrender.com',
        allowLocalHttp: true,
      ),
      throwsA(isA<ApiException>().having((e) => e.errorKind, 'errorKind', ApiErrorKind.securityRestriction)),
    );
    expect(
      BackendApiClient.normalizeAndValidateUrl('https://cardiocoreedge-api.onrender.com/'),
      'https://cardiocoreedge-api.onrender.com',
    );
    expect(
      BackendApiClient.normalizeAndValidateUrl('http://10.28.43.224:8001', allowLocalHttp: true),
      'http://10.28.43.224:8001',
    );
  });

  test('checkHealth and login retry transient Render Free cold-start errors but fast-fail on 401', () async {
    int healthCalls = 0;
    int loginCalls = 0;
    int badLoginCalls = 0;

    final transport = _FnHttpTransport((method, uri, headers, body) async {
      if (uri.path == '/api/health') {
        healthCalls += 1;
        if (healthCalls < 3) {
          return const HttpResponseData(statusCode: 503, body: '{"detail":"Service starting"}');
        }
        return const HttpResponseData(statusCode: 200, body: '{"ok":true,"protocol_version":"1.1.0","telemetry_batches":0}');
      }
      if (uri.path == '/api/auth/login') {
        final decoded = jsonDecode(body ?? '{}') as Map<String, dynamic>;
        if (decoded['password'] == 'WrongPass!') {
          badLoginCalls += 1;
          return const HttpResponseData(statusCode: 401, body: '{"detail":"Incorrect email or password"}');
        }
        loginCalls += 1;
        if (loginCalls == 1) {
          throw const ApiException(
            statusCode: 408,
            message: 'Cold start timeout',
            isTimeout: true,
            errorKind: ApiErrorKind.timeout,
          );
        }
        return const HttpResponseData(
          statusCode: 200,
          body: '{"token":"tok-cloud-2","user_id":2,"email":"staging.patient1@cardiocore.test","name":"Staging Patient One"}',
        );
      }
      return const HttpResponseData(statusCode: 404, body: '{}');
    });

    final client = BackendApiClient(
      config: const BackendConfig.cloudStaging(),
      transport: transport,
      retryBaseDelay: const Duration(milliseconds: 2),
    );

    final h = await client.checkHealth();
    expect(h['ok'], isTrue);
    expect(healthCalls, 3);

    await expectLater(
      client.login(email: 'staging.patient1@cardiocore.test', password: 'WrongPass!'),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 401)),
    );
    expect(badLoginCalls, 1);

    final loginRes = await client.login(
      email: 'staging.patient1@cardiocore.test',
      password: 'ValidCloudPassword!',
    );
    expect(loginCalls, 2);
    expect(loginRes['user_id'], 2);
    expect(client.hasToken, isTrue);
  });

  test('Expired saved session recovers cleanly on startup without dropping queued telemetry', () async {
    final tmpDir = await Directory.systemTemp.createTemp('cc_stage5_expiry_');
    try {
      final queue = OfflineTelemetryQueue(overrideDir: tmpDir)
        ..savedBaseUrl = 'https://cardiocoreedge-api.onrender.com'
        ..savedToken = 'expired-tok'
        ..savedUserId = 2
        ..savedUserEmail = 'staging.patient1@cardiocore.test'
        ..savedUserName = 'Staging Patient One';
      await queue.saveMeta();
      await queue.enqueue(
        const TelemetryBatchPayload(
          batchId: 'cloud-b-1',
          deviceId: 'esp32',
          sessionId: 'esp32c3-cloud-1',
          sequenceNumber: 1,
          startTimestamp: 100.0,
          endTimestamp: 105.0,
          mobileReceivedTimestamp: 105.1,
          signalQuality: 'GOOD',
          ecgSamples: [12.0, -8.0, 20.0],
          sampleCount: 3,
          packetCount: 1,
          sensorAvailability: {'ecg': true, 'motion': true, 'hr': false, 'hrv': false, 'spo2': false},
          ownerBackendUrl: 'https://cardiocoreedge-api.onrender.com',
          ownerUserId: 2,
          ownerUserEmail: 'staging.patient1@cardiocore.test',
        ),
      );

      bool uploaded = false;
      final transport = _FnHttpTransport((method, uri, headers, body) async {
        final auth = headers['Authorization'] ?? '';
        if (uri.path == '/api/health') {
          return const HttpResponseData(statusCode: 200, body: '{"ok":true,"protocol_version":"1.1.0","telemetry_batches":0}');
        }
        if (uri.path == '/api/me') {
          if (auth == 'Bearer expired-tok') {
            return const HttpResponseData(statusCode: 401, body: '{"detail":"Session expired"}');
          }
          return const HttpResponseData(statusCode: 200, body: '{"user_id":2,"email":"staging.patient1@cardiocore.test","name":"Staging Patient One","role":"patient"}');
        }
        if (uri.path == '/api/auth/login') {
          return const HttpResponseData(
            statusCode: 200,
            body: '{"token":"fresh-cloud-tok","user_id":2,"email":"staging.patient1@cardiocore.test","name":"Staging Patient One"}',
          );
        }
        if (uri.path == '/api/telemetry/batch' && auth == 'Bearer fresh-cloud-tok') {
          uploaded = true;
          return const HttpResponseData(statusCode: 200, body: '{"ok":true,"status":"ACK"}');
        }
        return const HttpResponseData(statusCode: 200, body: '{"ok":true,"batches":[],"measurements":[]}');
      });

      final client = BackendApiClient(
        config: const BackendConfig.cloudStaging(),
        transport: transport,
        retryBaseDelay: const Duration(milliseconds: 2),
      );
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
      for (int wait = 0; wait < 40 && (notifier.state.reachabilityStatus == BackendReachabilityStatus.checking || notifier.state.reachabilityStatus == BackendReachabilityStatus.unconfigured); wait++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }

      // Startup /api/me 401 clears invalid token & prompts re-login while preserving pending batch!
      expect(notifier.state.isAuthenticated, isFalse);
      expect(notifier.state.reachabilityStatus, BackendReachabilityStatus.authRequired);
      expect(client.hasToken, isFalse);
      expect(queue.pendingCount, 1);

      // Re-authenticating as user_id=2 restores session and flushes pending batch cleanly.
      final okLogin = await notifier.login(
        email: 'staging.patient1@cardiocore.test',
        password: 'RecoveredPassword!99',
      );
      expect(okLogin, isTrue);
      expect(notifier.state.isAuthenticated, isTrue);
      expect(notifier.state.reachabilityStatus, BackendReachabilityStatus.connected);
      expect(uploaded, isTrue);
      expect(queue.pendingCount, 0);

      // Logout clears token & fails closed afterwards.
      await notifier.logout();
      expect(notifier.state.isAuthenticated, isFalse);
      expect(client.hasToken, isFalse);

      // Digital twin cloud schema parsing preserves safety gates and 40/32 factor counts.
      client.setToken('fresh-cloud-tok');
      final twinTransport = _FnHttpTransport((method, uri, headers, body) async {
        if (uri.path == '/api/twin/current') {
          return HttpResponseData(
            statusCode: 200,
            body: jsonEncode({
              'ok': true,
              'has_profile': false,
              'baseline': {'overall_status': 'INSUFFICIENT_DATA', 'warmup_samples': 14, 'channels': {}},
              'sufficiency': {'status': 'INSUFFICIENT_DATA', 'capable_of_biomarker_inference': false, 'reason': 'No telemetry'},
              'factor_provenance': {'total_factors': 72, 'active_factors': 70, 'retired_factors': 2, 'current_scope_count': 40, 'future_scope_count': 32},
              'twin_state': null,
            }),
          );
        }
        return const HttpResponseData(statusCode: 200, body: '{"ok":true}');
      });
      final twinClient = BackendApiClient(config: const BackendConfig.cloudStaging(), transport: twinTransport)..setToken('fresh-cloud-tok');
      final twinNotifier = DigitalTwinNotifier(twinClient, false);
      await twinNotifier.syncFromBackend();
      expect(twinNotifier.state.capableOfBiomarkers, isFalse);
      expect(twinNotifier.state.factorProvenance['current_scope_count'], 40);
      twinNotifier.dispose();

      notifier.dispose();
      await sync.dispose();
      repo.dispose();
      mockBle.dispose();
      await queue.flushPendingWrites();
    } finally {
      if (await tmpDir.exists()) {
        try {
          await tmpDir.delete(recursive: true);
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tmpDir.delete(recursive: true);
        }
      }
    }
  });
}
