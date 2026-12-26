import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:path_provider/path_provider.dart';
import '../models/chat_models.dart';
import '../utils/call_history_utils.dart';

typedef UploadProgressCallback = void Function(double progress);

class UploadCancelledException implements Exception {
  const UploadCancelledException();

  @override
  String toString() => 'Upload cancelled.';
}

class _ProgressMultipartRequest extends http.MultipartRequest {
  _ProgressMultipartRequest(
    String method,
    Uri url, {
    this.onProgress,
    this.shouldCancel,
  }) : super(method, url);

  final UploadProgressCallback? onProgress;
  final bool Function()? shouldCancel;

  @override
  http.ByteStream finalize() {
    final total = contentLength;
    final source = super.finalize();
    var sent = 0;
    return http.ByteStream(() async* {
      await for (final chunk in source) {
        if (shouldCancel?.call() == true) {
          throw const UploadCancelledException();
        }
        sent += chunk.length;
        if (total > 0) {
          onProgress?.call((sent / total).clamp(0.0, 1.0).toDouble());
        }
        yield chunk;
      }
    }());
  }
}

/// REST API service for the shared novyn-chat backend (server.js).
///
/// Identity model: username-based (not Firebase UID).
/// Auth: cookie-based JWT issued by novyn-chat's /api/auth/* endpoints.
/// All requests that need auth must include credentials (cookies are handled
/// by the browser on web; on mobile we forward the Set-Cookie header manually
/// using [_sessionCookie]).
class ApiService {
  /// Incremented after the backend confirms a call-log write.
  /// Screens can listen without polling or depending on route ownership.
  static final ValueNotifier<int> callLogsRevision = ValueNotifier<int>(0);

  // ── Server URL ─────────────────────────────────────────────────────────────
  /// The production backend used by release APKs.
  ///
  /// Override it for local work without editing source code:
  /// `flutter run --dart-define=NOVYN_API_URL=http://10.0.2.2:3000`
  /// A physical device should use the development machine's LAN address.
  static const String baseUrl = String.fromEnvironment(
    'NOVYN_API_URL',
    defaultValue: 'https://novyn-live.onrender.com',
  );

  // Keep authentication failures visible instead of allowing indefinite spinners.
  static const Duration csrfBootstrapRequestTimeout = Duration(seconds: 8);
  static const Duration signInRequestTimeout = Duration(seconds: 25);

  // Holds the raw cookie string received from Set-Cookie after sign-in.
  // Flutter's http package does not persist cookies automatically on mobile,
  // so we store and forward them manually.
  static String? _sessionCookie;
  static String? _csrfToken;
  static int _sessionCredentialRevision = 0;
  static Future<void> _sessionStorageWriteTail = Future<void>.value();
  static Future<void>? _csrfBootstrapInFlight;
  // Widgets with session-protected media can retry when the cookie jar changes.
  static final ValueNotifier<int> sessionRevision = ValueNotifier<int>(0);

  static void _notifySessionRevision() {
    _sessionCredentialRevision++;
    sessionRevision.value++;
  }
  static bool _sessionStorageInitialized = false;
  static Future<bool>? _sessionStorageLoad;
  static bool get sessionStorageInitialized => _sessionStorageInitialized;
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      resetOnError: false,
      migrateWithBackup: true,
    ),
  );
  static const String _sessionCookieKey = 'novyn_auth_cookie_v1';
  static const String _csrfTokenKey = 'novyn_csrf_token_v1';

  static Future<bool> initializeSessionStorage() async {
    if (_sessionStorageInitialized) return true;
    final pending = _sessionStorageLoad;
    if (pending != null) return pending;

    final loading = _readSessionStorage();
    _sessionStorageLoad = loading;
    try {
      return await loading;
    } finally {
      if (identical(_sessionStorageLoad, loading)) {
        _sessionStorageLoad = null;
      }
    }
  }

  static Future<bool> _readSessionStorage() async {
    try {
      // Wait for pending writes, then protect the in-memory jar from an older
      // disk snapshot if a login/refresh/logout completes during these reads.
      await _sessionStorageWriteTail;
      final revisionBeforeRead = _sessionCredentialRevision;
      final cookie = await _secureStorage.read(key: _sessionCookieKey);
      final csrf = await _secureStorage.read(key: _csrfTokenKey);
      if (revisionBeforeRead != _sessionCredentialRevision) {
        // A newer credential update won while Keystore reads were in flight.
        // Wait for its serialized write before reporting storage as ready.
        await _sessionStorageWriteTail;
        _sessionStorageInitialized = true;
        return true;
      }
      final sessionChanged = cookie != _sessionCookie || csrf != _csrfToken;
      _sessionCookie = cookie;
      _csrfToken = csrf;
      _sessionStorageInitialized = true;
      if (sessionChanged) _notifySessionRevision();
      return true;
    } catch (error) {
      // A transient Android Keystore failure is not a logout. Preserve any
      // already-loaded values and let AuthService use its non-secret identity
      // cache while a later resume retries secure storage.
      _sessionStorageInitialized = false;
      debugPrint('[NovynSession] Secure session storage read failed: $error');
      return false;
    }
  }

  static Map<String, String> get _authHeaders => {
        'Content-Type': 'application/json',
        if (_cookieHeader.isNotEmpty) 'Cookie': _cookieHeader,
      };

  // Protected media endpoints require the same session cookie as API calls.
  // Image widgets must use these headers instead of anonymous NetworkImage requests.
  static Map<String, String> get imageHeaders => {
        if (_cookieHeader.isNotEmpty) 'Cookie': _cookieHeader,
      };

  static String get _cookieHeader {
    final cookies = (_sessionCookie ?? '')
        .split(';')
        .map((cookie) => cookie.trim())
        .where((cookie) =>
            cookie.isNotEmpty &&
            !cookie.toLowerCase().startsWith('novyn_csrf='))
        .toList();
    if (_csrfToken != null) cookies.add('novyn_csrf=$_csrfToken');
    return cookies.join('; ');
  }

  /// Serialize secure-storage writes and always persist the latest in-memory
  /// cookie jar. A late refresh response can never resurrect credentials
  /// after an explicit logout has cleared them.
  static Future<void> _persistSessionCookies() async {
    final previousWrite = _sessionStorageWriteTail;
    final gate = Completer<void>();
    _sessionStorageWriteTail = gate.future;
    try {
      await previousWrite;
      final cookie = _sessionCookie;
      final csrf = _csrfToken;
      if (cookie == null || cookie.isEmpty) {
        await _secureStorage.delete(key: _sessionCookieKey);
      } else {
        await _secureStorage.write(key: _sessionCookieKey, value: cookie);
      }
      if (csrf == null || csrf.isEmpty) {
        await _secureStorage.delete(key: _csrfTokenKey);
      } else {
        await _secureStorage.write(key: _csrfTokenKey, value: csrf);
      }
    } catch (error) {
      debugPrint('[NovynSession] Secure cookie persistence failed: $error');
      rethrow;
    } finally {
      if (!gate.isCompleted) gate.complete();
    }
  }

  static Future<Map<String, String>> _csrfHeaders() async {
    // Restore the secure cookie jar before any CSRF-protected request. This
    // also covers refresh calls made while waking from an app update/restart.
    await initializeSessionStorage().timeout(
      const Duration(seconds: 4),
      onTimeout: () => false,
    );

    if (_csrfToken == null) await _bootstrapCsrfToken();

    final token = _csrfToken;
    if (token == null || token.isEmpty) {
      throw StateError(
          'Could not initialize the authentication security token. Please reconnect and try again.');
    }

    return {
      'Content-Type': 'application/json',
      if (_cookieHeader.isNotEmpty) 'Cookie': _cookieHeader,
      'x-novyn-csrf': token,
      if (!kIsWeb) 'x-novyn-client': 'mobile',
      'Accept': 'application/json',
    };
  }

  static Future<void> _bootstrapCsrfToken() {
    if (_csrfToken != null && _csrfToken!.isNotEmpty) {
      return Future<void>.value();
    }
    final pending = _csrfBootstrapInFlight;
    if (pending != null) return pending;

    final task = _requestCsrfBootstrap();
    _csrfBootstrapInFlight = task;
    return task.whenComplete(() {
      if (identical(_csrfBootstrapInFlight, task)) {
        _csrfBootstrapInFlight = null;
      }
    });
  }

  static Future<void> _requestCsrfBootstrap() async {
    Object? lastError;

    // Two short attempts are enough for a warm or waking Render instance.
    // The CSRF endpoint does not verify a user session or rotate auth tokens.
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final requestRevision = _sessionCredentialRevision;
        final response = await http
            .get(
              Uri.parse('$baseUrl/api/auth/csrf'),
              headers: _authHeaders,
            )
            .timeout(csrfBootstrapRequestTimeout);

        await _storeSessionCookie(
          response,
          expectedRevision: requestRevision,
        );

        if (_csrfToken == null || _csrfToken!.isEmpty) {
          try {
            final decoded = jsonDecode(response.body);
            final token = decoded is Map
                ? decoded['csrfToken']?.toString()
                : null;
            if (token != null && token.isNotEmpty) {
              _csrfToken = Uri.decodeComponent(token);
              _notifySessionRevision();
              await _persistSessionCookies();
              _sessionStorageInitialized = true;
            }
          } catch (_) {
            // The Set-Cookie header remains the primary token source.
          }
        }

        if (_csrfToken != null && _csrfToken!.isNotEmpty) return;

        lastError = HttpException(
          'CSRF bootstrap returned HTTP ${response.statusCode} without a token.',
        );
        if (response.statusCode < 500 && response.statusCode != 429) break;
      } on TimeoutException catch (error) {
        lastError = error;
      } on SocketException catch (error) {
        lastError = error;
      } catch (error) {
        lastError = error;
        if (error is StateError) rethrow;
      }

      if (attempt == 0) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }

    debugPrint('[NovynAuth] CSRF bootstrap failed: $lastError');
    throw StateError(
      'Could not connect to Novyn securely. Check your connection and try again.',
    );
  }

  static Future<http.Response> _sendMultipartUpload({
    required String endpoint,
    required String fieldName,
    required List<int> bytes,
    required String filename,
    required String mimeType,
    UploadProgressCallback? onProgress,
    bool Function()? shouldCancel,
  }) async {
    await initializeSessionStorage();

    for (var attempt = 0; attempt < 2; attempt++) {
      final headers = await _csrfHeaders();
      // MultipartRequest supplies its own boundary-bearing Content-Type.
      headers.remove('Content-Type');
      final request = _ProgressMultipartRequest(
        'POST',
        Uri.parse('$baseUrl/$endpoint'),
        onProgress: onProgress,
        shouldCancel: shouldCancel,
      )
        ..headers.addAll(headers)
        ..files.add(http.MultipartFile.fromBytes(
          fieldName,
          bytes,
          filename: filename,
          contentType: MediaType.parse(mimeType),
        ));

      final streamed = await request.send().timeout(
        const Duration(seconds: 60),
      );
      final response = await http.Response.fromStream(streamed);

      if (attempt == 0 && response.statusCode == 401) {
        // A refreshable access cookie may have expired while the app was idle.
        final refreshed = await refreshSessionStatus();
        if (refreshed == 200) continue;
      }

      if (attempt == 0 &&
          response.statusCode == 403 &&
          (response.body.contains('CSRF') ||
              response.body.contains('csrf'))) {
        // Re-sync a stale CSRF token once, then rebuild the multipart body.
        _csrfToken = null;
        _notifySessionRevision();
        await _persistSessionCookies();
        final requestRevision = _sessionCredentialRevision;
        final bootstrap = await http
            .get(
              Uri.parse('$baseUrl/api/auth/session'),
              headers: _authHeaders,
            )
            .timeout(const Duration(seconds: 15));
        await _storeSessionCookie(
          bootstrap,
          expectedRevision: requestRevision,
        );
        continue;
      }

      return response;
    }

    throw StateError('Upload could not be authenticated. Please sign in again.');
  }

  // ── Expose cookie for socket handshake ───────────────────────────────────
  static String? get sessionCookie => _sessionCookie;

  /// True only when the mobile client has both server-issued credentials.
  /// A cached username alone is not an authenticated session.
  static bool get hasPersistedSession {
    final names = (_sessionCookie ?? '')
        .split(';')
        .map((part) => part.split('=').first.trim())
        .where((name) => name.isNotEmpty)
        .toSet();
    return names.contains('novyn_at') && names.contains('novyn_rt');
  }

  /// An access cookie is required to open an authenticated Socket.IO session.
  /// A refresh-only cookie must be renewed through REST first.
  static bool get hasAccessSessionCookie {
    return (_sessionCookie ?? '').split(';').any((part) {
      final cookie = part.trim();
      return cookie.startsWith('novyn_at=') &&
          cookie.substring('novyn_at='.length).isNotEmpty;
    });
  }

  // ── Store session cookie from a response ─────────────────────────────────
  static Future<void> _storeSessionCookie(
    http.Response res, {
    int? expectedRevision,
  }) async {
    if (expectedRevision != null &&
        expectedRevision != _sessionCredentialRevision) {
      debugPrint('[NovynSession] Ignoring a stale session-cookie response.');
      return;
    }
    final raw = res.headers['set-cookie'];
    if (raw == null || raw.isEmpty) return;
    final previousSessionCookie = _sessionCookie;
    final previousCsrfToken = _csrfToken;

    // Only persist Novyn cookies. A combined Set-Cookie header also contains
    // Domain/Expires/Max-Age attributes, which must never become request cookies.
    final matches = RegExp(
      r'(?:^|,\s*)(novyn_at|novyn_rt|novyn_csrf)=([^;,\s]*)',
      caseSensitive: false,
    ).allMatches(raw);
    if (matches.isEmpty) return;

    final values = <String, String>{};
    for (final match in matches) {
      values[match.group(1)!.toLowerCase()] = match.group(2)!;
    }

    final access = values['novyn_at'];
    final refresh = values['novyn_rt'];
    if (refresh != null && refresh.isEmpty) {
      // The backend explicitly cleared the refresh token, so this session
      // cannot be renewed and the paired access token must be discarded too.
      _sessionCookie = null;
    } else {
      final merged = <String, String>{};
      for (final part in (_sessionCookie ?? '').split(';')) {
        final index = part.indexOf('=');
        if (index > 0) {
          final key = part.substring(0, index).trim();
          if (key == 'novyn_at' || key == 'novyn_rt') {
            merged[key] = part.substring(index + 1).trim();
          }
        }
      }
      if (access != null) {
        if (access.isEmpty) {
          // An expired access cookie must not destroy a still-valid refresh
          // token. Keep it so /api/auth/refresh can issue a new cookie pair.
          merged.remove('novyn_at');
        } else {
          merged['novyn_at'] = access;
        }
      }
      if (refresh != null && refresh.isNotEmpty) merged['novyn_rt'] = refresh;
      _sessionCookie = merged.isEmpty
          ? null
          : merged.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');
    }

    final csrf = values['novyn_csrf'];
    if (csrf != null) {
      _csrfToken = csrf.isEmpty ? null : Uri.decodeComponent(csrf);
    }

    final sessionChanged = previousSessionCookie != _sessionCookie ||
        previousCsrfToken != _csrfToken;
    if (sessionChanged) _notifySessionRevision();
    if (sessionChanged) {
      try {
        await _persistSessionCookies();
      } catch (_) {
        _sessionStorageInitialized = false;
        rethrow;
      }
    }
    _sessionStorageInitialized = true;
  }

  // ── Clear session (on logout) ─────────────────────────────────────────────
  static Future<void> clearSession() async {
    // Always advance the generation, even if memory already appears empty:
    // in-flight session responses from before logout must not repopulate it.
    _sessionCookie = null;
    _csrfToken = null;
    _notifySessionRevision();
    try {
      await _persistSessionCookies();
    } catch (error) {
      debugPrint('[NovynSession] Could not fully clear secure cookies: $error');
    } finally {
      // The current process already knows this account was explicitly logged
      // out; do not reload an old value from disk during the same process.
      _sessionStorageInitialized = true;
    }
  }

  /// Fetch the backend-managed ICE configuration for the next call.
  /// TURN credentials are returned only by the authenticated /api/rtc/ice endpoint.
  static Future<Map<String, dynamic>?> getRtcIceConfiguration({
    Duration timeout = const Duration(milliseconds: 3500),
  }) async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrl/api/rtc/ice'),
            headers: _authHeaders,
          )
          .timeout(timeout);
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return null;
      return Map<String, dynamic>.from(decoded);
    } catch (error) {
      debugPrint('[NovynRTC] Dynamic ICE configuration unavailable: $error');
      return null;
    }
  }

  // ── Health check / wake-up ping ───────────────────────────────────────────
  static Future<void> ping() async {
    try {
      await http
          .get(Uri.parse('$baseUrl/health'))
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  // ── Feedback ──────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>> submitFeedback({
    required String type,
    required String message,
    String email = '',
    int? rating,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/feedback'),
      headers: await _csrfHeaders(),
      body: jsonEncode({
        'type': type,
        'message': message.trim(),
        if (email.trim().isNotEmpty) 'email': email.trim(),
        if (rating != null && rating > 0) 'rating': rating,
      }),
    ).timeout(const Duration(seconds: 20));

    Map<String, dynamic> body = {};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map) body = Map<String, dynamic>.from(decoded);
    } catch (_) {}
    if (response.statusCode < 200 || response.statusCode >= 300 || body['ok'] == false) {
      throw Exception(
        body['error']?.toString() ??
        body['message']?.toString() ??
        'Could not send feedback (${response.statusCode}).',
      );
    }
    return body;
  }

  // ── Auth: Google sign-in via Firebase ID token ────────────────────────────
  // Sends the Firebase idToken to novyn-chat's /api/auth/google endpoint.
  // On success the server creates/matches a username-based account and returns
  // { username, email, linkedExisting, createdAccount }.
  static Future<Map<String, dynamic>?> signInWithGoogle({
    required String idToken,
    String? username,
    bool remember = true,
  }) async {
    try {
      final headers = await _csrfHeaders();
      final requestRevision = _sessionCredentialRevision;
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/auth/google'),
            headers: headers,
            body: jsonEncode({
              'idToken': idToken,
              'remember': remember,
              if (username != null && username.trim().isNotEmpty)
                'username': username.trim().toLowerCase(),
            }),
          )
          .timeout(signInRequestTimeout);

      if (res.statusCode == 200) {
        await _storeSessionCookie(res, expectedRevision: requestRevision);
        return Map<String, dynamic>.from(jsonDecode(res.body));
      }

      // Return error body so caller can surface the message.
      try {
        return Map<String, dynamic>.from(jsonDecode(res.body));
      } catch (_) {
        return {'message': 'Server error (${res.statusCode})'};
      }
    } on TimeoutException {
      return {
        'message': 'Novyn is taking longer to wake up. Wait a minute, then try again.',
      };
    } on SocketException {
      return {
        'message': 'Could not reach the Novyn server. Please try again shortly.',
      };
    } on StateError catch (error) {
      return {'message': error.message};
    } catch (error) {
      debugPrint('[NovynAuth] Sign-in request failed: $error');
      return {'message': 'Could not reach the Novyn server. Please try again.'};
    }
  }

  // ── Auth: Email/password sign-in ──────────────────────────────────────────
  static Future<Map<String, dynamic>?> signIn({
    required String identifier, // username or email
    required String password,
    bool remember = true,
  }) async {
    try {
      final headers = await _csrfHeaders();
      final requestRevision = _sessionCredentialRevision;
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/auth/signin'),
            headers: headers,
            body: jsonEncode({
              'identifier': identifier,
              'password': password,
              'remember': remember,
            }),
          )
          .timeout(signInRequestTimeout);

      if (res.statusCode == 200) {
        await _storeSessionCookie(res, expectedRevision: requestRevision);
        return Map<String, dynamic>.from(jsonDecode(res.body));
      }
      try {
        return Map<String, dynamic>.from(jsonDecode(res.body));
      } catch (_) {
        return {'message': 'Server error (${res.statusCode})'};
      }
    } on TimeoutException {
      return {
        'message': 'Novyn is taking longer to wake up. Wait a minute, then try again.',
      };
    } on SocketException {
      return {
        'message': 'Could not reach the Novyn server. Please try again shortly.',
      };
    } on StateError catch (error) {
      return {'message': error.message};
    } catch (error) {
      debugPrint('[NovynAuth] Sign-in request failed: $error');
      return {'message': 'Could not reach the Novyn server. Please try again.'};
    }
  }

  static Future<Map<String, dynamic>> getTwoFactorStatus() async {
    try {
      // Restore the persisted mobile cookie before requesting account security
      // state. A stale access token is refreshed once using the existing
      // refresh-cookie flow; the endpoint itself remains read-only.
      if (_sessionCookie == null || _sessionCookie!.isEmpty) {
        await initializeSessionStorage();
      }

      Future<http.Response> requestStatus() => http.get(
            Uri.parse('$baseUrl/api/auth/2fa/status'),
            headers: _authHeaders,
          ).timeout(const Duration(seconds: 12));

      var response = await requestStatus();
      if (response.statusCode == 401) {
        final refreshed = await refreshSessionStatus();
        if (refreshed == 200) response = await requestStatus();
      }

      Map<String, dynamic> body = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) body = Map<String, dynamic>.from(decoded);
      } catch (_) {
        return {'message': 'The security service returned an invalid response.', 'httpStatus': response.statusCode};
      }
      if (response.statusCode == 200 && body['enabled'] is bool) {
        return {...body, 'httpStatus': response.statusCode};
      }
      final serverMessage = body['message']?.toString() ?? body['error']?.toString();
      return {
        'message': serverMessage ?? (response.statusCode == 401
            ? 'Your session has expired. Please sign in again.'
            : 'Could not load two-factor settings (' + response.statusCode.toString() + ').'),
        'httpStatus': response.statusCode,
      };
    } on TimeoutException {
      return {'message': 'The security service is taking too long. Try again.'};
    } catch (_) {
      return {'message': 'Could not reach Novyn. Check your connection and try again.'};
    }
  }

  static Future<Map<String, dynamic>> beginTwoFactorSetup() async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/api/auth/2fa/setup'),
        headers: await _csrfHeaders(),
      ).timeout(const Duration(seconds: 15));
      final body = jsonDecode(response.body);
      if (body is Map) {
        return {...Map<String, dynamic>.from(body), 'httpStatus': response.statusCode};
      }
      return {'message': 'Unexpected server response.'};
    } catch (_) {
      return {'message': 'Could not start two-factor setup.'};
    }
  }

  static Future<Map<String, dynamic>> enableTwoFactor({
    required String setupToken,
    required String code,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/api/auth/2fa/enable'),
        headers: await _csrfHeaders(),
        body: jsonEncode({'setupToken': setupToken, 'code': code.trim()}),
      ).timeout(const Duration(seconds: 15));
      final body = jsonDecode(response.body);
      if (body is Map) {
        return {...Map<String, dynamic>.from(body), 'httpStatus': response.statusCode};
      }
      return {'message': 'Unexpected server response.'};
    } catch (_) {
      return {'message': 'Could not enable two-factor authentication.'};
    }
  }

  static Future<Map<String, dynamic>> disableTwoFactor({
    String currentPassword = '',
    String code = '',
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/api/auth/2fa/disable'),
        headers: await _csrfHeaders(),
        body: jsonEncode({'currentPassword': currentPassword, 'code': code.trim()}),
      ).timeout(const Duration(seconds: 15));
      final body = jsonDecode(response.body);
      if (body is Map) {
        return {...Map<String, dynamic>.from(body), 'httpStatus': response.statusCode};
      }
      return {'message': 'Unexpected server response.'};
    } catch (_) {
      return {'message': 'Could not disable two-factor authentication.'};
    }
  }

  // Complete a short-lived second-factor challenge. Session cookies are
  // stored only after the server confirms the TOTP or one-time backup code.
  static Future<Map<String, dynamic>?> verifyTwoFactor({
    required String challengeToken,
    required String code,
  }) async {
    try {
      final headers = await _csrfHeaders();
      final requestRevision = _sessionCredentialRevision;
      final res = await http.post(
        Uri.parse('$baseUrl/api/auth/2fa/verify'),
        headers: headers,
        body: jsonEncode({
          'challengeToken': challengeToken,
          'code': code.trim(),
        }),
      ).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        await _storeSessionCookie(res, expectedRevision: requestRevision);
        return Map<String, dynamic>.from(jsonDecode(res.body));
      }
      try {
        return Map<String, dynamic>.from(jsonDecode(res.body));
      } catch (_) {
        return {'message': 'Server error (${res.statusCode})'};
      }
    } catch (error) {
      return {'message': 'Network error: $error'};
    }
  }

  // ── Auth: Register ────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>?> signUp({
    required String name,
    required String username,
    required String email,
    required String password,
  }) async {
    try {
      final headers = await _csrfHeaders();
      final requestRevision = _sessionCredentialRevision;
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/auth/signup'),
            headers: headers,
            body: jsonEncode({
              'name': name,
              'username': username,
              'email': email,
              'password': password,
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (res.statusCode == 200 || res.statusCode == 201) {
        await _storeSessionCookie(res, expectedRevision: requestRevision);
        return Map<String, dynamic>.from(jsonDecode(res.body));
      }
      try {
        return Map<String, dynamic>.from(jsonDecode(res.body));
      } catch (_) {
        return {'message': 'Server error (${res.statusCode})'};
      }
    } catch (e) {
      return {'message': 'Network error: $e'};
    }
  }

  // ── Auth: Get current session ─────────────────────────────────────────────
  // Returns { authenticated, username, displayName, email, avatarId, bio, presenceMode }
  @visibleForTesting
  static bool shouldPersistSessionCookies(int statusCode) =>
      statusCode != 401 && statusCode != 403;

  static Future<Map<String, dynamic>?> getSession({
    Duration timeout = const Duration(seconds: 10),
  }) async {
    try {
      // Do not make a seemingly anonymous session request simply because the
      // in-memory cookie jar has not finished restoring after process restart.
      await initializeSessionStorage().timeout(
        const Duration(seconds: 4),
        onTimeout: () => false,
      );
      final requestRevision = _sessionCredentialRevision;
      final res = await http
          .get(
            Uri.parse('$baseUrl/api/auth/session'),
            headers: _authHeaders,
          )
          .timeout(timeout);
      // A single auth rejection can come from a restarting/out-of-sync API
      // instance. Preserve the last known cookie pair until refresh independently
      // confirms expiry; otherwise this 401 erases the only refresh credential
      // before AuthService has a chance to retry another healthy API instance.
      if (shouldPersistSessionCookies(res.statusCode)) {
        await _storeSessionCookie(
          res,
          expectedRevision: requestRevision,
        );
      }
      if (res.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(res.body));
      }
      // Preserve the distinction between a confirmed expired session and a
      // transient backend/Render error. AuthService must not sign users out
      // merely because the server is waking up or temporarily unavailable.
      return {'_httpStatus': res.statusCode};
    } catch (_) {
      return null;
    }
  }

  // ── Auth: Refresh token ───────────────────────────────────────────────────
  // The refresh token is single-use: the server revokes it as soon as it
  // rotates the cookie pair. Several independent app flows (resume checks,
  // socket auth recovery, and authenticated requests) can notice an expired
  // access cookie at nearly the same time. Share one in-flight refresh so a
  // second request cannot submit the now-revoked refresh token and clear the
  // newly issued cookies.
  static Future<int?>? _sessionRefreshInFlight;

  static Future<int?> refreshSessionStatus() {
    final pending = _sessionRefreshInFlight;
    if (pending != null) return pending;

    final refresh = _performSessionRefresh();
    _sessionRefreshInFlight = refresh;
    return refresh.whenComplete(() {
      if (identical(_sessionRefreshInFlight, refresh)) {
        _sessionRefreshInFlight = null;
      }
    });
  }

  static Future<int?> _performSessionRefresh() async {
    try {
      final headers = await _csrfHeaders();
      final requestRevision = _sessionCredentialRevision;
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/auth/refresh'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 10));
      // A single backend 401 is not enough to discard the refresh cookie.
      // Session lookups can briefly miss on a restarting or out-of-sync API
      // instance; preserving the cookie lets AuthService retry and confirm
      // the rejection before it signs the user out. Successful refreshes and
      // all non-auth responses still persist cookie rotations normally.
      if (res.statusCode != 401 && res.statusCode != 403) {
        await _storeSessionCookie(
          res,
          expectedRevision: requestRevision,
        );
      } else {
        debugPrint(
          '[NovynSession] Refresh rejected (${res.statusCode}); keeping the saved session for retry.',
        );
      }
      return res.statusCode;
    } catch (error) {
      debugPrint('[NovynSession] Session refresh deferred: $error');
      return null;
    }
  }

  static Future<bool> refreshSession() async =>
      await refreshSessionStatus() == 200;

  // ── Auth: Logout ──────────────────────────────────────────────────────────
  static Future<void> logout() async {
    try {
      await http
          .post(
            Uri.parse('$baseUrl/api/auth/logout'),
            headers: await _csrfHeaders(),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
    await clearSession();
  }


  // ── Authenticated Account Info password reset ─────────────────────────
  static Future<Map<String, dynamic>> requestAccountPasswordReset() async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/api/account/password-reset/request'),
            headers: await _csrfHeaders(),
          )
          .timeout(const Duration(seconds: 25));
      final body = jsonDecode(response.body);
      if (body is Map) {
        return {
          ...Map<String, dynamic>.from(body),
          'httpStatus': response.statusCode,
        };
      }
      return {'ok': false, 'message': 'Unexpected server response.'};
    } catch (_) {
      return {
        'ok': false,
        'message': 'Could not reach Novyn. Check your connection and try again.',
      };
    }
  }

  // ── Password reset (email/username + emailed one-time code) ─────────────
  static Future<Map<String, dynamic>> requestPasswordReset(
      String identifier) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/api/auth/password-reset/request'),
            headers: await _csrfHeaders(),
            body: jsonEncode({'identifier': identifier.trim()}),
          )
          .timeout(const Duration(seconds: 20));
      final body = jsonDecode(response.body);
      if (body is Map) {
        return {
          ...Map<String, dynamic>.from(body),
          'httpStatus': response.statusCode,
        };
      }
      return {'ok': false, 'message': 'Unexpected server response.'};
    } catch (_) {
      return {'ok': false, 'message': 'Could not reach Novyn. Check your connection.'};
    }
  }

  static Future<Map<String, dynamic>> confirmPasswordReset({
    required String identifier,
    required String code,
    required String newPassword,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/api/auth/password-reset/confirm'),
            headers: await _csrfHeaders(),
            body: jsonEncode({
              'identifier': identifier.trim(),
              'code': code.trim(),
              'newPassword': newPassword,
            }),
          )
          .timeout(const Duration(seconds: 20));
      final body = jsonDecode(response.body);
      if (body is Map) {
        return {
          ...Map<String, dynamic>.from(body),
          'httpStatus': response.statusCode,
        };
      }
      return {'ok': false, 'message': 'Unexpected server response.'};
    } catch (_) {
      return {'ok': false, 'message': 'Could not reach Novyn. Check your connection.'};
    }
  }

  // ── Fetch chat history for a conversation ────────────────────────────────
  // [to]    — username of the other party (or groupId for groups)
  // [kind]  — 'friend' or 'group'
  // [myUsername] — logged-in user's username (to set isFromMe)
  static Future<List<Message>> getHistory(
    String to, {
    String kind = 'friend',
    String? myUsername,
    int limit = 50,
  }) async {
    try {
      final url =
          '$baseUrl/api/history?to=${Uri.encodeComponent(to)}&kind=$kind&limit=$limit';
      final res = await http
          .get(Uri.parse(url), headers: _authHeaders)
          .timeout(const Duration(seconds: 10));

      if (res.statusCode == 200) {
        final List data = jsonDecode(res.body);
        return data.map((m) {
          final sender = m['from'] ?? m['sender'] ?? m['fromKey'] ?? '';
          return Message(
            id: m['id']?.toString() ?? m['messageId']?.toString() ?? '',
            chatId: to,
            text: m['text'] ?? '',
            isEncrypted: m['isEncrypted'] == true,
            ciphertext: m['ciphertext']?.toString(),
            iv: m['iv']?.toString(),
            senderPublicKey: m['senderPublicKey']?.toString(),
            senderId: sender,
            isFromMe: myUsername != null && sender == myUsername,
            createdAt: DateTime.tryParse(m['timestamp']?.toString() ?? '') ??
                DateTime.now(),
            reactions: Message.parseReactions(m['reactions']),
            replyToId: m['replyTo']?['id']?.toString(),
            replyToText: m['replyTo']?['text']?.toString(),
            replyToSender: m['replyTo']?['from']?.toString(),
            edited: m['edited'] == true,
            attachment: m['attachment'] is Map ? Map<String, dynamic>.from(m['attachment']) : null,
            poll: m['poll'] is Map ? Map<String, dynamic>.from(m['poll']) : null,
            game: m['game'] is Map ? Map<String, dynamic>.from(m['game']) : null,
            riddle: m['riddle'] is Map ? Map<String, dynamic>.from(m['riddle']) : null,
            pinnedAt: m['pinnedAt']?.toString(),
            pinnedBy: m['pinnedBy']?.toString(),
          );
        }).toList();
      }
    } catch (_) {}
    return [];
  }

  // ── Revoke all other authenticated devices, preserving this session ────
  static Future<Map<String, dynamic>> revokeOtherSessions() async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/api/auth/revoke-sessions'),
            headers: await _csrfHeaders(),
          )
          .timeout(const Duration(seconds: 15));
      final body = jsonDecode(response.body);
      if (body is Map) {
        return {
          ...Map<String, dynamic>.from(body),
          'httpStatus': response.statusCode,
        };
      }
      return {'ok': false, 'message': 'Unexpected server response.'};
    } catch (_) {
      return {'ok': false, 'message': 'Could not reach Novyn. Check your connection.'};
    }
  }

  static Future<List<Map<String, dynamic>>?> getActiveSessions() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl/api/auth/sessions'), headers: await _csrfHeaders())
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      final sessions = decoded is Map ? decoded['sessions'] : null;
      if (sessions is! List) return null;
      return sessions
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>> revokeSession(String sessionId) async {
    try {
      final response = await http
          .post(Uri.parse('$baseUrl/api/auth/revoke-session'),
              headers: await _csrfHeaders(),
              body: jsonEncode({'sessionId': sessionId}))
          .timeout(const Duration(seconds: 15));
      final decoded = jsonDecode(response.body);
      if (decoded is Map) {
        return {...Map<String, dynamic>.from(decoded), 'httpStatus': response.statusCode};
      }
      return {'ok': false, 'message': 'Unexpected server response.'};
    } catch (_) {
      return {'ok': false, 'message': 'Could not reach Novyn. Check your connection.'};
    }
  }

  // ── Fetch call logs for the current user ─────────────────────────────────
  // null means the server could not be reached; an empty list is a confirmed
  // empty history. Callers must never replace a local cache with a timeout.
  static Future<List<Map<String, dynamic>>?> getCallLogs() async {
    await initializeSessionStorage();
    try {
      Future<http.Response> request() => http
          .get(Uri.parse('$baseUrl/api/calls'), headers: _authHeaders)
          .timeout(const Duration(seconds: 10));

      var response = await request();
      if (response.statusCode == 401) {
        final refreshed = await refreshSessionStatus();
        if (refreshed == 200) response = await request();
      }
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! List) return null;
      return decoded
          .whereType<Map>()
          .map((entry) => Map<String, dynamic>.from(entry))
          .toList(growable: false);
    } catch (error) {
      debugPrint('[NovynCalls] Call history sync deferred: $error');
      return null;
    }
  }

  /// Fetch cloud-backed completed human matches for the signed-in account.
  static Future<Map<String, dynamic>> discoverGet(String endpoint) async {
    final response = await http
        .get(Uri.parse('$baseUrl$endpoint'), headers: _authHeaders)
        .timeout(const Duration(seconds: 15));
    return _decodeDiscoverResponse(response);
  }

  static Future<Map<String, dynamic>> discoverPost(
    String endpoint, {
    Map<String, dynamic> body = const <String, dynamic>{},
  }) async {
    final response = await http
        .post(
          Uri.parse('$baseUrl$endpoint'),
          headers: await _csrfHeaders(),
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    return _decodeDiscoverResponse(response);
  }

  static Map<String, dynamic> _decodeDiscoverResponse(http.Response response) {
    Map<String, dynamic> payload = <String, dynamic>{};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map) payload = Map<String, dynamic>.from(decoded);
    } catch (_) {}
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        payload['error']?.toString() ?? 'Discover is temporarily unavailable.',
      );
    }
    return payload;
  }

  /// Fetch persisted chat, call and social events for the signed-in profile.
  /// null means the feed could not be reached; an empty list is a confirmed empty feed.
  static Future<List<Map<String, dynamic>>?> getProfileActivity() async {
    await initializeSessionStorage();
    if (_cookieHeader.isEmpty) return null;
    try {
      Future<http.Response> request() => http.get(
        Uri.parse('$baseUrl/api/profile/activity'),
        headers: _authHeaders,
      ).timeout(const Duration(seconds: 12));
      var response = await request();
      if (response.statusCode == 401) {
        final refreshed = await refreshSessionStatus();
        if (refreshed == 200) response = await request();
      }
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || decoded['activities'] is! List) return null;
      return (decoded['activities'] as List)
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList(growable: false);
    } catch (error) {
      debugPrint('[NovynProfile] Backend activity read deferred: $error');
      return null;
    }
  }

  static Future<List<Map<String, dynamic>>?> getGameHistory() async {
    await initializeSessionStorage();
    if (_cookieHeader.isEmpty) return null;
    try {
      Future<http.Response> request() => http.get(
        Uri.parse('$baseUrl/api/games/history'),
        headers: _authHeaders,
      ).timeout(const Duration(seconds: 12));
      var response = await request();
      if (response.statusCode == 401) {
        final refreshed = await refreshSessionStatus();
        if (refreshed == 200) response = await request();
      }
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || decoded['matches'] is! List) return null;
      return (decoded['matches'] as List)
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList(growable: false);
    } catch (error) {
      debugPrint('[NovynGames] Cloud history read deferred: $error');
      return null;
    }
  }

  /// Idempotently sync human matches; the backend ignores bot records and
  /// deduplicates by authenticated account + match ID.
  static Future<bool> saveGameHistory(
      List<Map<String, dynamic>> matches) async {
    if (matches.isEmpty) return true;
    await initializeSessionStorage();
    if (_cookieHeader.isEmpty) return false;
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/api/games/history'),
        headers: await _csrfHeaders(),
        body: jsonEncode({'matches': matches.take(100).toList()}),
      ).timeout(const Duration(seconds: 15));
      return response.statusCode == 200;
    } catch (error) {
      debugPrint('[NovynGames] Cloud history write deferred: $error');
      return false;
    }
  }

  /// Fetch server-owned achievement reward claims for the signed-in account.
  static Future<Map<String, dynamic>?> getGameAchievementRewards() async {
    await initializeSessionStorage();
    if (_cookieHeader.isEmpty) return null;
    try {
      Future<http.Response> request() => http
          .get(
            Uri.parse('$baseUrl/api/games/achievements/rewards'),
            headers: _authHeaders,
          )
          .timeout(const Duration(seconds: 12));
      var response = await request();
      if (response.statusCode == 401) {
        final refreshed = await refreshSessionStatus();
        if (refreshed == 200) response = await request();
      }
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || decoded['claimedIds'] is! List) return null;
      return Map<String, dynamic>.from(decoded);
    } catch (error) {
      debugPrint('[NovynGames] Achievement reward read deferred: $error');
      return null;
    }
  }

  /// Claim a reward only after the server verifies the achievement against
  /// account-scoped, server-authored human match history.
  static Future<Map<String, dynamic>?> claimGameAchievementReward(
    String achievementId,
  ) async {
    await initializeSessionStorage();
    if (_cookieHeader.isEmpty || achievementId.trim().isEmpty) return null;
    try {
      Future<http.Response> request() async => http
          .post(
            Uri.parse('$baseUrl/api/games/achievements/${Uri.encodeComponent(achievementId)}/claim'),
            headers: await _csrfHeaders(),
            body: jsonEncode(const <String, dynamic>{}),
          )
          .timeout(const Duration(seconds: 15));
      var response = await request();
      if (response.statusCode == 401) {
        final refreshed = await refreshSessionStatus();
        if (refreshed == 200) response = await request();
      }
      if (response.statusCode != 200 && response.statusCode != 409) {
        return null;
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return null;
      return Map<String, dynamic>.from(decoded);
    } catch (error) {
      debugPrint('[NovynGames] Achievement reward claim deferred: $error');
      return null;
    }
  }

  /// Fetch authenticated Friends or Global rankings from server-verified matches.
  static Future<Map<String, dynamic>> getGameLeaderboard({
    String scope = 'friends',
    String game = 'overall',
  }) async {
    await initializeSessionStorage();
    if (_cookieHeader.isEmpty) {
      throw StateError('Sign in to view the leaderboard.');
    }

    Future<http.Response> request() => http
        .get(
          Uri.parse('$baseUrl/api/games/leaderboard').replace(
            queryParameters: {'scope': scope, 'game': game},
          ),
          headers: _authHeaders,
        )
        .timeout(const Duration(seconds: 15));

    var response = await request();
    if (response.statusCode == 401) {
      final refreshed = await refreshSessionStatus();
      if (refreshed == 200) response = await request();
    }

    Map<String, dynamic> body = {};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map) body = Map<String, dynamic>.from(decoded);
    } catch (_) {}

    if (response.statusCode != 200 || body['ok'] != true) {
      throw StateError(
        body['error']?.toString() ?? 'Leaderboard could not be loaded.',
      );
    }
    return body;
  }

  // ── Friend search ─────────────────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> searchUsers(String query) async {
    final normalized = query.trim().replaceFirst(RegExp(r'^@'), '');
    if (normalized.isEmpty) return [];

    Future<http.Response> request() => http
        .get(
          Uri.parse(
            '$baseUrl/api/users/search?q=${Uri.encodeComponent(normalized)}',
          ),
          headers: _authHeaders,
        )
        .timeout(const Duration(seconds: 10));

    var response = await request();
    if (response.statusCode == 401) {
      // A stale access cookie should not be mistaken for an empty directory.
      final refreshed = await refreshSessionStatus();
      if (refreshed == 200) response = await request();
    }

    if (response.statusCode != 200) {
      throw StateError('User search failed (${response.statusCode}).');
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! List) {
      throw const FormatException('Unexpected user search response.');
    }
    return decoded
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  /// Fetch the deliberately limited public profile payload used by shared links.
  /// This endpoint works without a signed-in session.
  static Future<Map<String, dynamic>?> getPublicProfile(String username) async {
    final normalized = username.trim().replaceFirst(RegExp(r'^@'), '');
    if (normalized.isEmpty) return null;
    final uri = Uri.parse(
      '$baseUrl/api/public/profile/${Uri.encodeComponent(normalized)}',
    );
    final response = await http.get(
      uri,
      headers: {
        'Accept': 'application/json',
        if (_sessionCookie != null && _sessionCookie!.isNotEmpty) 'Cookie': _sessionCookie!,
      },
    ).timeout(const Duration(seconds: 12));
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw StateError('Profile could not be loaded (${response.statusCode}).');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw const FormatException('Unexpected public profile response.');
    }
    return Map<String, dynamic>.from(decoded);
  }

  static Future<Map<String, dynamic>?> getLinkPreview(String url) async {
    try {
      final uri = Uri.parse('$baseUrl/api/link-preview').replace(
        queryParameters: {'url': url},
      );
      final response = await http.get(uri, headers: _authHeaders).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final body = jsonDecode(response.body);
      return body is Map ? Map<String, dynamic>.from(body) : null;
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>> getGiphy({
    String query = '',
    String type = 'gifs',
    int offset = 0,
  }) async {
    try {
      final params = <String, String>{
        'type': type,
        'limit': '24',
        'offset': offset.toString(),
        if (query.trim().isNotEmpty) 'q': query.trim(),
      };
      final uri = Uri.parse('$baseUrl/api/giphy').replace(queryParameters: params);
      final response = await http.get(uri, headers: _authHeaders).timeout(const Duration(seconds: 12));
      final body = jsonDecode(response.body);
      if (response.statusCode == 200 && body is Map) {
        return Map<String, dynamic>.from(body);
      }
      return {'error': body is Map ? body['error']?.toString() ?? 'GIF search failed.' : 'GIF search failed.'};
    } catch (_) {
      return {'error': 'GIF search is temporarily unavailable.'};
    }
  }

  // ── Upload media using the authenticated shared backend route ────────────
  // ── Upload media using the authenticated shared backend route ────────────
  static Future<String?> uploadMedia(
    List<int> bytes,
    String filename,
    String mimeType, {
    UploadProgressCallback? onProgress,
    bool Function()? shouldCancel,
  }) async {
    if (bytes.isEmpty) throw StateError('The selected file is empty.');
    try {
      final response = await _sendMultipartUpload(
        endpoint: 'upload-file',
        fieldName: 'file',
        bytes: bytes,
        filename: filename,
        mimeType: mimeType,
        onProgress: onProgress,
        shouldCancel: shouldCancel,
      );
      Map<String, dynamic> body = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) body = Map<String, dynamic>.from(decoded);
      } catch (_) {}

      if (response.statusCode != 200) {
        final message = body['error']?.toString() ??
            body['message']?.toString() ??
            'File upload failed (${response.statusCode}).';
        throw StateError(message);
      }
      final rawUrl = body['url']?.toString();
      if (rawUrl == null || rawUrl.isEmpty) {
        throw StateError('The server did not return a file URL.');
      }
      return Uri.parse(baseUrl).resolve(rawUrl).toString();
    } on UploadCancelledException {
      rethrow;
    } on StateError {
      rethrow;
    } on TimeoutException {
      throw StateError('File upload timed out. Please try again.');
    } catch (error) {
      throw StateError('Could not upload file: $error');
    }
  }

  static Future<String?> uploadVoice(
    List<int> bytes,
    String filename,
    String mimeType, {
    UploadProgressCallback? onProgress,
    bool Function()? shouldCancel,
  }) async {
    if (bytes.isEmpty) throw StateError('The voice recording is empty.');
    try {
      final response = await _sendMultipartUpload(
        endpoint: 'upload-voice',
        fieldName: 'voice',
        bytes: bytes,
        filename: filename,
        mimeType: mimeType,
        onProgress: onProgress,
        shouldCancel: shouldCancel,
      );
      Map<String, dynamic> body = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) body = Map<String, dynamic>.from(decoded);
      } catch (_) {}
      if (response.statusCode != 200) {
        throw StateError(body['error']?.toString() ??
            body['message']?.toString() ??
            'Voice upload failed (${response.statusCode}). Please try again.');
      }
      final rawUrl = body['url']?.toString();
      if (rawUrl == null || rawUrl.isEmpty) {
        throw StateError('The server did not return a voice message URL.');
      }
      return Uri.parse(baseUrl).resolve(rawUrl).toString();
    } on UploadCancelledException {
      rethrow;
    } on StateError {
      rethrow;
    } on TimeoutException {
      throw StateError('Voice upload timed out. Please try again.');
    } catch (error) {
      throw StateError('Could not upload voice message: $error');
    }
  }

  /// Fetches an authenticated media URL through the backend's inline route.
  /// If the access cookie expired while the chat was open, refresh once and
  /// retry instead of surfacing a generic download exception.
  static Future<http.Response> _requestMediaResponse(String mediaUrl) async {
    final uri = Uri.tryParse(mediaUrl);
    if (uri == null ||
        !uri.hasScheme ||
        !['http', 'https'].contains(uri.scheme)) {
      throw StateError('This attachment link is invalid.');
    }

    await initializeSessionStorage();
    final downloadUri = uri.replace(queryParameters: {
      ...uri.queryParameters,
      'inline': '1',
    });

    Future<http.Response> request() => http
        .get(downloadUri, headers: _authHeaders)
        .timeout(const Duration(seconds: 60));

    var response = await request();
    if (response.statusCode == 401) {
      final refreshed = await refreshSessionStatus();
      if (refreshed == 200) {
        response = await request();
      }
    }
    return response;
  }

  /// Downloads protected media bytes without writing ciphertext to the Downloads folder.
  static Future<Uint8List> downloadMediaBytes(String mediaUrl) async {
    final response = await _requestMediaResponse(mediaUrl);
    if (response.statusCode != 200) {
      throw StateError('Download failed (${response.statusCode}). Please try again.');
    }
    if (response.bodyBytes.isEmpty) {
      throw StateError('The downloaded file is empty.');
    }
    return response.bodyBytes;
  }

  static Future<File> downloadMedia(String mediaUrl, String filename) async {
    final bytes = await downloadMediaBytes(mediaUrl);
    final directory = await getApplicationDocumentsDirectory();
    final downloads = Directory(directory.path + '/Novyn Downloads');
    if (!await downloads.exists()) await downloads.create(recursive: true);
    final cleaned = filename
        .replaceAll(RegExp(r'[/\\:*?"<>|]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final safeName = cleaned.isEmpty ? 'novyn_download' : cleaned;
    var target = File(downloads.path + '/' + safeName);
    final dot = safeName.lastIndexOf('.');
    final stem = dot > 0 ? safeName.substring(0, dot) : safeName;
    final extension = dot > 0 ? safeName.substring(dot) : '';
    var suffix = 1;
    while (await target.exists()) {
      target = File(
        downloads.path + '/' + stem + ' (' + suffix.toString() + ')' + extension,
      );
      suffix++;
    }
    await target.writeAsBytes(bytes, flush: true);
    return target;
  }

  // ── Compatibility methods used by old screens ─────────────────────────────

  // GET /api/chats/:uid — returns raw chat list (old Flutter backend format)
  static Future<List<Map<String, dynamic>>> getChats(String uid) async {
    // novyn-chat exposes friend/conversation list via the socket (friend_list).
    // As a REST fallback, hit the session endpoint and return an empty list —
    // the real data comes through the socket after resume_session.
    return [];
  }

  // Open a chat (no-op on novyn-chat; chatId is derived from usernames)
  static Future<Map<String, dynamic>?> openChat(
      String myUsername, String peerUsername) async {
    // novyn-chat doesn't need a separate "open chat" REST call.
    // chatId is just the peer's username (stored in SocketService.currentChatWith).
    return {'chatId': peerUsername};
  }

  // GET messages for a chat
  static Future<List<Message>> getMessages(
    String chatId, {
    String? myUid, // kept for compatibility; ignored (cookie auth)
    String? myUsername,
    String? before,
    int limit = 50,
  }) {
    return getHistory(
      chatId,
      kind: 'friend',
      myUsername: myUsername ?? myUid,
      limit: limit,
    );
  }

  // Mark messages as read
  static Future<void> markRead(String chatId, String uid) async {
    try {
      await http
          .post(
            Uri.parse('$baseUrl/api/chats/$chatId/read'),
            headers: _authHeaders,
            body: jsonEncode({'uid': uid}),
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  // Log a completed call
  static Future<void> logCall({
    required String callerId,
    required String receiverId,
    required String type,
    required String status,
    int duration = 0,
    String? callId,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/api/calls'),
            headers: await _csrfHeaders(),
            body: jsonEncode({
              'callerId': callerId,
              'receiverId': receiverId,
              'type': normalizeCallType(type),
              'status': status,
              'duration': duration,
              if (callId != null && callId.isNotEmpty) 'callId': callId,
            }),
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        if (body is Map && body['ok'] == true) {
          callLogsRevision.value++;
        }
      }
    } catch (_) {}
  }

  /// Fetch the signed-in account's cloud-backed preference snapshot.
  static Future<Map<String, dynamic>?> getAccountSettings() async {
    await initializeSessionStorage();
    try {
      Future<http.Response> request() => http.get(
            Uri.parse('$baseUrl/api/settings/account'),
            headers: _authHeaders,
          ).timeout(const Duration(seconds: 8));

      var response = await request();
      if (response.statusCode == 401) {
        final refreshed = await refreshSessionStatus();
        if (refreshed == 200) response = await request();
      }
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return null;
      return Map<String, dynamic>.from(decoded);
    } catch (error) {
      debugPrint('[NovynSettings] Cloud settings read deferred: $error');
      return null;
    }
  }

  /// Save the complete account preference snapshot. This is called only after
  /// the local UI/cache has already updated, so cloud latency never blocks UI.
  static Future<Map<String, dynamic>?> saveAccountSettings(
    Map<String, dynamic> settings,
  ) async {
    try {
      final response = await http.put(
        Uri.parse('$baseUrl/api/settings/account'),
        headers: await _csrfHeaders(),
        body: jsonEncode({'settings': settings}),
      ).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return null;
      return Map<String, dynamic>.from(decoded);
    } catch (error) {
      debugPrint('[NovynSettings] Cloud settings write deferred: $error');
      return null;
    }
  }

  // Update profile fields
  static Future<Map<String, dynamic>?> updateProfile({
    required String name,
    required String bio,
    String? username,
    int? age,
    String? gender,
    String? avatarId,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/profile/update'),
            headers: await _csrfHeaders(),
            body: jsonEncode({
              'displayName': name,
              'bio': bio,
              if (username != null) 'username': username,
              if (age != null) 'age': age,
              if (gender != null) 'gender': gender,
              if (avatarId != null) 'avatarId': avatarId,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(res.body));
      }
      String message = 'Update failed';
      try {
        final body = jsonDecode(res.body);
        if (body is Map) {
          message = (body['error'] ?? body['message'] ?? message).toString();
        }
      } catch (_) {}
      return {'error': message};
    } catch (e) {
      return {'error': 'Network error: $e'};
    }
  }

  // Update presence/status
  static Future<void> updatePresence(String mode) async {
    final res = await http
        .post(
          Uri.parse('$baseUrl/api/profile/presence'),
          headers: _authHeaders,
          body: jsonEncode({'mode': mode}),
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      var message = 'Status update failed (${res.statusCode}).';
      try {
        final body = jsonDecode(res.body);
        if (body is Map && body['message'] != null) {
          message = body['message'].toString();
        }
      } catch (_) {}
      throw StateError(message);
    }
  }

  // Check username availability
  static Future<bool?> checkUsername(String username) async {
    try {
      final res = await http
          .get(
            Uri.parse(
                '$baseUrl/api/users/check-username?username=${Uri.encodeComponent(username)}'),
            headers: _authHeaders,
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        return body['available'] == true;
      }
    } catch (_) {}
    return null;
  }

  // Update privacy settings
  static Future<void> updatePrivacySettings({
    String? lastSeenVisibility,
    String? profilePhotoVisibility,
    bool? readReceipts,
  }) async {
    try {
      await http
          .post(
            Uri.parse('$baseUrl/api/profile/privacy'),
            headers: _authHeaders,
            body: jsonEncode({
              if (lastSeenVisibility != null)
                'lastSeenVisibility': lastSeenVisibility,
              if (profilePhotoVisibility != null)
                'profilePhotoVisibility': profilePhotoVisibility,
              if (readReceipts != null) 'readReceipts': readReceipts,
            }),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  // Change password
  static Future<Map<String, dynamic>?> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('$baseUrl/api/auth/change-password'),
            headers: _authHeaders,
            body: jsonEncode({
              'currentPassword': currentPassword,
              'newPassword': newPassword,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) return {'ok': true};
      return {
        'error': jsonDecode(res.body)['message'] ?? 'Password change failed'
      };
    } catch (e) {
      return {'error': 'Network error: $e'};
    }
  }
}
