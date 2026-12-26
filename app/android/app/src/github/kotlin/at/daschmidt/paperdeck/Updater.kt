package at.daschmidt.paperdeck

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** In-app updater (lib/features/updates). The APK lives in cacheDir/updates, see res/xml/update_paths.xml. */
object Updater {
    fun register(activity: Activity, flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paperdeck/updater")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "abis" -> result.success(Build.SUPPORTED_ABIS.toList())
                    "canInstall" -> result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || activity.packageManager.canRequestPackageInstalls()
                    )
                    "openInstallSettings" -> try {
                        val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}"))
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        activity.startActivity(intent)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("settings_failed", e.message, null)
                    }
                    "install" -> {
                        val path = call.arguments as? String
                        if (path == null) {
                            result.error("invalid_argument", "Expected the APK path", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val file = File(path).canonicalFile
                            val updates = File(activity.cacheDir, "updates").canonicalFile
                            if (!file.isFile || file.parentFile != updates) {
                                result.error("invalid_path", "Not a downloaded update", null)
                                return@setMethodCallHandler
                            }
                            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", file)
                            val intent = Intent(Intent.ACTION_VIEW)
                                .setDataAndType(uri, "application/vnd.android.package-archive")
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                            activity.startActivity(intent)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("install_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
