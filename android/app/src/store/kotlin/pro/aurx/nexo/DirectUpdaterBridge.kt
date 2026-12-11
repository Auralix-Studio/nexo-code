package pro.aurx.nexo

import android.app.Activity
import io.flutter.embedding.engine.FlutterEngine

/**
 * Build de tienda (Google Play): las actualizaciones las entrega la tienda.
 * Ninguna clase del instalador directo (ApkInstaller, UpdateCheckJob ni
 * FileProvider) se compila ni se empaqueta en el .aab.
 */
internal object DirectUpdaterBridge {
    fun onCreate(activity: Activity) = Unit
    fun configure(activity: Activity, flutterEngine: FlutterEngine) = Unit
}
