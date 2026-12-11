package pro.aurx.nexo

import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // En tiendas (src/store) es un no-op; en distribución directa
        // (src/direct) programa la revisión diaria de versiones.
        DirectUpdaterBridge.onCreate(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DirectUpdaterBridge.configure(this, flutterEngine)
    }
}
