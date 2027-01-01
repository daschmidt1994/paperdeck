package at.daschmidt.paperdeck

import android.app.Activity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The app lock, the file picker setting or the accounts changed (lib/features/documents_provider/picker_roots.dart):
 * the system's file picker has to ask for the roots again. Registered in every activity where that can happen.
 */
internal fun Activity.registerPickerRootsChannel(flutterEngine: FlutterEngine) {
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paperdeck/picker_roots")
        .setMethodCallHandler { call, result ->
            if (call.method == "changed") {
                PaperdeckDocumentsProvider.rootsChanged(applicationContext)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
}
