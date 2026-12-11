import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_flutter/core/network/backend_api_client.dart';
import 'package:mobile_flutter/core/state/digital_twin_provider.dart';

class _MockHttpTransport implements HttpTransport {
  final Future<HttpResponseData> Function(
    String method,
    Uri uri,
    Map<String, String> headers,
    String? body,
  ) handler;

  _MockHttpTransport(this.handler);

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
  group('Phase H DigitalTwinNotifier & Phase H Intelligence Sync', () {
    test('parses phase_h_intelligence and keeps physiological vitals gated when safety is not validated', () async {
      final transport = _MockHttpTransport((method, uri, headers, body) async {
        if (uri.path == '/api/twin/current') {
          return HttpResponseData(
            statusCode: 200,
            body: jsonEncode({
              'ok': true,
              'baseline': {
                'overall_status': 'WARMING_UP',
                'warmup_samples': 14,
                'channels': {
                  'motion_index': {'mean': 0.02, 'std': 0.004, 'n': 10, 'status': 'WARMING_UP'},
                  'resting_heart_rate': {'mean': null, 'std': null, 'n': 0, 'status': 'INSUFFICIENT_DATA'},
                  'hrv_rmssd': {'mean': null, 'std': null, 'n': 0, 'status': 'INSUFFICIENT_DATA'},
                  'spo2': {'mean': null, 'std': null, 'n': 0, 'status': 'INSUFFICIENT_DATA'},
                },
              },
              'sufficiency': {
                'status': 'PARTIAL_HARDWARE_ONLY',
                'capable_of_biomarker_inference': false,
                'measured_channels': ['ecg_raw_adc', 'imu_motion'],
                'unavailable_channels': ['resting_heart_rate', 'hrv_rmssd', 'spo2'],
                'reason': 'Awaiting Phase G safety validation.',
              },
              'factor_provenance': {'active_factors': 70, 'retired_factors': 2, 'retired_ids': ['F34', 'F35']},
              'phase_h_intelligence': {
                'lab_biomarker_panel': {
                  'entered_count': 1,
                  'total_supported': 12,
                  'panel': {
                    'total_cholesterol': {'label': 'Total Cholesterol (TC)', 'value': 195.0, 'unit': 'mg/dL', 'abnormal_flag': 'NORMAL'}
                  },
                },
                'anomalies': {'recent': []},
                'explainability': {'available': true, 'narrative': 'Real profile + cholesterol summary.'},
              },
            }),
          );
        }
        if (uri.path == '/api/twin/labs' && method == 'POST') {
          return HttpResponseData(
            statusCode: 200,
            body: jsonEncode({'ok': true, 'item': {'biomarker_key': 'hdl_cholesterol', 'value': 55.0}}),
          );
        }
        return const HttpResponseData(statusCode: 404, body: '{}');
      });

      final api = BackendApiClient(
        config: const BackendConfig(baseUrl: 'http://127.0.0.1:8001', allowLocalHttp: true),
        transport: transport,
      )..setToken('tok-h');
      final notifier = DigitalTwinNotifier(api, false);

      await notifier.syncFromBackend();
      expect(notifier.state.capableOfBiomarkers, isFalse);
      expect(notifier.state.twin, isNull);
      expect(notifier.state.phaseHIntelligence['lab_biomarker_panel']['entered_count'], 1);

      final saved = await notifier.recordLabResult(biomarkerKey: 'hdl_cholesterol', value: 55.0);
      expect(saved, isTrue);
    });

    test('demo mode ignores recordLabResult to preserve isolation from live backend', () async {
      final notifier = DigitalTwinNotifier(null, true);
      final ok = await notifier.recordLabResult(biomarkerKey: 'total_cholesterol', value: 200.0);
      expect(ok, isFalse);
      expect(notifier.state.isDemo, isTrue);
    });
  });
}
