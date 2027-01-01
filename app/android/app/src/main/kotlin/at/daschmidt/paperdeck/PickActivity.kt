package at.daschmidt.paperdeck

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

// "Pick from Paperdeck" (lib/features/pick): answers GET_CONTENT from another app's file chooser.
// Separate from MainActivity on purpose: it runs its own engine in the caller's task and returns a result, and must
// not handle shares or widget taps. A FragmentActivity because local_auth (app lock) needs one.
class PickActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        registerSecurityChannel(flutterEngine)
        registerPickerRootsChannel(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paperdeck/pick")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getRequest" -> result.success(request())
                    "cancel" -> {
                        setResult(Activity.RESULT_CANCELED)
                        result.success(null)
                        finish()
                    }
                    "finish" -> {
                        val paths = call.argument<List<String>>("paths")
                        val names = call.argument<List<String>>("names")
                        val mimeTypes = call.argument<List<String>>("mimeTypes")
                        val data = resultIntent(paths, names, mimeTypes)
                        if (data == null) {
                            result.error("invalid_argument", "Expected picked files", null)
                            return@setMethodCallHandler
                        }
                        setResult(Activity.RESULT_OK, data)
                        result.success(null)
                        finish()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun request(): Map<String, Any>? {
        if (intent?.action != Intent.ACTION_GET_CONTENT) return null
        val types = intent.getStringArrayExtra(Intent.EXTRA_MIME_TYPES)?.toList()?.takeIf { it.isNotEmpty() }
            ?: listOfNotNull(intent.type)
        return mapOf(
            "mimeTypes" to types,
            "allowMultiple" to intent.getBooleanExtra(Intent.EXTRA_ALLOW_MULTIPLE, false),
        )
    }

    /** Null unless every path is a file inside cacheDir/picked (checked on the canonical path). */
    private fun resultIntent(paths: List<String>?, names: List<String>?, mimeTypes: List<String>?): Intent? {
        if (paths.isNullOrEmpty() || names == null || mimeTypes == null) return null
        if (names.size != paths.size || mimeTypes.size != paths.size) return null
        if (paths.size > 1 && !intent.getBooleanExtra(Intent.EXTRA_ALLOW_MULTIPLE, false)) return null
        val root = File(cacheDir, "picked").canonicalPath + File.separator
        val uris = mutableListOf<Uri>()
        for (path in paths) {
            val file = File(path).canonicalFile
            if (!file.path.startsWith(root) || !file.isFile) return null
            uris.add(FileProvider.getUriForFile(this, "$packageName.picked", file))
        }
        val clip = ClipData(names[0], mimeTypes.distinct().toTypedArray(), ClipData.Item(uris[0]))
        for (uri in uris.drop(1)) clip.addItem(ClipData.Item(uri))
        return Intent().apply {
            setDataAndType(uris[0], mimeTypes[0])
            clipData = clip
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }
}
