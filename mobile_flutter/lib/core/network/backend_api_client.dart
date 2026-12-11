import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// High-level error category so UI and logs distinguish URL syntax errors,
/// security policy restrictions, network failures, and backend unavailability.
enum ApiErrorKind {
  invalidUrl,
  securityRestriction,
  networkFailure,
  backendUnavailable,
  timeout,
  authentication,
  clientError,
  unknown,
}

/// Structured error raised by [BackendApiClient].
class ApiException implements Exception {
  final int statusCode;
  final String message;
  final dynamic data;
  final bool isNetworkError;
  final bool isTimeout;
  final ApiErrorKind errorKind;

  const ApiException({
    required this.statusCode,
    required this.message,
    this.data,
    this.isNetworkError = false,
    this.isTimeout = false,
    this.errorKind = ApiErrorKind.unknown,
  });

  bool get isRetryable =>
      isNetworkError || isTimeout || statusCode == 408 || statusCode == 429 || statusCode >= 500;

  @override
  String toString() => 'ApiException($statusCode, ${errorKind.name}): $message';
}

class HttpResponseData {
  final int statusCode;
  final String body;

  const HttpResponseData({required this.statusCode, required this.body});
}

/// Injectable HTTP transport abstraction enabling deterministic tests without sockets.
abstract class HttpTransport {
  Future<HttpResponseData> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    String? body,
    required Duration connectTimeout,
    required Duration requestTimeout,
  });

  void close();
}

class DartIoHttpTransport implements HttpTransport {
  final HttpClient _client = HttpClient();

  @override
  Future<HttpResponseData> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    String? body,
    required Duration connectTimeout,
    required Duration requestTimeout,
  }) async {
    _client.connectionTimeout = connectTimeout;
    try {
      final req = await _client.openUrl(method, uri).timeout(connectTimeout);
      headers.forEach(req.headers.set);
      if (body != null) {
        final bytes = utf8.encode(body);
        req.headers.contentLength = bytes.length;
        req.add(bytes);
      }
      final resp = await req.close().timeout(requestTimeout);
      final text = await utf8.decoder.bind(resp).join().timeout(requestTimeout);
      return HttpResponseData(statusCode: resp.statusCode, body: text);
    } on TimeoutException {
      final hint = uri.scheme.toLowerCase() == 'https'
          ? 'If using Render Free cloud hosting, server cold start may take up to 50s — please retry in a moment.'
          : 'Verify your backend server is running and reachable on port 8001.';
      throw ApiException(
        statusCode: 408,
        message: 'Connection or request timed out contacting ${uri.host}. $hint',
        isTimeout: true,
        errorKind: ApiErrorKind.timeout,
      );
    } on SocketException catch (e) {
      final msgLower = e.message.toLowerCase();
      if (msgLower.contains('cleartext')) {
        throw const ApiException(
          statusCode: 0,
          message: 'Android blocked plain HTTP cleartext traffic in this production build. Use HTTPS or rebuild with -PlocalHttpDev=true.',
          isNetworkError: false,
          errorKind: ApiErrorKind.securityRestriction,
        );
      }
      if (msgLower.contains('connection refused') || msgLower.contains('econnrefused')) {
        final portStr = uri.hasPort ? ':${uri.port}' : '';
        throw ApiException(
          statusCode: 0,
          message: 'Backend server unavailable at ${uri.host}$portStr (connection refused). Ensure backend is running and reachable.',
          isNetworkError: true,
          errorKind: ApiErrorKind.backendUnavailable,
        );
      }
      final netHint = uri.scheme.toLowerCase() == 'https'
          ? 'Check internet connectivity or retry while the cloud server wakes up.'
          : 'Ensure phone and laptop share the same Wi-Fi LAN.';
      throw ApiException(
        statusCode: 0,
        message: 'Network failure reaching ${uri.host}: ${e.message}. $netHint',
        isNetworkError: true,
        errorKind: ApiErrorKind.networkFailure,
      );
    } on HttpException catch (e) {
      throw ApiException(
        statusCode: 0,
        message: 'Backend HTTP transport failure: ${e.message}',
        isNetworkError: true,
        errorKind: ApiErrorKind.networkFailure,
      );
    }
  }

  @override
  void close() {
    _client.close(force: true);
  }
}

class BackendConfig {
  static const String cloudStagingUrl = 'https://cardiocoreedge-api.onrender.com';
  static const String envBackendUrl = String.fromEnvironment(
    'CARDIOCORE_BACKEND_URL',
    defaultValue: cloudStagingUrl,
  );
  static const bool envAllowLocalHttp = bool.fromEnvironment(
    'CARDIOCORE_ALLOW_LOCAL_HTTP',
    defaultValue: true,
  );

  final String baseUrl;
  final Duration connectTimeout;
  final Duration requestTimeout;
  final int uploadIntervalSeconds;
  final bool autoSyncEnabled;
  final bool allowLocalHttp;

  const BackendConfig({
    this.baseUrl = '',
    this.connectTimeout = const Duration(seconds: 15),
    this.requestTimeout = const Duration(seconds: 35),
    this.uploadIntervalSeconds = 5,
    this.autoSyncEnabled = true,
    this.allowLocalHttp = true,
  });

  /// Strict HTTPS-only configuration for production deployments.
  const BackendConfig.production({
    this.baseUrl = cloudStagingUrl,
    this.connectTimeout = const Duration(seconds: 15),
    this.requestTimeout = const Duration(seconds: 40),
    this.uploadIntervalSeconds = 5,
    this.autoSyncEnabled = true,
  }) : allowLocalHttp = false;

  /// Cloud staging configuration retaining local LAN HTTP override capability.
  const BackendConfig.cloudStaging({
    this.baseUrl = envBackendUrl,
    this.connectTimeout = const Duration(seconds: 15),
    this.requestTimeout = const Duration(seconds: 40),
    this.uploadIntervalSeconds = 5,
    this.autoSyncEnabled = true,
    this.allowLocalHttp = envAllowLocalHttp,
  });

  bool get isCloudHttps => baseUrl.trim().toLowerCase().startsWith('https://');

  BackendConfig copyWith({
    String? baseUrl,
    Duration? connectTimeout,
    Duration? requestTimeout,
    int? uploadIntervalSeconds,
    bool? autoSyncEnabled,
    bool? allowLocalHttp,
  }) {
    return BackendConfig(
      baseUrl: baseUrl ?? this.baseUrl,
      connectTimeout: connectTimeout ?? this.connectTimeout,
      requestTimeout: requestTimeout ?? this.requestTimeout,
      uploadIntervalSeconds: uploadIntervalSeconds ?? this.uploadIntervalSeconds,
      autoSyncEnabled: autoSyncEnabled ?? this.autoSyncEnabled,
      allowLocalHttp: allowLocalHttp ?? this.allowLocalHttp,
    );
  }
}

/// Production-structured FastAPI HTTP Client with URL validation, Bearer auth,
/// timeouts, and exponential backoff retry support.
class BackendApiClient {
  BackendConfig _config;
  final HttpTransport _transport;
  String? _token;
  final Duration retryBaseDelay;

  BackendApiClient({
    BackendConfig? config,
    HttpTransport? transport,
    this.retryBaseDelay = const Duration(milliseconds: 500),
  })  : _config = config ?? const BackendConfig(),
        _transport = transport ?? DartIoHttpTransport();

  BackendConfig get config => _config;
  String? get token => _token;
  bool get hasToken => _token != null && _token!.isNotEmpty;
  bool get isConfigured => _config.baseUrl.trim().isNotEmpty;

  void updateConfig(BackendConfig next) {
    _config = next;
  }

  void setBaseUrl(String rawUrl) {
    final normalized = normalizeAndValidateUrl(
      rawUrl,
      allowLocalHttp: _config.allowLocalHttp,
    );
    _config = _config.copyWith(baseUrl: normalized);
  }

  void setToken(String? token) {
    _token = (token != null && token.trim().isNotEmpty) ? token.trim() : null;
  }

  static final RegExp _invisibleOrZeroWidthRe = RegExp(r'[\u200B-\u200D\uFEFF\u00A0]');
  static final RegExp _ipv4SegmentRe = RegExp(r'^\d{1,3}$');
  static final RegExp _ipv4LikeRe = RegExp(r'^[\d.]+$');

  /// Sanitizes user-entered URL strings by trimming whitespace and stripping
  /// zero-width / non-breaking copy-paste artifacts.
  static String sanitizeUrlInput(String rawUrl) {
    return rawUrl.replaceAll(_invisibleOrZeroWidthRe, '').trim();
  }

  /// Parses an IPv4 dotted-quad into 4 integer octets `[0..255]`, or returns null.
  /// Rejects malformed segments, leading signs, and ambiguous multi-digit leading zeros.
  static List<int>? parseIpv4Octets(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return null;
    final octets = <int>[];
    for (final part in parts) {
      if (!_ipv4SegmentRe.hasMatch(part)) return null;
      if (part.length > 1 && part.startsWith('0')) return null;
      final value = int.tryParse(part);
      if (value == null || value < 0 || value > 255) return null;
      octets.add(value);
    }
    return octets;
  }

  /// Returns true strictly for RFC1918 private IPv4 ranges:
  /// - 10.0.0.0/8       (10.0.0.0 - 10.255.255.255)
  /// - 172.16.0.0/12    (172.16.0.0 - 172.31.255.255)
  /// - 192.168.0.0/16   (192.168.0.0 - 192.168.255.255)
  static bool isRfc1918PrivateIpv4(List<int> octets) {
    if (octets.length != 4) return false;
    final a = octets[0];
    final b = octets[1];
    if (a == 10) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 192 && b == 168) return true;
    return false;
  }

  /// Checks whether a host belongs to RFC1918 private IPv4 ranges or loopback
  /// hosts permitted for local HTTP development. Public servers MUST use HTTPS.
  static bool isPrivateLanOrLoopbackHost(String host) {
    final lower = sanitizeUrlInput(host).toLowerCase();
    if (lower == 'localhost') return true;
    final octets = parseIpv4Octets(lower);
    if (octets == null) return false;
    if (octets[0] == 127) return true; // 127.0.0.0/8 loopback
    return isRfc1918PrivateIpv4(octets);
  }

  /// Parses, normalizes, and validates the backend server URL.
  /// - Trims whitespace and invisible paste characters.
  /// - Accepts all RFC1918 private IPv4 addresses + loopback over HTTP only when
  ///   [allowLocalHttp] is true (local development).
  /// - Enforces HTTPS for public IPs, public domains, and whenever [allowLocalHttp] is false.
  static String normalizeAndValidateUrl(
    String rawUrl, {
    bool allowLocalHttp = true,
  }) {
    final cleaned = sanitizeUrlInput(rawUrl).replaceFirst(RegExp(r'/+$'), '');
    if (cleaned.isEmpty) return '';

    final uri = Uri.tryParse(cleaned);
    if (uri == null ||
        !uri.hasScheme ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw const ApiException(
        statusCode: 0,
        errorKind: ApiErrorKind.invalidUrl,
        message: 'Invalid backend URL. Enter http://<LAN-IP>:8000 (e.g. http://10.248.209.151:8000) or https://your-domain.',
      );
    }

    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw ApiException(
        statusCode: 0,
        errorKind: ApiErrorKind.invalidUrl,
        message: "Unsupported URL scheme '$scheme'. Use http:// (local LAN only) or https://.",
      );
    }

    final host = uri.host.toLowerCase();
    if (_ipv4LikeRe.hasMatch(host) && parseIpv4Octets(host) == null) {
      throw ApiException(
        statusCode: 0,
        errorKind: ApiErrorKind.invalidUrl,
        message: "Invalid IPv4 address '$host'. Expected 4 octets between 0 and 255.",
      );
    }

    // Validate explicit port syntax if ':' appears after host/bracket
    final authority = uri.authority;
    final searchStart = authority.contains(']') ? authority.indexOf(']') + 1 : 0;
    final colonIdx = authority.lastIndexOf(':');
    int? explicitPort;
    if (colonIdx >= searchStart) {
      final portStr = authority.substring(colonIdx + 1);
      final parsedPort = int.tryParse(portStr);
      if (parsedPort == null || parsedPort < 1 || parsedPort > 65535) {
        throw const ApiException(
          statusCode: 0,
          errorKind: ApiErrorKind.invalidUrl,
          message: 'Invalid port number in backend URL (must be between 1 and 65535).',
        );
      }
      explicitPort = parsedPort;
    }

    if (scheme == 'http') {
      if (!allowLocalHttp) {
        throw const ApiException(
          statusCode: 0,
          errorKind: ApiErrorKind.securityRestriction,
          message: 'Plain HTTP is disabled in production configuration; HTTPS is required.',
        );
      }
      if (!isPrivateLanOrLoopbackHost(host)) {
        throw ApiException(
          statusCode: 0,
          errorKind: ApiErrorKind.securityRestriction,
          message: "Plain HTTP is restricted to local RFC1918 LAN IPv4 ranges (10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16) or localhost; '$host' requires HTTPS.",
        );
      }
    }

    return Uri(
      scheme: scheme,
      host: host,
      port: explicitPort,
    ).toString();
  }

  Uri _buildUri(String path) {
    final base = _config.baseUrl.trim();
    if (base.isEmpty) {
      throw const ApiException(
        statusCode: 0,
        message: 'Backend server URL is not configured.',
        isNetworkError: true,
      );
    }
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$base$cleanPath');
  }

  Future<Map<String, dynamic>> _requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    int maxAttempts = 1,
    bool requireAuth = true,
  }) async {
    if (requireAuth && !hasToken) {
      throw const ApiException(
        statusCode: 401,
        message: 'Not signed in. Authenticate with backend first.',
      );
    }

    final uri = _buildUri(path);
    final headers = <String, String>{
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
      if (hasToken) 'Authorization': 'Bearer $_token',
    };
    final encodedBody = body != null ? jsonEncode(body) : null;

    ApiException? lastErr;
    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        final resp = await _transport.send(
          method: method,
          uri: uri,
          headers: headers,
          body: encodedBody,
          connectTimeout: _config.connectTimeout,
          requestTimeout: _config.requestTimeout,
        );

        dynamic decoded;
        try {
          decoded = resp.body.isNotEmpty ? jsonDecode(resp.body) : <String, dynamic>{};
        } catch (_) {
          decoded = {'raw': resp.body};
        }

        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          if (decoded is Map<String, dynamic>) return decoded;
          return {'data': decoded};
        }

        String msg = 'HTTP ${resp.statusCode}';
        if (decoded is Map<String, dynamic>) {
          final detail = decoded['detail'];
          if (detail is String) {
            msg = detail;
          } else if (detail is List) {
            msg = detail
                .map((e) => e is Map ? (e['msg']?.toString() ?? e.toString()) : e.toString())
                .join(', ');
          }
        }
        final errKind = resp.statusCode == 401 || resp.statusCode == 403
            ? ApiErrorKind.authentication
            : (resp.statusCode >= 502 && resp.statusCode <= 504
                ? ApiErrorKind.backendUnavailable
                : (resp.statusCode >= 400 && resp.statusCode < 500
                    ? ApiErrorKind.clientError
                    : ApiErrorKind.unknown));
        final err = ApiException(
          statusCode: resp.statusCode,
          message: msg,
          data: decoded,
          errorKind: errKind,
        );
        if (!err.isRetryable || attempt == maxAttempts) {
          throw err;
        }
        lastErr = err;
      } on ApiException catch (e) {
        if (!e.isRetryable || attempt == maxAttempts) {
          rethrow;
        }
        lastErr = e;
      }

      final delayMs = retryBaseDelay.inMilliseconds * (1 << (attempt - 1));
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    }

    throw lastErr ?? const ApiException(statusCode: 0, message: 'Unknown HTTP error');
  }

  Future<Map<String, dynamic>> checkHealth({int maxAttempts = 3}) {
    return _requestJson('GET', '/api/health', requireAuth: false, maxAttempts: maxAttempts);
  }

  Future<Map<String, dynamic>> checkReadiness({int maxAttempts = 2}) {
    return _requestJson('GET', '/api/health/ready', requireAuth: false, maxAttempts: maxAttempts);
  }

  Future<Map<String, dynamic>> signup({
    required String email,
    required String name,
    required String password,
  }) async {
    final res = await _requestJson(
      'POST',
      '/api/auth/signup',
      body: {'email': email, 'name': name, 'password': password},
      requireAuth: false,
    );
    if (res['token'] is String) {
      setToken(res['token'] as String);
    }
    return res;
  }

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
    int maxAttempts = 2,
  }) async {
    final res = await _requestJson(
      'POST',
      '/api/auth/login',
      body: {'email': email, 'password': password},
      requireAuth: false,
      maxAttempts: maxAttempts,
    );
    if (res['token'] is String) {
      setToken(res['token'] as String);
    }
    return res;
  }

  Future<void> logout() async {
    try {
      if (hasToken && isConfigured) {
        await _requestJson('POST', '/api/auth/logout', body: {});
      }
    } finally {
      setToken(null);
    }
  }

  Future<Map<String, dynamic>> getMe() =>
      _requestJson('GET', '/api/me', maxAttempts: 2);

  Future<Map<String, dynamic>> saveProfile(Map<String, dynamic> profile) {
    return _requestJson('PUT', '/api/profile', body: profile);
  }

  Future<Map<String, dynamic>> uploadTelemetryBatch(
    Map<String, dynamic> payload, {
    int maxAttempts = 3,
  }) {
    return _requestJson(
      'POST',
      '/api/telemetry/batch',
      body: payload,
      maxAttempts: maxAttempts,
    );
  }

  Future<Map<String, dynamic>> getRecentTelemetry({int limit = 20}) {
    return _requestJson('GET', '/api/telemetry/recent?limit=$limit');
  }

  Future<Map<String, dynamic>> getTelemetrySummary() {
    return _requestJson('GET', '/api/telemetry/summary');
  }

  Future<Map<String, dynamic>> getSessionEcgAnalysis(
    String sessionId, {
    double? notchHz = 50.0,
    bool persist = true,
    int maxPoints = 6000,
  }) {
    final notchParam = notchHz != null ? 'notch_hz=${notchHz.round()}&' : '';
    return _requestJson(
      'GET',
      '/api/telemetry/session/${Uri.encodeComponent(sessionId)}/ecg-analysis?${notchParam}persist=$persist&max_points=$maxPoints',
    );
  }

  Future<Map<String, dynamic>> getDerivedEcgMeasurements({
    String? sessionId,
    String? measurementType,
    int limit = 20,
    int offset = 0,
  }) {
    final params = <String>['limit=$limit', 'offset=$offset'];
    if (sessionId != null && sessionId.isNotEmpty) {
      params.add('session_id=${Uri.encodeComponent(sessionId)}');
    }
    if (measurementType != null && measurementType.isNotEmpty) {
      params.add('measurement_type=${Uri.encodeComponent(measurementType)}');
    }
    return _requestJson('GET', '/api/telemetry/derived?${params.join('&')}');
  }

  Future<Map<String, dynamic>> uploadPpgBatch(
    Map<String, dynamic> payload, {
    int maxAttempts = 2,
  }) {
    return _requestJson(
      'POST',
      '/api/telemetry/ppg/batch',
      body: payload,
      maxAttempts: maxAttempts,
    );
  }

  Future<Map<String, dynamic>> getPpgSessionAnalysis(
    String sessionId, {
    bool persist = true,
    int maxPoints = 4000,
  }) {
    return _requestJson(
      'GET',
      '/api/telemetry/ppg/session/${Uri.encodeComponent(sessionId)}/analysis?persist=$persist&max_points=$maxPoints',
    );
  }

  Future<Map<String, dynamic>> getDerivedPpgMeasurements({
    String? sessionId,
    String? measurementType,
    int limit = 20,
    int offset = 0,
  }) {
    final params = <String>['limit=$limit', 'offset=$offset'];
    if (sessionId != null && sessionId.isNotEmpty) {
      params.add('session_id=${Uri.encodeComponent(sessionId)}');
    }
    if (measurementType != null && measurementType.isNotEmpty) {
      params.add('measurement_type=${Uri.encodeComponent(measurementType)}');
    }
    return _requestJson('GET', '/api/telemetry/ppg/derived?${params.join('&')}');
  }

  Future<Map<String, dynamic>> getEcgPpgCorrelation(String sessionId) {
    return _requestJson(
      'GET',
      '/api/telemetry/ecg-ppg-correlation/${Uri.encodeComponent(sessionId)}',
    );
  }

  Future<Map<String, dynamic>> getCurrentTwin() {
    return _requestJson('GET', '/api/twin/current', maxAttempts: 2);
  }

  Future<Map<String, dynamic>> getTwinIntelligence() {
    return _requestJson('GET', '/api/twin/intelligence', maxAttempts: 2);
  }

  Future<Map<String, dynamic>> getTwinLabs({int limit = 50, int offset = 0}) {
    return _requestJson('GET', '/api/twin/labs?limit=$limit&offset=$offset');
  }

  Future<Map<String, dynamic>> recordTwinLab({
    required String biomarkerKey,
    required double value,
    String sourceName = 'mobile_entry',
    String? notes,
  }) {
    return _requestJson(
      'POST',
      '/api/twin/labs',
      body: {
        'biomarker_key': biomarkerKey,
        'value': value,
        'source_name': sourceName,
        if (notes != null && notes.isNotEmpty) 'notes': notes,
      },
    );
  }

  Future<Map<String, dynamic>> getTwinAnomalies({int limit = 25, int offset = 0}) {
    return _requestJson('GET', '/api/twin/anomalies?limit=$limit&offset=$offset');
  }

  Future<Map<String, dynamic>> getTwinMedications({bool activeOnly = false}) {
    return _requestJson('GET', '/api/twin/medications?active_only=$activeOnly');
  }

  Future<Map<String, dynamic>> recordTwinMedication({
    required String medicationName,
    String medicationClass = 'other',
    String? dose,
    String? frequency,
    bool isActive = true,
  }) {
    return _requestJson(
      'POST',
      '/api/twin/medications',
      body: {
        'medication_name': medicationName,
        'medication_class': medicationClass,
        if (dose != null && dose.isNotEmpty) 'dose': dose,
        if (frequency != null && frequency.isNotEmpty) 'frequency': frequency,
        'is_active': isActive,
      },
    );
  }

  Future<Map<String, dynamic>> getTelemetrySessions({int limit = 20, int offset = 0}) {
    return _requestJson('GET', '/api/telemetry/sessions?limit=$limit&offset=$offset');
  }

  Future<Map<String, dynamic>> getConsents() {
    return _requestJson('GET', '/api/consents');
  }

  Future<Map<String, dynamic>> getVerifiedDoctors({String search = '', int limit = 25}) {
    final qs = search.trim().isNotEmpty ? '&search=${Uri.encodeQueryComponent(search.trim())}' : '';
    return _requestJson('GET', '/api/doctors/verified?limit=$limit$qs');
  }

  Future<Map<String, dynamic>> grantConsent({
    int? doctorId,
    String? doctorEmail,
    required String scope,
  }) {
    return _requestJson(
      'POST',
      '/api/consents/grant',
      body: {
        'doctor_id': ?doctorId,
        if (doctorEmail != null && doctorEmail.isNotEmpty) 'doctor_email': doctorEmail,
        'scope': scope,
      },
    );
  }

  Future<Map<String, dynamic>> revokeConsent({int? doctorId, String? doctorEmail}) {
    return _requestJson(
      'POST',
      '/api/consents/revoke',
      body: {
        'doctor_id': ?doctorId,
        if (doctorEmail != null && doctorEmail.isNotEmpty) 'doctor_email': doctorEmail,
      },
    );
  }

  Future<Map<String, dynamic>> assimilateTelemetry({int windowSeconds = 300}) {
    return _requestJson(
      'POST',
      '/api/twin/assimilate',
      body: {'window': windowSeconds},
    );
  }

  Future<Map<String, dynamic>> resetBaseline() {
    return _requestJson('POST', '/api/twin/baseline/reset', body: {});
  }

  Future<Map<String, dynamic>> applyRetention({double maxAgeDays = 30.0}) {
    return _requestJson(
      'POST',
      '/api/telemetry/retention',
      body: {'maxAgeDays': maxAgeDays},
    );
  }

  Future<Map<String, dynamic>> deleteAllTelemetry() {
    return _requestJson('DELETE', '/api/telemetry/all');
  }

  void dispose() {
    _transport.close();
  }
}
