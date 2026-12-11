import 'dart:async' as dart_async;
import 'dart:convert';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;
import 'package:nexo/core/config.dart';
import 'package:nexo/core/errors.dart';
import 'package:nexo/core/session_scope.dart';
import 'package:nexo/data/repositories/json_helpers.dart';

/// Resultado del intento de login en el portal del Centro de Idiomas.
enum IdiomasLoginResult { success, invalidCredentials, networkError }

/// Cliente HTTP directo contra el Centro de Idiomas UPLA (solo estudiantes):
/// - Auth: `https://services.upla.edu.pe/Login`
/// - API: `https://apidiomas.upla.edu.pe`
class IdiomasClient {
  IdiomasClient({required http.Client transport, SessionScope? scope})
    : _http = transport,
      scope = scope ?? SessionScope();

  final http.Client _http;
  final SessionScope scope;
  String? _token;
  Future<IdiomasLoginResult>? _reauthInFlight;

  Future<IdiomasLoginResult> Function()? reauthenticate;

  bool get hasToken => _token != null && _token!.isNotEmpty;

  void invalidate() {
    _token = null;
    _reauthInFlight = null;
    reauthenticate = null;
  }

  /// Inicia sesión en el portal de Idiomas.
  /// Diferencia credenciales inválidas de error de red.
  Future<IdiomasLoginResult> login(String username, String password) =>
      scope.run(() async {
        try {
          final res = await _http
              .post(
                Uri.parse('${AppConfig.idiomasAuthBaseUrl}/Login'),
                headers: const {
                  'Content-Type': 'application/json',
                  'User-Agent': AppConfig.userAgent,
                },
                body: jsonEncode({'codigo': username, 'contraseña': password}),
              )
              .timeout(AppConfig.idiomasTimeout);
          scope.check();

          if (res.statusCode == 200) {
            final data = jsonDecode(res.body);
            if (data is Map && data['rpta'] == 'Correcto') {
              final tok = data['token']?.toString();
              if (tok != null && tok.isNotEmpty) {
                _token = tok;
                return IdiomasLoginResult.success;
              }
            }
            return IdiomasLoginResult.invalidCredentials;
          }
          if (res.statusCode >= 500) {
            return IdiomasLoginResult.networkError;
          }
          return IdiomasLoginResult.invalidCredentials;
        } on StaleSessionException {
          rethrow;
        } catch (_) {
          return IdiomasLoginResult.networkError;
        }
      });

  Future<IdiomasLoginResult> _reauthOnce() {
    scope.check();
    final existing = _reauthInFlight;
    if (existing != null) return existing;
    late final Future<IdiomasLoginResult> request;
    request = scope
        .run(() async {
          final cb = reauthenticate;
          if (cb == null) return IdiomasLoginResult.invalidCredentials;
          return await cb();
        })
        .whenComplete(() {
          if (identical(_reauthInFlight, request)) _reauthInFlight = null;
        });
    return _reauthInFlight = request;
  }

  /// Ejecuta un GET autenticado contra `apidiomas.upla.edu.pe` y extrae
  /// `resultado` como lista. Si recibe 401 intenta renovar una vez.
  Future<List<dynamic>> getResultList(String path, {bool isRetry = false}) =>
      scope.run(() async {
        final sentToken = _token;
        if (sentToken == null || sentToken.isEmpty) {
          throw const NetworkException('Token de Idiomas no disponible.');
        }

        try {
          final clean = path.startsWith('/') ? path.substring(1) : path;
          final res = await _http
              .get(
                Uri.parse('${AppConfig.idiomasApiBaseUrl}/$clean'),
                headers: {
                  'Authorization': 'Bearer $sentToken',
                  'User-Agent': AppConfig.userAgent,
                },
              )
              .timeout(AppConfig.idiomasTimeout);
          scope.check();

          if (res.statusCode == 401) {
            if (!isRetry && reauthenticate != null) {
              if (_token != null && _token != sentToken) {
                return await getResultList(path, isRetry: true);
              }
              _token = null;
              final outcome = await _reauthOnce();
              scope.check();
              if (outcome == IdiomasLoginResult.success) {
                return await getResultList(path, isRetry: true);
              }
            } else {
              _token = null;
            }
            throw const NetworkException('Sesión de Idiomas expirada.');
          }
          if (res.statusCode >= 500) {
            throw ServerException(
              'API de Idiomas no disponible (${res.statusCode})',
              status: res.statusCode,
              retryAfter: parseRetryAfter(res.headers['retry-after']),
            );
          }
          if (res.statusCode == 200) {
            final data = jsonDecode(res.body);
            if (data is Map && data['resultado'] is List) {
              return data['resultado'] as List<dynamic>;
            }
          }
          return const [];
        } on dart_async.TimeoutException {
          throw const TimeoutException(
            'Centro de Idiomas no respondió a tiempo.',
          );
        } on ApiException {
          rethrow;
        } on StaleSessionException {
          rethrow;
        } catch (e) {
          debugPrint('Centro de Idiomas: error de red: $e');
          throw NetworkException(
            networkErrorMessage(e, 'el Centro de Idiomas'),
          );
        }
      });
}
