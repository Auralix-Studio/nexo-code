class UpdateConfig {
  static const String repo = 'auralix-studio/nexo';
  static const String cdnHost = 'dl.aurx.pro';
  static const String cdnPrefix = '/nexo/releases';

  /// Lo publica el release en el sitio (GitHub Pages, servido por CDN). La
  /// revisión diaria nativa de Android usa la misma URL (UpdateCheckJob.kt).
  static const String manifestUrl = 'https://nexo.aurx.pro/version.json';

  /// El mismo archivo, subido al último release.
  static const String manifestFallbackUrl =
      'https://github.com/$repo/releases/latest/download/version.json';

  static bool isWindowsAsset(String name) {
    final n = name.toLowerCase();
    return RegExp(r'^nexo-v\d+\.\d+\.\d+-setup-x64\.exe$').hasMatch(n);
  }

  static const Duration checkInterval = Duration(hours: 24);
}

class StoreBuild {
  static const bool isStore = bool.fromEnvironment('STORE_BUILD');
}

class AppConfig {
  static const String appVersion = '2.1.0';
  static const int appBuild = 35;

  /// SIGMA UPLA (autenticación institucional, módulo docente y servicios
  /// compartidos como Wi-Fi y publicaciones).
  static const String apiBaseUrl = 'https://sigma.upla.edu.pe/api';

  /// Intranet UPLA (portal principal para estudiantes: matrícula, horario,
  /// notas, récord académico y pagos).
  static const String intranetBaseUrl = 'https://intranet.upla.edu.pe';

  /// Centro de Idiomas UPLA (para estudiantes).
  static const String idiomasAuthBaseUrl = 'https://services.upla.edu.pe';
  static const String idiomasApiBaseUrl = 'https://apidiomas.upla.edu.pe';

  static const String nomSys = 'SIGMA';
  static const Duration httpTimeout = Duration(seconds: 30);
  static const Duration idiomasTimeout = Duration(seconds: 15);
  static const String userAgent =
      'Nexo-UPLA/$appVersion (Flutter; multiplatform)';
  static const String tipDI = '12';

  /// Foto institucional. Igual que el cliente oficial de SIGMA: los códigos
  /// de alumno (7 caracteres, p. ej. U01025B) están en `FotosAlum/037000…`;
  /// los de docente (DNI de 8 dígitos) en `PhotD/…`.
  static String photoUrlFor(String code) {
    final c = code.trim();
    return c.length == 7
        ? 'https://academico.upla.edu.pe/FotosAlum/037000$c.jpg'
        : 'https://academico.upla.edu.pe/PhotD/$c.jpg';
  }
}

class LegalTerms {
  // v7: retorno a arquitectura 100 % directa sin servidor intermedio. Las
  // credenciales y los datos académicos se guardan solo en el dispositivo y
  // las consultas van directamente a los servicios de la UPLA (Intranet,
  // SIGMA y Centro de Idiomas).
  static const int version = 7;
  static final DateTime updatedAt = DateTime(2026, 11, 26);
}
