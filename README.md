# Nexo · UPLA

Cliente multiplataforma (Android, iOS, Web, Windows, macOS, Linux) 100 %
directo para estudiantes y docentes de la UPLA, sin servidores intermedios.

- **Estudiantes**: Intranet UPLA (matrícula, horario, boletas, detalle, récord
  curricular y pagos) + Centro de Idiomas (matrícula y notas), con servicios
  compartidos y respaldo en SIGMA (autenticación, cambio de contraseña, Wi-Fi,
  publicaciones y resumen).
- **Docentes**: SIGMA UPLA (secciones, horario, rosters, asistencia, registro
  de notas, reportes auxiliares PDF/XLSX y marcación).

## Plataformas soportadas
- Android · iOS · Web · Windows · macOS · Linux (un solo código)

## Stack
- **Flutter** (Material 3, sin paquetes de estado de terceros)
- `package:http` — transporte HTTP directo contra los servicios de la UPLA
- SQLite (`sqflite`) — caché local con propietario por cuenta y limpieza transaccional
- `flutter_secure_storage` — credenciales y sesiones en el almacén seguro nativo
- `shared_preferences` — preferencias no secretos; en web, sesión solo en memoria
- `flutter_local_notifications` — recordatorios locales de clases, pagos y cambios de nota

Ver [almacenamiento y seguridad](docs/storage-security.md) para migraciones,
aislamiento de sesiones (`SessionScope`) y protección de credenciales.

## Arquitectura
```text
lib/
├── main.dart               Arranque no bloqueante y composición de dependencias
├── app/                    Shell de navegación (móvil/escritorio) y atajos
├── core/                   Config, errores, reintentos, almacenamiento, diseño y temas
├── data/
│   ├── app_store.dart      Coordinador de estado reactivo (ChangeNotifier)
│   ├── resolver.dart       Resolución multi-fuente (primaria + respaldo/fusión)
│   ├── local/              CacheManager (SQLite con propietario por cuenta)
│   ├── remote/             SigmaClient, IntranetClient, IdiomasClient, TLS CA bundle
│   ├── repositories/       IntranetRepository, IdiomasRepository, TeacherRepository,
│   │                       SigmaRepository y helpers JSON compartidos
│   ├── services/           SessionService y ConnectivityService (por rol y ciclo de vida)
│   └── store/              Partes modulares (student, payments, teacher, drafts, dashboard)
├── domain/                 Modelos puros, FreshnessTtl, PassingRule, proyecciones
├── platform/
│   ├── notifications/      Notificaciones locales programadas
│   ├── updates/            Actualizaciones con CDN Cloudflare R2 (dl.aurx.pro) y respaldo GitHub
│   ├── widgets/            Widgets de pantalla de inicio (Android)
│   └── windows/            Instalador, proceso y arranque en Windows
├── features/               Pantallas por dominio (home, schedule, grades, payments, teacher, ...)
├── shared/                 Widgets y utilidades reutilizables (colores de nota, formateadores)
└── l10n/                   Localización ES / EN / QU
```

## Cómo correr

### Web (rápido para iterar)
```sh
flutter run -d chrome
```
> ⚠ Los servidores de la UPLA pueden bloquear CORS en navegador. En móvil y
> escritorio no existe esa restricción.

### Escritorio Windows
```sh
flutter run -d windows
```

### Android
```sh
flutter run -d android
```

## Verificación
```sh
flutter analyze
flutter test
```

## Tamaño de distribución
Ver la [auditoría de tamaño](docs/size-audit.md) y ejecutar
`./scripts/measure_size.ps1` para desglosar los artefactos de `dist/`.
Los APK por arquitectura reducen la descarga frente al universal.
