package pro.aurx.nexo

import android.app.Activity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Build de distribución directa (APK de GitHub / dl.aurx.pro): activa la
 * revisión diaria de versiones y el canal `nexo/updater` para instalar el APK
 * descargado y verificado por SHA-256 y firma.
 */
internal object DirectUpdaterBridge {
    fun onCreate(activity: Activity) {
        if (BuildConfig.DIRECT_DIST) UpdateCheckJob.schedule(activity)
    }

    fun configure(activity: Activity, flutterEngine: FlutterEngine) {
        if (!BuildConfig.DIRECT_DIST) return
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nexo/updater")
            .setMethodCallHandler(ApkInstaller(activity))
    }
}
