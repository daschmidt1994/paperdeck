package at.daschmidt.paperdeck

import android.app.Activity
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** FLAG_SECURE for the screenshot protection (lib/features/security), in every activity that shows documents. */
internal fun Activity.registerSecurityChannel(flutterEngine: FlutterEngine) {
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
