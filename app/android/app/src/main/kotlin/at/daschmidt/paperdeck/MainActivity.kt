package at.daschmidt.paperdeck

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.FileProvider
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.IntegrityTokenRequest
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

// local_auth uses the AndroidX fragment-based biometric prompt.
class MainActivity : FlutterFragmentActivity() {
    private var shareChannel: MethodChannel? = null

    // Shares copied into cacheDir/shared that Dart has not taken yet (cold start before the engine listens).
    private val pendingShares = mutableListOf<List<Map<String, String>>>()
    private var dartListening = false
    private val shareExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A restored activity still carries the old share intent; it was handled before the process died.
        if (savedInstanceState == null) receiveShare(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receiveShare(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        configureShare(flutterEngine)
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
        configureUpdater(flutterEngine)
        configureIntegrity(flutterEngine)
    }

    // "Paperdeck Push" registration (lib/features/push/hosted). A classic Play Integrity request, because only its
    // verdict carries the server's nonce. The token is passed to Dart and never logged.
    private fun configureIntegrity(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paperdeck/integrity")
            .setMethodCallHandler { call, result ->
                if (call.method != "requestToken") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val nonce = call.argument<String>("nonce")
                val cloudProject = call.argument<Number>("cloudProject")?.toLong()
                if (nonce == null || cloudProject == null) {
                    result.error("invalid_argument", "Expected nonce and cloudProject", null)
                    return@setMethodCallHandler
                }
                try {
                    IntegrityManagerFactory.create(applicationContext)
                        .requestIntegrityToken(
                            IntegrityTokenRequest.builder()
                                .setNonce(nonce)
                                .setCloudProjectNumber(cloudProject)
                                .build()
                        )
                        .addOnSuccessListener { result.success(it.token()) }
                        .addOnFailureListener { result.error("integrity_failed", it.message, null) }
                } catch (e: Exception) {
                    result.error("integrity_failed", e.message, null)
                }
            }
    }

    // In-app updater (lib/features/updates). The APK lives in cacheDir/updates, see res/xml/update_paths.xml.
    private fun configureUpdater(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paperdeck/updater")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "abis" -> result.success(Build.SUPPORTED_ABIS.toList())
                    "canInstall" -> result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()
                    )
                    "openInstallSettings" -> try {
                        val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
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
                            val updates = File(cacheDir, "updates").canonicalFile
                            if (!file.isFile || file.parentFile != updates) {
                                result.error("invalid_path", "Not a downloaded update", null)
                                return@setMethodCallHandler
                            }
                            val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                            val intent = Intent(Intent.ACTION_VIEW)
                                .setDataAndType(uri, "application/vnd.android.package-archive")
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("install_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // "Share to Paperdeck" (lib/features/upload/share_intake.dart). The read grant of a shared content:// URI only
    // lives as long as this activity, so every file is copied into cacheDir/shared/<batch>/ right away and Dart
    // receives plain paths. file:// URIs and URIs served by this app itself are refused: they could make the app
    // upload its own private files.
    private fun configureShare(flutterEngine: FlutterEngine) {
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paperdeck/share")
        shareChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "takePending" -> {
                    dartListening = true
                    val batches = pendingShares.toList()
                    pendingShares.clear()
                    result.success(batches)
                }
                "discard" -> {
                    val path = call.arguments as? String
                    val shared = File(cacheDir, SHARED_DIR).canonicalFile
                    val dir = path?.let { File(it).canonicalFile }
                    if (dir != null && dir.parentFile == shared) dir.deleteRecursively()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun receiveShare(intent: Intent?) {
        if (intent == null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val uris = sharedUris(intent)
        if (uris.isEmpty()) return
        // Handle each share intent once, also across onCreate after a configuration change.
        intent.action = null
        shareExecutor.execute {
            val batch = copyShared(uris)
            mainHandler.post {
                if (batch.isEmpty()) return@post
                val channel = shareChannel
                if (dartListening && channel != null) {
                    channel.invokeMethod("shared", batch)
                } else {
                    pendingShares.add(batch)
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun sharedUris(intent: Intent): List<Uri> {
        val uris = when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(
                if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                else intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
            )
            Intent.ACTION_SEND_MULTIPLE ->
                (if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                else intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM))?.filterNotNull() ?: emptyList()
            else -> emptyList()
        }
        return uris.filter { uri ->
            uri.scheme == ContentResolver.SCHEME_CONTENT &&
                uri.authority?.startsWith(packageName) != true
        }.take(MAX_SHARED_FILES)
    }

    /** Copies the shared files; returns `[{path, name}]` (empty when nothing could be read). */
    private fun copyShared(uris: List<Uri>): List<Map<String, String>> {
        val root = File(cacheDir, SHARED_DIR)
        // Leftovers of shares that were never uploaded (app killed, user logged out) older than a day.
        val cutoff = System.currentTimeMillis() - 24L * 60 * 60 * 1000
        root.listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.deleteRecursively() }
        val batchDir = File(root, UUID.randomUUID().toString())
        if (!batchDir.mkdirs()) return emptyList()
        val used = mutableSetOf<String>()
        val files = mutableListOf<Map<String, String>>()
        for ((index, uri) in uris.withIndex()) {
            try {
                val name = uniqueName(safeName(displayName(uri), index), used)
                val target = File(batchDir, name)
                val input = contentResolver.openInputStream(uri) ?: continue
                input.use { source -> target.outputStream().use { source.copyTo(it) } }
                if (target.length() == 0L) {
                    target.delete()
                    continue
                }
                files.add(mapOf("path" to target.absolutePath, "name" to name, "batch" to batchDir.absolutePath))
            } catch (_: Exception) {
                // Unreadable entry (revoked grant, provider error): skip it, keep the rest of the batch.
            }
        }
        if (files.isEmpty()) batchDir.deleteRecursively()
        return files
    }

    private fun displayName(uri: Uri): String? = try {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) cursor.getString(0) else null
        }
    } catch (_: Exception) {
        null
    }

    private fun safeName(raw: String?, index: Int): String {
        val base = raw?.substringAfterLast('/')?.substringAfterLast('\\')
            ?.replace(Regex("[\\x00-\\x1f]"), "")?.trim()?.trimStart('.')
        return if (base.isNullOrEmpty()) "shared-${index + 1}" else base.take(120)
    }

    private fun uniqueName(name: String, used: MutableSet<String>): String {
        var candidate = name
        var counter = 2
        while (!used.add(candidate.lowercase())) {
            val dot = name.lastIndexOf('.')
            candidate = if (dot > 0) "${name.substring(0, dot)} ($counter)${name.substring(dot)}" else "$name ($counter)"
            counter++
        }
        return candidate
    }

    override fun onDestroy() {
        shareExecutor.shutdown()
        super.onDestroy()
    }

    private companion object {
        const val SHARED_DIR = "shared"
        const val MAX_SHARED_FILES = 50
    }
}
