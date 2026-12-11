import 'dart:io';

/// Helpers compartidos de decodificación JSON y cabeceras HTTP.
/// Evitan repetir parseos defensivos en clientes y repositorios.

String jsonString(Object? value) => value?.toString().trim() ?? '';

int? jsonInt(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

double? jsonDouble(Object? value) {
  if (value == null) return null;
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) {
    return double.tryParse(value.trim().replaceAll(',', '.'));
  }
  return null;
}

bool jsonBool(Object? value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final t = value.trim().toLowerCase();
    return t == 'true' || t == '1' || t == 's' || t == 'si' || t == 'sí';
  }
  return false;
}

Map<String, dynamic> jsonMap(Object? raw) =>
    raw is Map ? raw.cast<String, dynamic>() : const {};

List<Map<String, dynamic>> jsonMaps(Object? raw) => raw is List
    ? raw.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList()
    : const [];

/// Parsea `Retry-After` (segundos enteros o fecha HTTP) sin lanzar excepciones.
Duration? parseRetryAfter(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final trimmed = raw.trim();
  final seconds = int.tryParse(trimmed);
  if (seconds != null) {
    return Duration(seconds: seconds < 0 ? 0 : seconds);
  }
  try {
    final target = HttpDate.parse(trimmed);
    final diff = target.difference(DateTime.now().toUtc());
    return diff.isNegative ? Duration.zero : diff;
  } catch (_) {
    return null;
  }
}
