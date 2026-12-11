# Lista de verificación para publicación en Google Play Store

Referencia técnica y de políticas para publicar **Nexo** (`pro.aurx.nexo`) en Google Play Console desde la arquitectura 100 % directa (sin servidor intermedio ni Firebase).

## 1. Compilación y artefacto

Compilar siempre con el script verificado (exige `android/key.properties` y `--dart-define=STORE_BUILD=true`):

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build_play_store.ps1
```

Para generar también un APK instalable idéntico al build de tienda (para probar en teléfono antes de subir):

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build_play_store.ps1 -WithTestApk
```

Salida:
- `dist/play-store/nexo-v<version>-play-store.aab` — subir a Play Console.
- `build/symbols/play-store/` — símbolos Dart (`--split-debug-info`) para `flutter symbolize`.
- Los símbolos nativos (`.so`) ya van incrustados en el `.aab` (`debugSymbolLevel = "SYMBOL_TABLE"`).

## 2. Requisitos técnicos cubiertos en el proyecto

- **ID de aplicación:** `pro.aurx.nexo`
- **SDK:** `minSdk = 24`; `compileSdk` y `targetSdk` vienen de la versión de Flutter fijada en la CI (`flutter.compileSdkVersion` y `flutter.targetSdkVersion`). Confirma en Play Console que el `targetSdk` del `.aab` cumple el mínimo vigente.
- **Alineación de páginas de 16 KB:** bibliotecas nativas sin comprimir en `.aab` (`useLegacyPackaging = false`) y `sqlite3_flutter_libs >= 0.5.25` verificadas con `llvm-readelf`.
- **Aislamiento total del actualizador directo:** en `STORE_BUILD=true` solo se compila `android/app/src/store/kotlin/pro/aurx/nexo/DirectUpdaterBridge.kt` (no-op). No entran en el `.aab` `ApkInstaller`, `UpdateCheckJob`, `nexo_update_paths.xml`, `FileProvider (.updates)` ni `REQUEST_INSTALL_PACKAGES`. Además, Gradle bloquea cualquier `bundle*` sin `STORE_BUILD=true`.
- **Red y respaldos seguros:** `usesCleartextTraffic="false"` (HTTPS obligatorio), `allowBackup="false"`, `fullBackupContent="false"` y `dataExtractionRules="@xml/data_extraction_rules"` (Android 12+).
- **R8 y reducción de recursos:** activos en release con regla keep de WorkManager/Room en `android/app/proguard-rules.pro`.
- **Licencias de código abierto:** accesibles desde **Acerca de Nexo → Licencias de código abierto**.

## 3. Permisos declarados en el `.aab`

| Permiso | Uso | Notas para Play Console |
|---|---|---|
| `INTERNET` | Comunicación directa HTTPS con UPLA (SIGMA, Intranet, Idiomas) | Estándar, no requiere declaración |
| `ACCESS_NETWORK_STATE` | Detección de conexión (`connectivity_plus`) | Estándar, no requiere declaración |
| `POST_NOTIFICATIONS` | Recordatorios locales de clases y pagos (Android 13+) | Opcional; solicitado al activar avisos |
| `SCHEDULE_EXACT_ALARM` | Recordatorios puntuales antes de cada clase | Si el usuario lo niega en Android 14+, cae automáticamente a alarmas inexactas. No se declara `USE_EXACT_ALARM`. |
| `RECEIVE_BOOT_COMPLETED` | Reprogramar recordatorios locales tras reiniciar el equipo | Estándar (`flutter_local_notifications`) |
| `VIBRATE` | Vibración en notificaciones locales | Estándar |

No se declaran `REQUEST_INSTALL_PACKAGES`, `USE_EXACT_ALARM`, `AD_ID`, ubicación, cámara, micrófono ni acceso a almacenamiento compartido.

## 4. Seguridad de datos (Data Safety en Play Console)

Con la arquitectura directa (`STORE_BUILD=true`):
- **¿La app recopila o comparte datos del usuario con el desarrollador o terceros?** **No.**
  - Nexo no cuenta con servidor propio, ni Firebase, ni analítica, ni SDKs de publicidad.
  - En la compilación de Google Play tampoco consulta GitHub ni `nexo.aurx.pro`/`dl.aurx.pro`.
  - Las credenciales y consultas se envían únicamente en HTTPS directo desde el dispositivo del usuario hacia los servidores institucionales de la UPLA (`*.upla.edu.pe`).
- **Almacenamiento local y eliminación:** credenciales y tokens en Android Keystore (`flutter_secure_storage`), caché académica local en SQLite. Nexo no crea cuentas en servidores propios; cerrar sesión o desinstalar elimina de inmediato todos los datos locales.
- **Publicidad:** declarar **No contiene anuncios**.

## 5. Pasos manuales en Play Console antes de enviar a revisión

1. **Actualizar la Política de Privacidad pública (`nexo-web/privacy.html`):**
   - La web `https://nexo.aurx.pro/privacy.html` debe reflejar la **versión 7** (arquitectura directa sin backend) igual que `assets/legal/privacidad_es.md` antes de enviarla en Play Console, para que coincida 100 % con el formulario de Seguridad de datos.
2. **Acceso a la app (App Access):**
   - Porque la app requiere iniciar sesión con una cuenta institucional de la UPLA, en **Política de la app → Acceso a la app** indicar que parte o toda la funcionalidad requiere inicio de sesión y proporcionar instrucciones claras (o credenciales de prueba si se dispone de una cuenta de demostración) para que el equipo revisor de Google Play pueda verificar la app sin rechazo.
3. **Aviso de app no oficial (Suplantación de identidad):**
   - En el título, subtítulo y primeras líneas de la descripción en Play Store, dejar explícito que Nexo es un **cliente independiente y no oficial** (no afiliado ni respaldado por la UPLA) y evitar usar escudos o marcas registradas de la universidad en el ícono o gráfico de funciones.
4. **Público objetivo y contenido:**
   - Audiencia: mayores de 18 años (estudiantes y docentes universitarios), no dirigida a niños.
   - Clasificación de contenido (IARC): completar el cuestionario en Play Console.
5. **Gráficos de la ficha:**
   - Ícono 512×512 PNG (32-bit), gráfico de funciones 1024×500, al menos 2 capturas de teléfono (recomendado 4–6) y capturas de tablet si se habilita distribución en tablets.
6. **Pista inicial recomendada:**
   - Subir primero el `.aab` a **Prueba interna (Internal testing)** para verificar instalación limpia desde Play Store, alertas del Informe previo al lanzamiento (Pre-launch report) y widgets/notificaciones en dispositivos reales antes de pasar a Prueba cerrada / Producción.
