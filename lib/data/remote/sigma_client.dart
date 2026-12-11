import 'dart:async' as dart_async;
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;
import 'package:nexo/core/config.dart';
import 'package:nexo/core/errors.dart';
import 'package:nexo/core/session_scope.dart';
import 'package:nexo/data/repositories/json_helpers.dart';

class ApiEnvelope<T> {
  final bool success;
  final String? mensaje;
  final int? code;
  final T? data;
  const ApiEnvelope({
    required this.success,
    this.mensaje,
    this.code,
    this.data,
  });

  factory ApiEnvelope.fromJson(
    Map<String, dynamic> json,
    T Function(Object? raw) decode,
  ) {
    return ApiEnvelope(
      success: jsonBool(json['success']),
      mensaje: json['mensaje']?.toString(),
      code: jsonInt(json['codigo']),
      data: json.containsKey('data') ? decode(json['data']) : null,
    );
  }
}

/// Resultado de un intento de re-autenticación. Permite distinguir un fallo
/// transitorio del servidor de auth (conservar sesión) de un rechazo real de
/// credenciales (cerrar sesión).
enum ReauthOutcome {
  /// Se obtuvo token/sesión nuevos: reintentar la petición original.
  refreshed,

  /// El servidor rechazó las credenciales: terminar la sesión (logout).
  invalidCredentials,

  /// El servidor de auth no respondió / falló de forma transitoria: NO cerrar
  /// sesión; degradar con gracia (caché + reintento).
  unavailable,
}

/// Cliente HTTP directo contra SIGMA (`https://sigma.upla.edu.pe/api`).
///
/// SIGMA es el portal de los docentes y provee además la autenticación
/// institucional (JWT), cambio de contraseña, Wi-Fi y publicaciones.
class SigmaClient {
  SigmaClient({http.Client? transport, SessionScope? scope})
    : _http = transport ?? http.Client(),
      scope = scope ?? SessionScope();

  final SessionScope scope;
  final http.Client _http;
  String? _token;
  void Function()? onUnauthorized;
  Future<ReauthOutcome> Function()? reauthenticate;

  String? get token => _token;
  void setToken(String? value) => _token = value;

  Future<ApiEnvelope<T>> get<T>(
    String path, {
    Map<String, String>? query,
    bool authorize = true,
    required T Function(Object? raw) decode,
  }) =>
      _send<T>('GET', path, query: query, authorize: authorize, decode: decode);

  Future<ApiEnvelope<T>> post<T>(
    String path, {
    Object? body,
    Map<String, String>? query,
    bool authorize = true,
    required T Function(Object? raw) decode,
  }) => _send<T>(
    'POST',
    path,
    query: query,
    body: body,
    authorize: authorize,
    decode: decode,
  );

  /// Descarga un archivo binario autenticado (p. ej. reportes auxiliares
  /// PDF/XLSX del docente). Devuelve los bytes y el nombre sugerido por
  /// `content-disposition`.
  Future<({Uint8List bytes, String? filename, String? contentType})> getBytes(
    String path, {
    Map<String, String>? query,
    bool isRetry = false,
  }) => scope.run(() async {
    final uri = _buildUri(path, query);
    final sentToken = _token;
    final headers = <String, String>{'User-Agent': AppConfig.userAgent};
    if (sentToken != null) headers['Authorization'] = 'Bearer $sentToken';
    http.Response res;
    try {
      res = await _http
          .get(uri, headers: headers)
          .timeout(AppConfig.httpTimeout * 3);
      scope.check();
    } on StaleSessionException {
      rethrow;
    } on dart_async.TimeoutException {
      throw const TimeoutException('El servidor no respondió a tiempo.');
    } on TimeoutException {
      rethrow;
    } catch (e) {
      debugPrint('SIGMA: error de red: $e');
      throw NetworkException(networkErrorMessage(e, 'SIGMA'));
    }
    final type = res.headers['content-type'];
    final looksHtml = (type ?? '').contains('text/html');
    if ((res.statusCode == 401 || looksHtml) &&
        !isRetry &&
        reauthenticate != null) {
      // Si otra petición ya renovó el token mientras esta volaba, reintentar
      // directo con el token nuevo sin volver a autenticar.
      if (_token != null && _token != sentToken) {
        return getBytes(path, query: query, isRetry: true);
      }
      final outcome = await reauthenticate!();
      scope.check();
      if (outcome == ReauthOutcome.refreshed) {
        return getBytes(path, query: query, isRetry: true);
      }
      if (outcome == ReauthOutcome.invalidCredentials) {
        onUnauthorized?.call();
        throw const SessionExpiredException('Sesión expirada.');
      }
      throw const AuthUnavailableException();
    }
    if (res.statusCode >= 500) {
      String? msg;
      try {
        final j = jsonDecode(utf8.decode(res.bodyBytes));
        if (j is Map) msg = j['mensaje']?.toString();
      } catch (_) {}
      throw ServerException(
        msg ?? 'No se pudo descargar el archivo.',
        status: res.statusCode,
        retryAfter: parseRetryAfter(res.headers['retry-after']),
      );
    }
    if (res.statusCode >= 400 || looksHtml) {
      String? msg;
      try {
        final j = jsonDecode(utf8.decode(res.bodyBytes));
        if (j is Map) msg = j['mensaje']?.toString();
      } catch (_) {}
      throw ServerException(
        msg ?? 'No se pudo descargar el archivo.',
        status: res.statusCode,
      );
    }
    return (
      bytes: res.bodyBytes,
      filename: _filenameFrom(res.headers['content-disposition']),
      contentType: type,
    );
  });

  static String? _filenameFrom(String? disposition) {
    if (disposition == null) return null;
    final star = RegExp(
      r"filename\*=UTF-8''([^;]+)",
      caseSensitive: false,
    ).firstMatch(disposition);
    if (star != null) return Uri.decodeComponent(star.group(1)!.trim());
    final plain = RegExp(
      r'filename="?([^";]+)"?',
      caseSensitive: false,
    ).firstMatch(disposition);
    return plain?.group(1)?.trim();
  }

  Future<ApiEnvelope<T>> _send<T>(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool authorize = true,
    required T Function(Object? raw) decode,
    bool isRetry = false,
  }) => scope.run(() async {
    final uri = _buildUri(path, query);
    final sentToken = authorize ? _token : null;
    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json; charset=utf-8',
      'User-Agent': AppConfig.userAgent,
    };
    if (sentToken != null) {
      headers['Authorization'] = 'Bearer $sentToken';
    }
    http.Response res;
    try {
      final req = http.Request(method, uri)..headers.addAll(headers);
      if (body != null) {
        req.body = jsonEncode(body);
      }
      // El límite incluye el cuerpo: recibir las cabeceras no garantiza que
      // el servidor termine de enviar la respuesta.
      res = await _http
          .send(req)
          .then(http.Response.fromStream)
          .timeout(AppConfig.httpTimeout);
      scope.check();
    } on StaleSessionException {
      rethrow;
    } on dart_async.TimeoutException {
      throw const TimeoutException('El servidor no respondió a tiempo.');
    } on TimeoutException {
      rethrow;
    } catch (e) {
      debugPrint('SIGMA: error de red: $e');
      throw NetworkException(networkErrorMessage(e, 'SIGMA'));
    }

    Map<String, dynamic>? payload;
    final bodyText = utf8.decode(res.bodyBytes, allowMalformed: true);
    final trimmedHead = bodyText.trimLeft();
    final isHtml =
        res.statusCode < 400 &&
        (trimmedHead.startsWith('<!doctype') ||
            trimmedHead.startsWith('<!DOCTYPE') ||
            trimmedHead.startsWith('<html'));
    if (isHtml) {
      // SIGMA devuelve la página HTML de login cuando la sesión murió. Para una
      // petición autorizada esto es la misma condición que un 401.
      if (authorize) {
        return _handleAuthChallenge<T>(
          method,
          path,
          query: query,
          body: body,
          authorize: authorize,
          decode: decode,
          isRetry: isRetry,
          sentToken: sentToken,
          isHtmlChallenge: true,
          expiredMessage: 'Sesión expirada.',
        );
      }
      throw ServerException(
        'El servicio no está disponible temporalmente.',
        status: res.statusCode,
      );
    }

    try {
      final parsed = jsonDecode(bodyText);
      if (parsed is Map<String, dynamic>) payload = parsed;
    } catch (_) {}

    if (res.statusCode == 401) {
      // En login (`authorize: false`), un 401 de SIGMA significa contraseña
      // incorrecta — no una caída del servicio.
      if (!authorize) {
        throw InvalidCredentialsException(
          payload?['mensaje'] as String? ?? 'Usuario o contraseña incorrectos.',
        );
      }
      return _handleAuthChallenge<T>(
        method,
        path,
        query: query,
        body: body,
        authorize: authorize,
        decode: decode,
        isRetry: isRetry,
        sentToken: sentToken,
        isHtmlChallenge: false,
        expiredMessage: payload?['mensaje'] as String? ?? 'Sesión expirada.',
      );
    }
    if (res.statusCode == 403) {
      throw UnauthorizedException(
        payload?['mensaje'] as String? ?? 'Acceso denegado.',
      );
    }
    if (res.statusCode >= 500) {
      throw ServerException(
        payload?['mensaje'] as String? ?? 'Error del servidor',
        status: res.statusCode,
        retryAfter: parseRetryAfter(res.headers['retry-after']),
      );
    }
    if (res.statusCode >= 400) {
      // SIGMA responde 400 con `{success: false}` en login cuando el usuario
      // no existe o está desactivado: son credenciales inválidas.
      if (!authorize && payload != null && !jsonBool(payload['success'])) {
        throw InvalidCredentialsException(
          payload['mensaje'] as String? ?? 'Usuario o contraseña incorrectos.',
        );
      }
      throw BadRequestException(
        payload?['mensaje'] as String? ?? 'Petición rechazada',
        status: res.statusCode,
        payload: payload,
      );
    }
    if (payload == null) {
      return ApiEnvelope<T>(success: false, data: decode(null));
    }
    return ApiEnvelope<T>.fromJson(payload, decode);
  });

  /// Punto único de decisión ante un reto de autenticación (401 o página HTML
  /// de login en una petición autorizada).
  /// - Si otra petición ya renovó el token mientras esta volaba, reintenta sin
  ///   disparar una segunda autenticación.
  /// - `refreshed` → reintenta con el token nuevo.
  /// - `invalidCredentials` → única condición que cierra sesión (logout).
  /// - `unavailable` → transitorio: conserva la sesión y degrada a caché.
  Future<ApiEnvelope<T>> _handleAuthChallenge<T>(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    required bool authorize,
    required T Function(Object? raw) decode,
    required bool isRetry,
    required String? sentToken,
    required bool isHtmlChallenge,
    required String expiredMessage,
  }) async {
    if (authorize && !isRetry && reauthenticate != null) {
      if (_token != null && _token != sentToken) {
        return _send<T>(
          method,
          path,
          query: query,
          body: body,
          authorize: authorize,
          decode: decode,
          isRetry: true,
        );
      }
      final outcome = await reauthenticate!();
      scope.check();
      switch (outcome) {
        case ReauthOutcome.refreshed:
          return _send<T>(
            method,
            path,
            query: query,
            body: body,
            authorize: authorize,
            decode: decode,
            isRetry: true,
          );
        case ReauthOutcome.invalidCredentials:
          onUnauthorized?.call();
          throw SessionExpiredException(expiredMessage);
        case ReauthOutcome.unavailable:
          throw const AuthUnavailableException();
      }
    }
    if (isHtmlChallenge) {
      throw const ServerException(
        'El servicio no está disponible temporalmente.',
        status: 503,
      );
    }
    throw const AuthUnavailableException();
  }

  Uri _buildUri(String path, Map<String, String>? query) {
    final cleanPath = path.startsWith('/') ? path.substring(1) : path;
    final base = Uri.parse('${AppConfig.apiBaseUrl}/$cleanPath');
    if (query == null || query.isEmpty) return base;
    return base.replace(queryParameters: {...base.queryParameters, ...query});
  }

  void close() => _http.close();
}
