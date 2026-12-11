# build_play_store.ps1 — Compila y verifica el App Bundle (.aab) para Google Play Store
#
# Uso:
#   powershell -ExecutionPolicy Bypass -File scripts\build_play_store.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\build_play_store.ps1 -WithTestApk
#
# Qué garantiza:
#   1. Firma obligatoria con android/key.properties (nunca debug key).
#   2. Compila con --dart-define=STORE_BUILD=true (sin actualizador interno en
#      Dart ni clases/recursos/permisos de instalación de APKs en Android).
#   3. Verifica el manifiesto fusionado (sin REQUEST_INSTALL_PACKAGES, sin
#      USE_EXACT_ALARM, sin AD_ID, sin UpdateCheckJob ni FileProvider .updates).
#   4. Verifica símbolos nativos incrustados (Android Vitals) y alineación
#      ELF de 16 KB en bibliotecas nativas de 64 bits (requisito de Google Play).
#   5. Verifica que el certificado de firma no sea la clave de depuración.

param(
  [switch]$WithTestApk,
  [switch]$SkipAnalyze,
  [switch]$SkipBundleBuild
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$androidDir = Join-Path $root 'android'
$keyPropsPath = Join-Path $androidDir 'key.properties'

# 1. Leer versión desde pubspec.yaml
$verLine = [System.IO.File]::ReadAllLines((Join-Path $root 'pubspec.yaml'), [System.Text.Encoding]::UTF8) |
  Where-Object { $_ -match '^\s*version:\s*(.+)$' } |
  Select-Object -First 1
if (-not $verLine) { throw 'No se encontró version: en pubspec.yaml' }
$fullVer = ($verLine -replace '^\s*version:\s*', '').Trim()
$verParts = $fullVer.Split('+')
$rawVer = $verParts[0].Trim()
$buildNum = if ($verParts.Count -gt 1) { [int]$verParts[1].Trim() } else { 0 }
$versionCode = 100000 + $buildNum * 10

Write-Host ""
Write-Host "=== NEXO · PLAY STORE BUILD v$rawVer+$buildNum (versionCode $versionCode) ===" -ForegroundColor Cyan

# 2. Verificar key.properties y existencia del keystore (sin imprimir secretos)
if (-not (Test-Path $keyPropsPath)) {
  throw "Falta android/key.properties. Copia android/key.properties.example y configura tu keystore de subida antes de compilar para Google Play."
}
$props = @{}
Get-Content $keyPropsPath | ForEach-Object {
  if ($_ -match '^([^#=]+)=(.*)$') { $props[$matches[1].Trim()] = $matches[2].Trim() }
}
$storeFile = $props['storeFile']
if (-not $storeFile) { throw 'storeFile no está definido en android/key.properties.' }
$resolvedKeystore = if ([System.IO.Path]::IsPathRooted($storeFile)) { $storeFile } else { Join-Path $androidDir $storeFile }
if (-not (Test-Path $resolvedKeystore)) {
  throw "No se encontró el archivo de keystore configurado en android/key.properties."
}
Write-Host "[OK] Keystore de release verificado." -ForegroundColor Green

Push-Location $root
try {
  if (-not $SkipAnalyze) {
    Write-Host "`n[1/5] Verificando código (flutter analyze)..." -ForegroundColor Yellow
    flutter analyze --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'flutter analyze falló.' }
  }

  # 3. Compilar App Bundle (.aab) para Google Play
  if (-not $SkipBundleBuild) {
    Write-Host "`n[2/5] Compilando App Bundle (.aab) con STORE_BUILD=true..." -ForegroundColor Yellow
    $symbolsDir = 'build/symbols/play-store'
    flutter build appbundle --release `
      --dart-define=STORE_BUILD=true `
      --obfuscate `
      --split-debug-info=$symbolsDir `
      --android-skip-build-dependency-validation
    if ($LASTEXITCODE -ne 0) { throw 'flutter build appbundle falló.' }
  } else {
    Write-Host "`n[2/5] Reutilizando App Bundle (.aab) ya compilado..." -ForegroundColor DarkGray
  }

  $aabSrc = Join-Path $root 'build\app\outputs\bundle\release\app-release.aab'
  if (-not (Test-Path $aabSrc)) { throw "No se encontró el .aab generado en $aabSrc" }

  # 4. Auditar manifiesto fusionado de release (ignorando comentarios XML)
  Write-Host "`n[3/5] Auditando manifiesto fusionado..." -ForegroundColor Yellow
  $manifestPath = Get-ChildItem (Join-Path $root 'build\app\intermediates\merged_manifests\release') -Filter 'AndroidManifest.xml' -Recurse -ErrorAction SilentlyContinue |
    Select-Object -First 1
  if (-not $manifestPath) { throw 'No se encontró el AndroidManifest.xml fusionado.' }
  $manifestRaw = Get-Content $manifestPath.FullName -Raw
  $manifestNoComments = [regex]::Replace($manifestRaw, '<!--[\s\S]*?-->', '')
  [xml]$manifestDoc = $manifestRaw
  $ns = New-Object System.Xml.XmlNamespaceManager($manifestDoc.NameTable)
  $ns.AddNamespace('android', 'http://schemas.android.com/apk/res/android')

  $declaredPermissions = @($manifestDoc.SelectNodes('//uses-permission') | ForEach-Object { $_.GetAttribute('name', 'http://schemas.android.com/apk/res/android') })
  Write-Host "  Permisos declarados: $($declaredPermissions -join ', ')" -ForegroundColor DarkGray

  $forbiddenPermissions = @(
    'android.permission.REQUEST_INSTALL_PACKAGES',
    'android.permission.USE_EXACT_ALARM',
    'com.google.android.gms.permission.AD_ID',
    'android.permission.QUERY_ALL_PACKAGES'
  )
  foreach ($perm in $forbiddenPermissions) {
    if ($declaredPermissions -contains $perm) {
      throw "BLOQUEADO: El manifiesto fusionado de Play Store declara el permiso prohibido '$perm'."
    }
  }
  foreach ($token in @('UpdateCheckJob', 'pro.aurx.nexo.updates', 'ApkInstaller')) {
    if ($manifestNoComments -match [regex]::Escape($token)) {
      throw "BLOQUEADO: El manifiesto fusionado de Play Store contiene '$token'."
    }
  }
  $appNode = $manifestDoc.SelectSingleNode('/manifest/application')
  $androidNs = 'http://schemas.android.com/apk/res/android'
  if ($appNode.GetAttribute('usesCleartextTraffic', $androidNs) -ne 'false') {
    throw 'BLOQUEADO: Falta android:usesCleartextTraffic="false" en el manifiesto fusionado.'
  }
  if ($appNode.GetAttribute('allowBackup', $androidNs) -ne 'false') {
    throw 'BLOQUEADO: Falta android:allowBackup="false" en el manifiesto fusionado.'
  }
  if (-not $appNode.GetAttribute('dataExtractionRules', $androidNs)) {
    throw 'BLOQUEADO: Falta android:dataExtractionRules en el manifiesto fusionado.'
  }
  if ($appNode.GetAttribute('extractNativeLibs', $androidNs) -ne 'false') {
    throw 'BLOQUEADO: Se esperaba android:extractNativeLibs="false" para alineación de 16 KB.'
  }
  Write-Host "[OK] Manifiesto limpio: sin permisos restringidos ni componentes de auto-actualización." -ForegroundColor Green

  # 5. Auditar contenido del .aab (sin recursos direct, con símbolos nativos y alineación 16 KB)
  Write-Host "`n[4/5] Auditando contenido del .aab (símbolos, clases y alineación 16 KB)..." -ForegroundColor Yellow
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip = [System.IO.Compression.ZipFile]::OpenRead($aabSrc)
  try {
    $entries = @($zip.Entries | ForEach-Object { $_.FullName })
    if ($entries -match 'nexo_update_paths') {
      throw 'BLOQUEADO: nexo_update_paths.xml está presente dentro del .aab.'
    }
    $hasSymbols = $entries | Where-Object { $_ -like 'BUNDLE-METADATA/com.android.tools.build.debugsymbols/*' }
    if (-not $hasSymbols) {
      Write-Warning 'No se detectaron símbolos nativos en BUNDLE-METADATA/com.android.tools.build.debugsymbols/.'
    } else {
      Write-Host "[OK] Símbolos nativos incrustados en el .aab ($($hasSymbols.Count) archivos)." -ForegroundColor Green
    }

    # Verificar firma RSA/EC distinta de Android Debug
    $sigEntry = $zip.Entries | Where-Object { $_.FullName -match '^META-INF/.*\.(RSA|DSA|EC)$' } | Select-Object -First 1
    if (-not $sigEntry) { throw 'BLOQUEADO: El .aab no contiene firma META-INF/*.RSA|EC.' }
    $keytool = Get-Command keytool -ErrorAction SilentlyContinue
    if ($keytool) {
      $tmpCert = Join-Path ([System.IO.Path]::GetTempPath()) ("nexo-cert-" + [guid]::NewGuid().ToString() + ".rsa")
      try {
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($sigEntry, $tmpCert, $true)
        $certInfo = & keytool -printcert -file $tmpCert 2>&1 | Out-String
        if ($certInfo -match 'CN=Android Debug') {
          throw 'BLOQUEADO: El .aab fue firmado con la clave de depuración (CN=Android Debug).'
        }
        $ownerLine = ($certInfo -split "`n" | Where-Object { $_ -match 'Owner:|Propietario:' } | Select-Object -First 1).Trim()
        Write-Host "[OK] Firma de release verificada ($ownerLine)." -ForegroundColor Green
      } finally {
        Remove-Item $tmpCert -Force -ErrorAction SilentlyContinue
      }
    }

    # Verificar alineación ELF de 16 KB en todas las bibliotecas nativas de 64 bits
    $readelf = Get-ChildItem "$env:LOCALAPPDATA\Android\sdk\ndk" -Filter 'llvm-readelf.exe' -Recurse -ErrorAction SilentlyContinue |
      Sort-Object FullName -Descending | Select-Object -First 1
    if ($readelf) {
      $soEntries = $zip.Entries | Where-Object { $_.FullName -match '^base/lib/(arm64-v8a|x86_64)/.*\.so$' }
      $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("nexo-elf-" + [guid]::NewGuid().ToString())
      New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
      try {
        $checked = 0
        foreach ($so in $soEntries) {
          $outFile = Join-Path $tmpDir ($so.FullName -replace '[/\\]', '_')
          [System.IO.Compression.ZipFileExtensions]::ExtractToFile($so, $outFile, $true)
          $ph = & $readelf.FullName -l $outFile 2>&1 | Out-String
          $loads = @($ph -split "`n" | Where-Object { $_ -match '^\s*LOAD\s+' })
          foreach ($line in $loads) {
            if ($line -match '0x([0-9a-fA-F]+)\s*$') {
              $align = [Convert]::ToInt64($matches[1], 16)
              if ($align -lt 16384) {
                throw "BLOQUEADO: $($so.FullName) tiene segmento LOAD con alineación $align (< 16384 / 16 KB)."
              }
            }
          }
          $checked++
        }
        Write-Host "[OK] Alineación de páginas de 16 KB verificada en $checked bibliotecas nativas de 64 bits." -ForegroundColor Green
      } finally {
        Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
      }
    } else {
      Write-Warning 'llvm-readelf no encontrado en el NDK; omitida verificación ELF de 16 KB.'
    }
  } finally {
    $zip.Dispose()
  }

  # 6. Copiar artefactos a dist/play-store/
  Write-Host "`n[5/5] Copiando artefactos..." -ForegroundColor Yellow
  $outDir = Join-Path $root 'dist\play-store'
  New-Item -ItemType Directory -Force -Path $outDir | Out-Null
  $aabDest = Join-Path $outDir "nexo-v$rawVer-play-store.aab"
  Copy-Item $aabSrc $aabDest -Force
  $aabMB = [math]::Round((Get-Item $aabDest).Length / 1MB, 2)
  Write-Host "  + $aabDest ($aabMB MB)" -ForegroundColor Green

  if ($WithTestApk) {
    Write-Host "`nCompilando APK de prueba en modo Play Store (STORE_BUILD=true)..." -ForegroundColor Yellow
    flutter build apk --release `
      --dart-define=STORE_BUILD=true `
      --target-platform android-arm,android-arm64 `
      --obfuscate `
      --split-debug-info=build/symbols/play-test-apk `
      --android-skip-build-dependency-validation
    if ($LASTEXITCODE -ne 0) { throw 'flutter build apk (play-test) falló.' }
    $apkSrc = Join-Path $root 'build\app\outputs\flutter-apk\app-release.apk'
    $apkDest = Join-Path $outDir "nexo-v$rawVer-play-test.apk"
    Copy-Item $apkSrc $apkDest -Force
    $apkMB = [math]::Round((Get-Item $apkDest).Length / 1MB, 2)
    Write-Host "  + $apkDest ($apkMB MB)" -ForegroundColor Green
  }

  Write-Host "`nListo para subir a Google Play Console." -ForegroundColor Cyan
} finally {
  Pop-Location
}
