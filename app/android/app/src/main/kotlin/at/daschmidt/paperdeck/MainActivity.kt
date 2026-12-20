package at.daschmidt.paperdeck

import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// local_auth uses the AndroidX fragment-based biometric prompt.
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paperdeck/security")
            .setMethodCallHandler { call, result ->
                if (call.method != "setSecure") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val flag = WindowManager.LayoutParams.FLAG_SECURE
                when (call.arguments) {
                    true -> window.addFlags(flag)
                    false -> window.clearFlags(flag)
                    else -> {
                        result.error("invalid_argument", "Expected Boolean", null)
                        return@setMethodCallHandler
                    }
                }
                result.success(null)
            }
    }
}
