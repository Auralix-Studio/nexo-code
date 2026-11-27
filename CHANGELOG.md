# Changelog

All notable changes to Nexo will be documented in this file.

## [Sin publicar]

### Cambios importantes
- **Retorno a arquitectura 100 % directa sin backend ni Firebase**: Nexo se conecta directamente desde el dispositivo a los servicios de la UPLA (Intranet e Idiomas para estudiantes; SIGMA para docentes, autenticación y servicios compartidos), sin servidores intermedios.

### Novedades
- **Preparación completa para Google Play Store**: aislamiento nativo de `src/store` vs. `src/direct` (cero permisos ni clases de instalación de APKs en el `.aab`), reglas de extracción de datos para Android 12+, tráfico HTTPS obligatorio, símbolos nativos incrustados para Android Vitals y licencias de código abierto accesibles desde Acerca de Nexo.
- **Descargas directas por Cloudflare R2 (`dl.aurx.pro`)** para el actualizador de distribución directa con respaldo automático en GitHub Releases.

### Mejoras y correcciones
- Optimización del almacén modular (`AppStore`), deduplicación de solicitudes en vuelo, precarga acotada en paralelo y diagnósticos de conectividad conscientes del rol y ciclo de vida.
- Migración de caché local SQLite v6 y actualización de Términos y Política de Privacidad v7.

## [2.1.0] - 2026-11-20

### Novedades
- Add backend client for API communication and session management

## [2.0.1] - 2026-11-17

### Correcciones
- app: Drop stale local data, wait longer for a waking server

## [2.0.0] - 2026-11-15

### Cambios importantes
- **Nueva arquitectura con servidor propio**: la aplicación ahora se comunica exclusivamente a través de la API de Nexo, con caché temporal encriptada, renovación automática de sesión sin reenviar contraseñas y protección contra sobrecarga en redes compartidas del campus.

### Novedades
- **Avisos de notas al instante (Android)**: recibe una notificación push cuando un docente registra o actualiza tus calificaciones desde Nexo, con opción para activarla o desactivarla en Ajustes.
- **Modo docente rediseñado**: nuevo diseño de pantallas docentes, guardado automático de notas en borrador y deduplicación de asignaturas.
- **Integraciones y calendario**: pantalla para gestionar conexiones autorizadas y suscripción de calendario académico.

### Correcciones y mejoras
- Arranque y cambio de pestaña más rápidos reutilizando datos vigentes en caché sin repetir consultas innecesarias.
- Actualización de Términos y Condiciones, Política de Privacidad y Política de Cookies (versión 6).

## [1.12.4] - 2026-11-10

### Correcciones
- android: Incluir flutter_native_splash en release y optimizar empaquetado JNI

## [1.12.3] - 2026-11-10

### Otros cambios
- Deps + Flutter SDK 3.47.9 + renombrado a pro.aurx.nexo (#24)

## [1.12.2] - 2026-10-29

### Correcciones
- seguridad: Eliminar el envío de credenciales a servidores externos (#22)

## [1.12.1] - 2026-10-28

### Correcciones
- android: Conservar el constructor Room de WorkManager en release

## [1.12.0] - 2026-10-20

### Novedades
- Add connectivity service, update checkers, and native Android widgets

## [1.11.0] - 2026-10-19

### Novedades
- Add session management and shared UI components for user profiles

## [1.10.1] - 2026-10-17

### Correcciones
- ci: Add automated semantic versioning, CI workflows, and build scripts

## [1.10.0] - 2026-10-14

### Tipografía
- **Importa tus propias fuentes**: elige archivos TTF u OTF (también varios estilos de una misma familia, como Regular y Bold) y se aplican a toda la app.
- Las fuentes incluidas ya no se ven engrosadas: los títulos usan el grosor real de la letra en lugar de una negrita artificial.
- Si en la versión anterior elegiste Hypero o Super Mindset, se conserva.

### Actualizaciones
- **Android se actualiza desde la app**: avisa cuando hay una versión nueva (también con la app cerrada, una vez al día) y la instala con un toque, después de comprobar que el archivo es de Nexo y está firmado por Auralix Studio.
- Descargas más livianas: la app baja solo el archivo de tu teléfono, unos 11 MB en la mayoría de equipos.
- La búsqueda de versiones nuevas ya no falla cuando muchas personas usan la misma red, como el Wi-Fi de la universidad.

## [1.9.0] - 2026-10-14

### Tipografía y Diseño
- **Personalización total de fuentes**: posibilidad de cambiar la tipografía en el 100% de la aplicación (Roboto, Sistema nativo, Hypero, Super Mindset o fuentes personalizadas del sistema operativo con vista previa en tiempo real).

### Android y Plataformas
- **Identidad de paquete definitiva**: identificador público actualizado a `com.auralix.nexo` en Android, iOS, Windows, macOS y Linux.

## [1.8.1] - 2026-10-12

### Android
- Nexo para Android va firmado con la clave propia de Auralix Studio.

## [1.8.0] - 2026-10-12

### Cambio rápido de cuenta
- Hasta 5 cuentas guardadas en el dispositivo (almacén seguro del sistema); se cambia con un toque desde Perfil, la barra lateral o Ctrl/Cmd + Shift + A
- El login muestra "Continuar como" con las cuentas guardadas
- "Agregar otra cuenta" conserva la actual; "Cerrar sesión" la olvida del dispositivo
- Si la contraseña cambió en SIGMA, la cuenta queda en la lista y pide la nueva con el usuario ya escrito

### Publicación
- Publicación 100 % automática al fusionar en `main`: versión, tag, compilación de todas las plataformas, verificación de Windows, `SHA256SUMS.txt`, notas con tabla de descargas, release en `Auralix-Studio/nexo` y changelog del sitio (ver docs/versionado.md)

### Docentes
- Inicio reorganizado: saludo, cifras (cursos, alumnos, periodo), agenda de hoy, pendientes y cursos con sus números
- Agenda de hoy con el estado de cada clase y si ya tiene asistencia registrada, con acceso directo a tomarla
- Pendientes: clases de las últimas dos semanas sin asistencia en SIGMA (omite feriados nacionales y se pueden descartar) y alumnos que necesitan atención en todas las secciones (asistencia crítica, cerca del límite o desaprobando)
- Tabla de notas de la sección con la columna de alumnos fija
- Pegar notas desde Excel (por código de alumno o en el orden de la lista), sin adivinar filas ambiguas
- Lo marcado al pasar lista se guarda en el dispositivo y se recupera si la app se cierra o falla el envío
- El horario se arma con las asignaturas ya descargadas: una consulta menos a SIGMA al abrir el inicio
- Nombres de asignaturas legibles y sin paréntesis ("Base de Datos I"); las electivas llevan su etiqueta
- Cabecera del curso y pestaña Cursos en palabras: "Sección A1 · Ciclo 4 · Presencial", horario por día y aula; el NRC queda discreto y copiable
- Foto del docente (SIGMA la guarda en otra carpeta que la de los alumnos)
- Animaciones: cambios de estado con fundido, tarjetas que crecen suave al cargar y cifras que cuentan; todo respeta "reducir movimiento" del sistema

### Correcciones
- "Alumnos: 0" en el inicio docente por rosters vacíos guardados por versiones anteriores
- Métricas del inicio del estudiante otra vez en 2 × 2 en celulares angostos o con letra grande (antes bajaban de a una por fila); la tarjeta se compacta y los montos largos se achican para caber
- Desbordes con letra grande en tomar asistencia, confirmaciones e inicio docente

### Legal
- Términos y Condiciones, Política de Privacidad y Política de Cookies completos, con ley peruana aplicable y límites de responsabilidad, a nombre de Auralix Studio (versión 4: se pide aceptarlos de nuevo)

## [1.7.1] - 2026-09-26

### Correcciones
- Indicadores de sincronización ("Consultado al servidor", "Guardado") eliminados de la UI — ya no aparecen en ninguna pantalla
- Próxima clase en inicio ahora muestra un skeleton animado mientras carga en lugar de espacio en blanco

## [1.7.0] - 2026-09-26

### Mejoras
- Ventana de escritorio abre más grande al iniciar (1100×680 en lugar de 800×480)
- Indicador de sincronización solo visible cuando es relevante (caché, error o cargando) — ya no aparece cuando los datos son frescos del servidor

### Correcciones
- Indicador "Consultado al servidor" ya no se muestra innecesariamente en Horario y Pagos
- Ventana de Windows ya no arranca pequeña en escritorio

## [1.6.8] - 2026-09-26

### Mejoras
- Release inicial publicado en GitHub
